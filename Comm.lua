local _, DBH = ...

local Comm = {}
DBH.Comm = Comm

local MAX_CHUNK_PAYLOAD = 205
local PACE_INTERVAL = 0.12
local THROTTLE_BACKOFF = 0.55
local MAX_FRAME_RETRIES = 6
local nextMessageID = 0
local incomingBuffers = {} -- [sender][msgId] = { total = n, received = k, parts = {}, createdAt = t }
local outboundQueue = {}   -- FIFO of { msgType, frame, channel, target, retries }
local drainScheduled = false
local lastHelloSent = 0

local function IsThrottleResult(res)
  if res == false then
    return true
  end
  if type(res) == "number" and Enum and Enum.SendAddonMessageResult then
    if res == Enum.SendAddonMessageResult.ThrottleLimitExceeded
       or res == Enum.SendAddonMessageResult.ChannelThrottle
       or res == Enum.SendAddonMessageResult.AddonMessageThrottle then
      return true
    end
  end
  return false
end

local function ScheduleDrain(delay)
  if drainScheduled or #outboundQueue == 0 then
    return
  end
  drainScheduled = true
  local wait = delay or PACE_INTERVAL
  if C_Timer and C_Timer.After then
    C_Timer.After(wait, function()
      drainScheduled = false
      Comm:DrainOutbound()
    end)
  else
    drainScheduled = false
    Comm:DrainOutbound()
  end
end

function Comm:DrainOutbound()
  if #outboundQueue == 0 then
    return
  end
  local item = table.remove(outboundQueue, 1)
  local ok, res = pcall(DBH.API.SendAddonMessage, DBH.prefix, item.frame, item.channel, item.target)
  if (not ok or IsThrottleResult(res)) and (item.retries or 0) < MAX_FRAME_RETRIES then
    item.retries = (item.retries or 0) + 1
    table.insert(outboundQueue, 1, item)
    ScheduleDrain(THROTTLE_BACKOFF)
    return
  end
  if #outboundQueue > 0 then
    ScheduleDrain(PACE_INTERVAL)
  end
end

local function GetGroupChannel()
  if IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then
    return "INSTANCE_CHAT"
  end
  if IsInRaid() then
    return "RAID"
  end
  if IsInGroup() then
    return "PARTY"
  end
  return nil
end

local function CleanupOldBuffers()
  local now = GetTime()
  for sender, byId in pairs(incomingBuffers) do
    for msgId, buf in pairs(byId) do
      if now - (buf.createdAt or 0) > 35 then
        byId[msgId] = nil
      end
    end
  end
end

