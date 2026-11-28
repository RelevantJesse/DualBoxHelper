local _, DBH = ...

local GearSync = {}
DBH.GearSync = GearSync

local MAX_BAG_INDEX = NUM_BAG_SLOTS or 4
local pendingScanTimer = false
local pendingItemCache = {}
local lastSentGearPayload = nil
local lastSentGearAt = 0
local lastSentUpgradePayloads = {}

local IGNORED_EQUIP_LOCS = {
  [""] = true,
  ["INVTYPE_BAG"] = true,
  ["INVTYPE_QUIVER"] = true,
  ["INVTYPE_TABARD"] = true,
  ["INVTYPE_BODY"] = true,
  ["INVTYPE_NON_EQUIP"] = true,
  ["INVTYPE_NON_EQUIP_IGNORE"] = true,
}

-- =========================================================================
-- Pawn Integration Helpers
-- =========================================================================

function GearSync:IsPawnActive()
  if not DBH.db or not DBH.db.pawnEnabled then
    return false
  end
  if type(PawnIsReady) ~= "function" or not PawnIsReady() then
    return false
  end
  return type(PawnGetItemData) == "function"
    and type(PawnIsItemAnUpgrade) == "function"
end

-- Evaluates an itemLink against THIS character's live Pawn scales & equipped gear.
-- Returns: bestPct (number, 0 if not an upgrade; >= PawnBigUpgradeThreshold means empty-slot/huge upgrade),
--          bestScaleName (string or nil), equipLoc (string or nil), reason (string)
function GearSync:EvaluateItemWithPawn(itemLink)
  if not itemLink then
    return 0, nil, nil, "no-link"
  end
  if not self:IsPawnActive() then
    return 0, nil, nil, "pawn-inactive"
  end

  local _, fullLink, _, _, minLevel, _, _, _, equipLoc = DBH.API.GetItemInfo(itemLink)
  if not fullLink then
    local itemID = tonumber(itemLink:match("item:(%d+)"))
    if itemID then
      pendingItemCache[itemID] = true
      DBH.API.RequestLoadItemDataByID(itemID)
    end
    return nil, nil, nil, "not-cached"
  end

  if not equipLoc or IGNORED_EQUIP_LOCS[equipLoc] then
    return 0, nil, equipLoc, "ignored-slot"
  end

  local playerLevel = UnitLevel("player") or 1
  local usableNow = (not minLevel) or (playerLevel >= minLevel)
  if not usableNow and (not DBH.db or not DBH.db.pawnIncludeHigherLevel) then
    return 0, nil, equipLoc, "level-too-high"
  end

  if type(PawnCanItemHaveStats) == "function" then
    local okCan, canStats = pcall(PawnCanItemHaveStats, fullLink)
    if not okCan or not canStats then
      return 0, nil, equipLoc, "no-stats"
    end
  end

  local okData, itemData = pcall(PawnGetItemData, fullLink)
  if not okData or not itemData or not itemData.Link then
    return nil, nil, equipLoc, "pawn-data-pending"
  end

  -- Respect class usability (weapon/armor proficiencies)
  if itemData.CanEquip == false then
    return 0, nil, equipLoc, "cannot-equip"
  end

  local okUpg, upgradeInfo, itemLevelIncrease = pcall(PawnIsItemAnUpgrade, itemData)
  if not okUpg then
    return 0, nil, equipLoc, "pawn-error"
  end

  local bestPct = 0
  local bestScale = nil
  if type(upgradeInfo) == "table" and #upgradeInfo > 0 then
    for i = 1, #upgradeInfo do
      local u = upgradeInfo[i]
      local pct = u and tonumber(u.PercentUpgrade) or 0
      if pct > bestPct then
        bestPct = pct
        bestScale = u.LocalizedScaleName or u.ScaleName
      end
    end
  elseif PawnCommon and PawnCommon.ShowItemLevelUpgrades and itemLevelIncrease and itemLevelIncrease > 0 then
    bestPct = 0.01 * itemLevelIncrease
    bestScale = "Item Level +" .. tostring(itemLevelIncrease)
  end

  if bestPct <= 0 then
    return 0, nil, equipLoc, "not-upgrade"
  end

  return bestPct, bestScale, equipLoc, "upgrade"
end

local function PctToInt(pct)
  if not pct or pct <= 0 then
    return 0
  end
  local cap = PawnBigUpgradeThreshold or 100
  if pct >= cap - 0.01 then
    return 100000 -- sentinel for empty-slot / massive upgrade (>= 10,000%)
  end
  return math.max(1, math.min(99999, math.floor(pct * 1000 + 0.5)))
end

function GearSync:FormatPct(pctInt)
  if not pctInt or pctInt <= 0 then
    return ""
  end
  if pctInt >= 100000 then
    return "UPG!"
  end
  local whole = math.floor((pctInt / 10) + 0.5)
  if whole < 1 then
    return "+<1%"
  end
  return string.format("+%d%%", whole)
end

-- =========================================================================
-- Local Tradeable Gear Scan & Serialization
-- =========================================================================

local function ExtractItemString(hyperlink)
  if not hyperlink then
    return nil
  end
  return hyperlink:match("|H(item:[^|]+)|h")
end

local function SanitizeField(str)
  if not str then
    return ""
  end
  return tostring(str):gsub("[|;~]", " ")
end

function GearSync:ScanLocalTradeableGear()
  local gear = {} -- array of { bag, slot, itemID, itemString, link, equipLoc, holderPctInt }
  local missingCache = false

  for bag = 0, MAX_BAG_INDEX do
    local numSlots = DBH.API.GetContainerNumSlots(bag)
    if numSlots and numSlots > 0 then
      for slot = 1, numSlots do
        local info = DBH.API.GetContainerItemInfo(bag, slot)
        if info and info.itemID and info.hyperlink and not info.hasLoot then
          local isBound = DBH.API.IsBagSlotBound(bag, slot, info)
          if not isBound then
            local _, _, _, _, _, _, _, _, equipLoc, _, _, classID = DBH.API.GetItemInfo(info.hyperlink)
            if not equipLoc then
              missingCache = true
              pendingItemCache[info.itemID] = true
              DBH.API.RequestLoadItemDataByID(info.itemID)
            elseif (classID == 2 or classID == 4) and not IGNORED_EQUIP_LOCS[equipLoc] then
              local itemString = ExtractItemString(info.hyperlink)
              if itemString then
                local holderPct = 0
                if self:IsPawnActive() then
                  local pct = self:EvaluateItemWithPawn(info.hyperlink)
                  if pct == nil then
                    missingCache = true
                  else
                    holderPct = pct
                  end
                end
                table.insert(gear, {
                  bag = bag,
                  slot = slot,
                  itemID = info.itemID,
                  itemString = itemString,
                  link = info.hyperlink,
                  equipLoc = equipLoc,
                  holderPctInt = PctToInt(holderPct),
                })
              end
            end
          end
        end
      end
    end
  end

  DBH.state.localGear = gear
  return gear, missingCache
end

-- Format: guid|bag~slot~holderPctInt~itemString;...
function GearSync:SerializeLocalGear(gear)
  local parts = {}
  for _, g in ipairs(gear or {}) do
    table.insert(parts, string.format("%d~%d~%d~%s", g.bag, g.slot, g.holderPctInt or 0, g.itemString))
  end
  return string.format("%s|%s", DBH:GetPlayerGUID() or "", table.concat(parts, ";"))
end

function GearSync:DeserializePeerGear(sender, payload)
  local guid, listStr = payload:match("^([^|]*)|?(.*)$")
  if not guid then
    return nil
  end
  if guid == "" then
    guid = nil
  end

  local gear = {}
  if listStr and listStr ~= "" then
    for token in listStr:gmatch("[^;]+") do
      local bStr, sStr, hStr, itemString = token:match("^(%d+)~(%d+)~(%d+)~(.+)$")
      local bag = tonumber(bStr)
      local slot = tonumber(sStr)
      local holderPctInt = tonumber(hStr) or 0
      if bag and slot and itemString then
        local itemID = tonumber(itemString:match("^item:(%d+)"))
        table.insert(gear, {
          bag = bag,
          slot = slot,
          holderPctInt = holderPctInt,
          itemString = itemString,
          itemID = itemID,
        })
      end
    end
  end

  return {
    name = DBH:NormalizeName(sender) or sender,
    guid = guid,
    gear = gear,
    updatedAt = GetTime(),
  }