function Comm:SendRaw(payload, explicitTarget)
  if not payload or payload == "" then
    return
  end

  local channel = nil
  local target = nil

  if explicitTarget then
    channel = "WHISPER"
    target = explicitTarget
  else
    channel = GetGroupChannel()
    if not channel and DBH.db and DBH.db.manualPartner then
      channel = "WHISPER"
      target = DBH.db.manualPartner
    end
  end

  if not channel then
    return
  end

  local msgType = payload:match("^([^|]+)") or ""
  -- Drop any older unsent full-state messages of the same type still waiting in the queue
  -- (only drop if its first chunk hasn't been sent yet, so we never orphan a half-sent message)
  if msgType == "S" or msgType == "B" or msgType == "G" or msgType == "U" or msgType == "Q" or msgType == "R" then
    local startedIds = {}
    for _, qItem in ipairs(outboundQueue) do
      if qItem.msgType == msgType and qItem.chunkIdx and qItem.chunkIdx > 1 then
        startedIds[qItem.msgId] = true
      end
    end
    local filtered = {}
    for _, qItem in ipairs(outboundQueue) do
      local sameTarget = (qItem.channel == channel and qItem.target == target)
      if qItem.msgType == msgType and sameTarget and not startedIds[qItem.msgId] then
        -- superseded before chunk 1 went out
      else
        table.insert(filtered, qItem)
      end
    end
    outboundQueue = filtered
  end

  nextMessageID = (nextMessageID % 9999) + 1
  local msgId = tostring(nextMessageID)

  local total = math.max(1, math.ceil(#payload / MAX_CHUNK_PAYLOAD))
  for idx = 1, total do
    local startPos = (idx - 1) * MAX_CHUNK_PAYLOAD + 1
    local part = payload:sub(startPos, startPos + MAX_CHUNK_PAYLOAD - 1)
    local frame = string.format("M:%s:%d:%d:%s", msgId, idx, total, part)
    table.insert(outboundQueue, {
      msgType = msgType,
      msgId = msgId,
      chunkIdx = idx,
      frame = frame,
      channel = channel,
      target = target,
      retries = 0,
    })
  end

  if not drainScheduled then
    self:DrainOutbound()
  end
end

function Comm:SendHello(force, explicitTarget)
  local now = GetTime()
  if not force and (now - lastHelloSent) < 2 then
    return
  end
  lastHelloSent = now
  local guid = DBH:GetPlayerGUID() or ""
  self:SendRaw("H|" .. DBH.version .. "|" .. guid, explicitTarget)
end

function Comm:BroadcastSnapshot(serialized, explicitTarget)
  if not serialized then
    return
  end
  self:SendRaw("S|" .. serialized, explicitTarget)
end

function Comm:BroadcastPolicy(mode, keeperName)
  local guid = DBH:GetPlayerGUID() or ""
  local payload = string.format("P|%s|%s|%s", mode or "balance", keeperName or "", guid)
  self:SendRaw(payload)
end

function Comm:BroadcastGearList(serialized, explicitTarget)
  if not serialized then
    return
  end
  self:SendRaw("G|" .. serialized, explicitTarget)
end

function Comm:BroadcastGearUpgrades(serialized, explicitTarget)
  if not serialized then
    return
  end
  self:SendRaw("U|" .. serialized, explicitTarget)
end

function Comm:BroadcastQuests(serialized, explicitTarget)
  if not serialized then
    return
  end
  self:SendRaw("Q|" .. serialized, explicitTarget)
end

function Comm:BroadcastBankSnapshot(serialized, explicitTarget)
  if not serialized then
    return
  end
  self:SendRaw("B|" .. serialized, explicitTarget)
end

function Comm:BroadcastProfessions(serialized, explicitTarget)
  if not serialized then
    return
  end
  self:SendRaw("R|" .. serialized, explicitTarget)
end

function Comm:HandleMessage(sender, payload)
  local msgType, rest = payload:match("^([^|]+)|?(.*)$")
  if not msgType then
    return
  end

  if msgType == "H" then
    local _, senderGUID = rest:match("^([^|]*)|?(.*)$")
    if DBH:IsSelf(sender, senderGUID) then
      return
    end
    -- Partner said hello: reply with our professions, bag, bank, tradeable gear & quest snapshots.
    local useWhisper = (GetGroupChannel() == nil)
    if DBH.ProfSync then
      local pSnap = DBH.ProfSync:ScanLocalProfessions()
      local serializedProfs = DBH.ProfSync:SerializeProfessions(pSnap)
      self:BroadcastProfessions(serializedProfs, useWhisper and sender or nil)
    end
    if DBH.BagSync then
      local snap = DBH.BagSync:ScanLocalBags()
      local serialized = DBH.BagSync:SerializeSnapshot(snap)
      self:BroadcastSnapshot(serialized, useWhisper and sender or nil)
    end
    if DBH.BankSync then
      local bSnap = DBH.BankSync:ScanLocalBank()
      local serializedBank = DBH.BankSync:SerializeBankSnapshot(bSnap)
      self:BroadcastBankSnapshot(serializedBank, useWhisper and sender or nil)
    end
    if DBH.GearSync and DBH.db and DBH.db.pawnEnabled then
      local gear = DBH.GearSync:ScanLocalTradeableGear()
      local serializedGear = DBH.GearSync:SerializeLocalGear(gear)
      self:BroadcastGearList(serializedGear, useWhisper and sender or nil)
    end
    if DBH.QuestSync then
      local qSnap = DBH.QuestSync:ScanLocalQuests()
      local serializedQuests = DBH.QuestSync:SerializeQuestSnapshot(qSnap)
      self:BroadcastQuests(serializedQuests, useWhisper and sender or nil)
    end
  elseif msgType == "R" then
    if DBH.ProfSync then
      DBH.ProfSync:OnPeerProfessions(sender, rest)
    end
  elseif msgType == "S" then
    if DBH.BagSync then
      DBH.BagSync:OnPeerSnapshot(sender, rest)
    end
  elseif msgType == "B" then
    if DBH.BankSync then
      DBH.BankSync:OnPeerBankSnapshot(sender, rest)
    end
  elseif msgType == "G" then
    if DBH.GearSync then
      DBH.GearSync:OnPeerGearList(sender, rest)
    end
  elseif msgType == "U" then
    if DBH.GearSync then
      DBH.GearSync:OnPeerUpgradeRequests(sender, rest)
    end
  elseif msgType == "Q" then
    if DBH.QuestSync then
      DBH.QuestSync:OnPeerQuests(sender, rest)
    end
  elseif msgType == "P" then
    local mode, keeper, senderGUID = rest:match("^([^|]*)|([^|]*)|?(.*)$")
    if DBH:IsSelf(sender, senderGUID) then
      return
    end
    if mode == "balance" or mode == "oneway" or mode == "keeper" then
      DBH:SetDirectionPolicy(mode, keeper ~= "" and keeper or nil, false)
    end
  end
end

function Comm:OnAddonMessage(prefix, text, distribution, sender)
  if prefix ~= DBH.prefix then
    return
  end
  local normSender = DBH:NormalizeName(sender)
  if not normSender or DBH:IsSelf(normSender, nil) then
    return
  end

  local msgId, idxStr, totalStr, part = text:match("^M:([^:]+):(%d+):(%d+):(.*)$")
  if not msgId then
    return
  end

  local idx = tonumber(idxStr)
  local total = tonumber(totalStr)
  if not idx or not total or total < 1 or idx < 1 or idx > total then
    return
  end

  if total == 1 then
    self:HandleMessage(normSender, part)
    return
  end

  CleanupOldBuffers()
  incomingBuffers[normSender] = incomingBuffers[normSender] or {}
  local buf = incomingBuffers[normSender][msgId]
  if not buf or buf.total ~= total then
    buf = { total = total, received = 0, parts = {}, createdAt = GetTime() }
    incomingBuffers[normSender][msgId] = buf
  end

  if not buf.parts[idx] then
    buf.parts[idx] = part
    buf.received = buf.received + 1
  end

  if buf.received == buf.total then
    local fullPayload = table.concat(buf.parts)
    incomingBuffers[normSender][msgId] = nil
    self:HandleMessage(normSender, fullPayload)
  end
end

function Comm:Initialize()
  DBH.API.RegisterAddonMessagePrefix(DBH.prefix)

  local frame = CreateFrame("Frame")
  frame:RegisterEvent("CHAT_MSG_ADDON")
  frame:RegisterEvent("GROUP_ROSTER_UPDATE")
  frame:RegisterEvent("PLAYER_ENTERING_WORLD")
  frame:SetScript("OnEvent", function(_, event, ...)
    if event == "CHAT_MSG_ADDON" then
      Comm:OnAddonMessage(...)
    elseif event == "PLAYER_ENTERING_WORLD" then
      if C_Timer and C_Timer.After then
        C_Timer.After(2.0, function()
          if GetGroupChannel() or (DBH.db and DBH.db.manualPartner) then
            Comm:SendHello(true)
          end
        end)
      end
    elseif event == "GROUP_ROSTER_UPDATE" then
      if DBH.BagSync then
        DBH.BagSync:PruneMissingPeers()
      end
      if C_Timer and C_Timer.After then
        C_Timer.After(0.8, function()
          if DBH.ProfSync then
            DBH.ProfSync:ScanAndSync(true)
          end
          if DBH.BagSync then
            DBH.BagSync:ScanAndSync(true)
          end
          if DBH.BankSync then
            DBH.BankSync:ScanAndSync(true)
          end
          if DBH.GearSync then
            DBH.GearSync:ScanAndSync(true)
          end
          if DBH.QuestSync then
            DBH.QuestSync:ScanAndSync(true)
          end
        end)
      end
    end
  end)

  -- Self-healing check: if grouped and missing peer bag or quest snapshot (e.g. after /reload or zoning), re-handshake
  if C_Timer and C_Timer.NewTicker then
    C_Timer.NewTicker(12.0, function()
      if not GetGroupChannel() and not (DBH.db and DBH.db.manualPartner) then
        return
      end
      local peer = DBH.state.activePeer
      local missingPeer = (not peer) or (peer == DBH.state.mockPeerName)
      local missingQuests = peer and (not DBH.state.peerQuests or not DBH.state.peerQuests[peer])
      if missingPeer or missingQuests then
        Comm:SendHello(true)
      end
    end)
  end
end