end

-- =========================================================================
-- Evaluating Partner's Gear for Upgrades on THIS Client (using local Pawn)
-- =========================================================================

local function NormalizeSlotGroup(equipLoc)
  if equipLoc == "INVTYPE_ROBE" then
    return "INVTYPE_CHEST"
  elseif equipLoc == "INVTYPE_HOLDABLE" or equipLoc == "INVTYPE_SHIELD" then
    return "INVTYPE_WEAPONOFFHAND"
  end
  return equipLoc or "OTHER"
end

function GearSync:EvaluatePeerGear(peerKey)
  local peerData = DBH.state.peerGear[peerKey]
  if not peerData then
    return
  end

  if not self:IsPawnActive() then
    DBH.state.incomingGearUpgrades[peerKey] = {}
    return
  end

  local rawUpgrades = {}
  local needsRetry = false

  for _, item in ipairs(peerData.gear or {}) do
    local pct, scaleName, equipLoc = self:EvaluateItemWithPawn(item.itemString)
    if pct == nil then
      needsRetry = true
    elseif pct > 0 then
      local myPctInt = PctToInt(pct)
      -- Only recommend if this character actually benefits MORE than the current holder!
      if myPctInt > (item.holderPctInt or 0) then
        local _, fullLink = DBH.API.GetItemInfo(item.itemString)
        table.insert(rawUpgrades, {
          bag = item.bag,
          slot = item.slot,
          itemID = item.itemID,
          itemString = item.itemString,
          link = fullLink,
          equipLoc = equipLoc,
          slotGroup = NormalizeSlotGroup(equipLoc),
          pctInt = myPctInt,
          holderPctInt = item.holderPctInt or 0,
          scaleName = scaleName or "Pawn",
        })
      end
    end
  end

  -- Deduplicate by equipment slot so if partner has 2 green Chest pieces that are both
  -- upgrades, we only ask for the single best Chest (or top 2 for rings).
  table.sort(rawUpgrades, function(a, b)
    if a.pctInt ~= b.pctInt then
      return a.pctInt > b.pctInt
    end
    return (a.itemID or 0) < (b.itemID or 0)
  end)

  local perSlotCount = {}
  local selected = {}
  for _, u in ipairs(rawUpgrades) do
    local limit = (u.slotGroup == "INVTYPE_FINGER") and 2 or 1
    local used = perSlotCount[u.slotGroup] or 0
    if used < limit then
      perSlotCount[u.slotGroup] = used + 1
      table.insert(selected, u)
    end
  end

  DBH.state.incomingGearUpgrades[peerKey] = selected

  -- Tell the peer which exact items in their bags are Pawn upgrades for US
  self:SendUpgradeRequestsToPeer(peerKey, peerData.guid, selected)

  if needsRetry and C_Timer and C_Timer.After then
    local targetKey = peerKey
    C_Timer.After(0.6, function()
      if DBH.state.peerGear[targetKey] then
        GearSync:EvaluatePeerGear(targetKey)
      end
    end)
  end

  if DBH.BagSync then
    DBH.BagSync:Recompute()
  end
end

-- Format: requesterGUID|ownerGUID|bag~slot~pctInt~holderPctInt~scaleName~itemString;...
function GearSync:SendUpgradeRequestsToPeer(peerKey, ownerGUID, upgrades)
  if not DBH.Comm then
    return
  end
  local parts = {}
  for _, u in ipairs(upgrades or {}) do
    table.insert(parts, string.format(
      "%d~%d~%d~%d~%s~%s",
      u.bag,
      u.slot,
      u.pctInt or 0,
      u.holderPctInt or 0,
      SanitizeField(u.scaleName),
      u.itemString
    ))
  end
  local payload = string.format(
    "%s|%s|%s",
    DBH:GetPlayerGUID() or "",
    ownerGUID or "",
    table.concat(parts, ";")
  )
  local prev = lastSentUpgradePayloads[peerKey]
  local now = GetTime()
  if prev and prev.payload == payload and (now - prev.at) < 20 then
    return
  end
  lastSentUpgradePayloads[peerKey] = { payload = payload, at = now }
  DBH.Comm:BroadcastGearUpgrades(payload)
end

-- =========================================================================
-- Incoming Network Handlers
-- =========================================================================

function GearSync:OnPeerGearList(sender, payload)
  local parsed = self:DeserializePeerGear(sender, payload)
  if not parsed then
    return
  end
  if DBH:IsSelf(parsed.name, parsed.guid) then
    return
  end

  local peerKey = parsed.name
  DBH.state.peerGear[peerKey] = parsed
  self:EvaluatePeerGear(peerKey)
end

function GearSync:OnPeerUpgradeRequests(sender, payload)
  local reqGUID, ownerGUID, listStr = payload:match("^([^|]*)|([^|]*)|?(.*)$")
  if not reqGUID then
    return
  end
  if DBH:IsSelf(sender, reqGUID) then
    return
  end
  -- Ignore upgrade requests intended for a different party member (e.g. in 3+ groups)
  local myGUID = DBH:GetPlayerGUID()
  if ownerGUID and ownerGUID ~= "" and myGUID and ownerGUID ~= myGUID then
    return
  end

  local peerKey = DBH:NormalizeName(sender) or sender
  local requests = {}
  if listStr and listStr ~= "" then
    for token in listStr:gmatch("[^;]+") do
      local bStr, sStr, pctStr, holdStr, scaleName, itemString =
        token:match("^(%d+)~(%d+)~(%d+)~(%d+)~([^~]*)~(.+)$")
      local bag = tonumber(bStr)
      local slot = tonumber(sStr)
      local pctInt = tonumber(pctStr) or 0
      local holderPctInt = tonumber(holdStr) or 0
      if bag and slot and pctInt > 0 and itemString then
        local itemID = tonumber(itemString:match("^item:(%d+)"))
        if itemID and not DBH.API.GetItemInfo(itemString) then
          pendingItemCache[itemID] = true
          DBH.API.RequestLoadItemDataByID(itemID)
        end
        table.insert(requests, {
          bag = bag,
          slot = slot,
          pctInt = pctInt,
          holderPctInt = holderPctInt,
          scaleName = scaleName ~= "" and scaleName or "Pawn",
          itemString = itemString,
          itemID = itemID,
        })
      end
    end
  end

  DBH.state.outgoingGearUpgrades[peerKey] = requests

  if DBH.BagSync then
    DBH.BagSync:Recompute()
  end
end

-- =========================================================================
-- Query Helpers for BagSync / TradeHelper / UI
-- =========================================================================

function GearSync:GetGearTransfersForPeer(peerKey)
  local outgoing = {}
  local incoming = {}

  if not peerKey or not DBH.db or not DBH.db.pawnEnabled then
    return outgoing, incoming
  end

  -- Verify our local bags still contain each requested outgoing item (handles moving/selling)
  local localGear = DBH.state.localGear or self:ScanLocalTradeableGear()
  local byItemString = {}
  for _, g in ipairs(localGear) do
    byItemString[g.itemString] = byItemString[g.itemString] or {}
    table.insert(byItemString[g.itemString], g)
  end

  local usedSlots = {}
  for _, req in ipairs(DBH.state.outgoingGearUpgrades[peerKey] or {}) do
    local matched = nil
    local candidates = byItemString[req.itemString] or {}
    for _, c in ipairs(candidates) do
      local key = c.bag .. ":" .. c.slot
      if not usedSlots[key] then
        if c.bag == req.bag and c.slot == req.slot then
          matched = c
          break
        elseif not matched then
          matched = c
        end
      end
    end
    if matched then
      usedSlots[matched.bag .. ":" .. matched.slot] = true
      table.insert(outgoing, {
        kind = "GEAR_OUT",
        direction = "OUT",
        itemID = matched.itemID,
        itemString = matched.itemString,
        link = matched.link,
        bag = matched.bag,
        slot = matched.slot,
        pctInt = req.pctInt,
        holderPctInt = req.holderPctInt,
        scaleName = req.scaleName,
      })
    end
  end

  for _, inc in ipairs(DBH.state.incomingGearUpgrades[peerKey] or {}) do
    table.insert(incoming, {
      kind = "GEAR_IN",
      direction = "IN",
      itemID = inc.itemID,
      itemString = inc.itemString,
      link = inc.link,
      bag = inc.bag,
      slot = inc.slot,
      pctInt = inc.pctInt,
      holderPctInt = inc.holderPctInt,
      scaleName = inc.scaleName,
    })
  end

  return outgoing, incoming
end

-- =========================================================================
-- Scanning & Scheduling
-- =========================================================================

function GearSync:ScanAndSync(forceBroadcast)
  if not DBH.db or not DBH.db.pawnEnabled then
    return
  end

  local gear = self:ScanLocalTradeableGear()
  local payload = self:SerializeLocalGear(gear)
  local now = GetTime()

  if forceBroadcast or payload ~= lastSentGearPayload or (now - lastSentGearAt) > 30 then
    lastSentGearPayload = payload
    lastSentGearAt = now
    if DBH.Comm then
      DBH.Comm:BroadcastGearList(payload)
    end
  end

  -- Re-evaluate all known peers' gear lists against our latest equipped gear
  for peerKey in pairs(DBH.state.peerGear) do
    self:EvaluatePeerGear(peerKey)
  end

  if DBH.BagSync then
    DBH.BagSync:Recompute()
  end
end

function GearSync:ScheduleScan(forceBroadcast)
  if pendingScanTimer then
    return
  end
  pendingScanTimer = true
  if C_Timer and C_Timer.After then
    C_Timer.After(0.35, function()
      pendingScanTimer = false
      GearSync:ScanAndSync(forceBroadcast)
    end)
  else
    pendingScanTimer = false
    self:ScanAndSync(forceBroadcast)
  end
end

function GearSync:PrintDebug()
  local ready = (type(PawnIsReady) == "function") and (PawnIsReady() and true or false) or false
  DBH:Print(string.format(
    "Pawn debug: enabled=%s, PawnIsReady=%s, active=%s",
    tostring(DBH.db and DBH.db.pawnEnabled),
    tostring(ready),
    tostring(self:IsPawnActive())
  ))
  local localGear = self:ScanLocalTradeableGear()
  DBH:Print(string.format("Local tradeable gear (%d):", #localGear))
  for _, g in ipairs(localGear) do
    DBH:Print(string.format("  [bag %d:%d] %s (selfPctInt=%d)", g.bag, g.slot, g.link or g.itemString, g.holderPctInt or 0))
  end
  for peerKey, data in pairs(DBH.state.peerGear) do
    DBH:Print(string.format("Partner %s tradeable gear (%d):", peerKey, #(data.gear or {})))
    for _, item in ipairs(data.gear or {}) do
      local pct, scale, _, reason = self:EvaluateItemWithPawn(item.itemString)
      local _, link = DBH.API.GetItemInfo(item.itemString)
      DBH:Print(string.format(
        "  %s -> reason=%s, pct=%s, scale=%s, holderPctInt=%d",
        link or item.itemString,
        tostring(reason),
        tostring(pct),
        tostring(scale),
        item.holderPctInt or 0
      ))
    end
  end
end

function GearSync:Initialize()
  local frame = CreateFrame("Frame")
  frame:RegisterEvent("BAG_UPDATE_DELAYED")
  frame:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
  frame:RegisterEvent("PLAYER_LEVEL_UP")
  frame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
  frame:SetScript("OnEvent", function(_, event, arg1)
    if event == "BAG_UPDATE_DELAYED" then
      GearSync:ScheduleScan(false)
    elseif event == "PLAYER_EQUIPMENT_CHANGED" or event == "PLAYER_LEVEL_UP" then
      -- Delay slightly so Pawn updates its own BestItems cache first
      if C_Timer and C_Timer.After then
        C_Timer.After(0.6, function()
          GearSync:ScanAndSync(false)
        end)
      else
        GearSync:ScanAndSync(false)
      end
    elseif event == "GET_ITEM_INFO_RECEIVED" then
      if arg1 and pendingItemCache[arg1] then
        pendingItemCache[arg1] = nil
        GearSync:ScheduleScan(false)
      end
    end
  end)

  -- Wait slightly after login so Pawn finishes initializing its scales & BestItems
  if C_Timer and C_Timer.After then
    C_Timer.After(2.0, function()
      GearSync:ScanAndSync(true)
    end)
  else
    self:ScanAndSync(true)
  end
end
