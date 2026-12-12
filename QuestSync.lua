local _, DBH = ...

local QuestSync = {}
DBH.QuestSync = QuestSync

local MAX_BAG_INDEX = NUM_BAG_SLOTS or 4
local pendingScanTimer = false
local lastSentQuestPayload = nil
local lastSentQuestAt = 0
local announcedReadyQuests = {} -- [peerKey .. ":" .. questID] = true

-- =========================================================================
-- Text & Objective Parsing Helpers
-- =========================================================================

local function SanitizeText(str)
  if not str then
    return ""
  end
  return tostring(str):gsub("[|;~^,]", " "):gsub("^%s+", ""):gsub("%s+$", "")
end

local function ExtractObjectiveItemName(text)
  if not text or text == "" then
    return nil
  end
  -- Strip trailing "(Complete)" or localized parenthetical status
  local cleaned = text:gsub("%s*%([^%)]*%)%s*$", "")
  -- Format 1 (Classic/Forever standard): "Goretusk Snout: 2/3"
  local name = cleaned:match("^(.-)%s*:%s*%d+%s*/%s*%d+%s*$")
  if not name or name == "" then
    -- Format 2 (Modern/alternative): "2/3 Goretusk Snout"
    name = cleaned:match("^%s*%d+%s*/%s*%d+%s+(.+)$")
  end
  if not name or name == "" then
    name = cleaned
  end
  name = name:gsub("^%s+", ""):gsub("%s+$", "")
  if name == "" then
    return nil
  end
  return name
end

-- =========================================================================
-- Local Bag Index by Item Name (Uncapped Counts, Unbound vs Bound)
-- =========================================================================

function QuestSync:BuildLocalBagNameIndex()
  local byNameLower = {}

  for bag = 0, MAX_BAG_INDEX do
    local numSlots = DBH.API.GetContainerNumSlots(bag)
    if numSlots and numSlots > 0 then
      for slot = 1, numSlots do
        local info = DBH.API.GetContainerItemInfo(bag, slot)
        if info and info.itemID and not info.hasLoot then
          local itemName, _, _, _, _, _, _, maxStack, _, _, _, _, _, bindType =
            DBH.API.GetItemInfo(info.hyperlink or info.itemID)
          if itemName and itemName ~= "" then
            local key = itemName:lower()
            local entry = byNameLower[key]
            if not entry then
              entry = {
                name = itemName,
                itemID = info.itemID,
                maxStack = maxStack or 1,
                unboundCount = 0,
                boundCount = 0,
                unboundSlots = {},
              }
              byNameLower[key] = entry
            end

            local qty = info.stackCount or 1
            local isBound = DBH.API.IsBagSlotBound(bag, slot, info) or (bindType == 4) or (bindType == 1)
            if isBound then
              entry.boundCount = entry.boundCount + qty
            else
              entry.unboundCount = entry.unboundCount + qty
              table.insert(entry.unboundSlots, {
                bag = bag,
                slot = slot,
                count = qty,
                isLocked = info.isLocked and true or false,
              })
            end
          end
        end
      end
    end
  end

  return byNameLower
end

-- =========================================================================
-- Local Quest Log Scanner
-- =========================================================================

local function GetQuestEntries()
  local entries = {}
  if C_QuestLog and C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetInfo then
    local num = C_QuestLog.GetNumQuestLogEntries() or 0
    for i = 1, num do
      local info = C_QuestLog.GetInfo(i)
      if info and info.questID and info.questID > 0 and not info.isHeader and not info.isHidden and not info.isTask then
        table.insert(entries, {
          questID = info.questID,
          title = info.title or ("Quest #" .. tostring(info.questID)),
        })
      end
    end
  elseif GetNumQuestLogEntries and GetQuestLogTitle then
    local num = GetNumQuestLogEntries() or 0
    for i = 1, num do
      local title, _, _, isHeader, _, _, _, questID = GetQuestLogTitle(i)
      if questID and questID > 0 and not isHeader then
        table.insert(entries, {
          questID = questID,
          title = title or ("Quest #" .. tostring(questID)),
        })
      end
    end
  end
  return entries
end

local function GetQuestItemObjectives(questID)
  local results = {}
  if C_QuestLog and C_QuestLog.GetQuestObjectives then
    local objs = C_QuestLog.GetQuestObjectives(questID)
    if type(objs) == "table" then
      for _, obj in ipairs(objs) do
        if obj and obj.type == "item" and obj.numRequired and obj.numRequired > 0 then
          local itemName = ExtractObjectiveItemName(obj.text)
          if itemName then
            table.insert(results, {
              itemName = itemName,
              numRequired = obj.numRequired,
              numFulfilled = obj.numFulfilled or 0,
            })
          end
        end
      end
    end
  end
  return results
end

local function DetermineBoundState(bagEntry, itemName)
  if bagEntry then
    if bagEntry.unboundCount > 0 then
      return "T", bagEntry.unboundCount, bagEntry.itemID or 0
    elseif bagEntry.boundCount > 0 then
      return "B", 0, bagEntry.itemID or 0
    end
  end
  -- Fallback: check item cache by name if known
  local _, _, _, _, _, _, _, _, _, _, _, _, _, bindType = DBH.API.GetItemInfo(itemName)
  if bindType == 4 or bindType == 1 then
    return "B", 0, 0
  elseif bindType == 0 or bindType == 2 or bindType == 3 then
    return "T", 0, 0
  end
  return "U", 0, 0
end

function QuestSync:ScanLocalQuests()
  local bagByName = self:BuildLocalBagNameIndex()
  local rawEntries = GetQuestEntries()
  local quests = {} -- [questID] = { questID, title, objectives = { ... } }
  local localItemNames = {}

  for _, q in ipairs(rawEntries) do
    local itemObjs = GetQuestItemObjectives(q.questID)
    if #itemObjs > 0 then
      local objList = {}
      for _, obj in ipairs(itemObjs) do
        local key = obj.itemName:lower()
        localItemNames[key] = true
        local bagEntry = bagByName[key]
        local boundState, unboundCount, itemID = DetermineBoundState(bagEntry, obj.itemName)
        table.insert(objList, {
          itemName = obj.itemName,
          numRequired = obj.numRequired,
          numFulfilled = obj.numFulfilled,
          unboundCount = unboundCount,
          boundState = boundState, -- "T" tradeable, "B" bound, "U" unknown
          itemID = itemID,
        })
      end
      quests[q.questID] = {
        questID = q.questID,
        title = q.title,
        objectives = objList,
      }
    end
  end

  -- Also include uncapped bag counts for any item names needed by known peers' quests
  -- (handles when Partner has Westfall Stew in their log and WE looted 2 Okra without having the quest!)
  local extraItems = {} -- [lowerName] = { itemName, unboundCount, boundState, itemID }
  for _, peerData in pairs(DBH.state.peerQuests or {}) do
    for _, pq in pairs(peerData.quests or {}) do
      for _, pobj in ipairs(pq.objectives or {}) do
        local key = pobj.itemName and pobj.itemName:lower()
        if key and not localItemNames[key] and not extraItems[key] then
          local bagEntry = bagByName[key]
          local boundState, unboundCount, itemID = DetermineBoundState(bagEntry, pobj.itemName)
          if unboundCount > 0 or boundState == "B" then
            extraItems[key] = {
              itemName = pobj.itemName,
              unboundCount = unboundCount,
              boundState = boundState,
              itemID = itemID,
            }
          end
        end
      end
    end
  end

  local snapshot = {
    name = DBH:GetPlayerFullName(),
    guid = DBH:GetPlayerGUID(),
    quests = quests,
    extraItems = extraItems,
    bagByName = bagByName,
    updatedAt = GetTime(),
  }

  DBH.state.localQuests = snapshot
  return snapshot
end

-- =========================================================================
-- Compact Serialization
-- Format: guid|qID~title~name^req^ful^cnt^state^itemID,...;...|extraName^cnt^state^itemID,...
-- =========================================================================

function QuestSync:SerializeQuestSnapshot(snap)
  if not snap then
    return nil
  end

  local questIDs = {}
  for qID in pairs(snap.quests or {}) do
    table.insert(questIDs, qID)
  end
  table.sort(questIDs)

  local questParts = {}
  for _, qID in ipairs(questIDs) do
    local q = snap.quests[qID]
    local objParts = {}
    for _, o in ipairs(q.objectives or {}) do
      table.insert(objParts, string.format(
        "%s^%d^%d^%d^%s^%d",
        SanitizeText(o.itemName),
        o.numRequired or 0,
        o.numFulfilled or 0,
        o.unboundCount or 0,
        o.boundState or "U",
        o.itemID or 0
      ))
    end
    table.insert(questParts, string.format(
      "%d~%s~%s",
      qID,
      SanitizeText(q.title),
      table.concat(objParts, ",")
    ))
  end

  local extraKeys = {}
  for k in pairs(snap.extraItems or {}) do
    table.insert(extraKeys, k)
  end
  table.sort(extraKeys)

  local extraParts = {}
  for _, k in ipairs(extraKeys) do
    local e = snap.extraItems[k]
    table.insert(extraParts, string.format(
      "%s^%d^%s^%d",
      SanitizeText(e.itemName),
      e.unboundCount or 0,
      e.boundState or "U",
      e.itemID or 0
    ))
  end

  return string.format(
    "%s|%s|%s",
    snap.guid or "",
    table.concat(questParts, ";"),
    table.concat(extraParts, ",")
  )
end

function QuestSync:DeserializeQuestSnapshot(sender, payload)
  local guid, questsStr, extraStr = payload:match("^([^|]*)|([^|]*)|?(.*)$")
  if not guid then
    return nil
  end
  if guid == "" then
    guid = nil
  end

  local quests = {}
  if questsStr and questsStr ~= "" then
    for qToken in questsStr:gmatch("[^;]+") do
      local idStr, title, objsStr = qToken:match("^(%d+)~([^~]*)~(.*)$")
      local questID = tonumber(idStr)
      if questID and objsStr then
        local objectives = {}
        for oToken in objsStr:gmatch("[^,]+") do
          local name, reqStr, fulStr, cntStr, state, itemStr =
            oToken:match("^([^%^]+)%^(%d+)%^(%d+)%^(%d+)%^([TBU])%^(%d+)$")
          if name then
            table.insert(objectives, {
              itemName = name,
              numRequired = tonumber(reqStr) or 0,
              numFulfilled = tonumber(fulStr) or 0,
              unboundCount = tonumber(cntStr) or 0,
              boundState = state or "U",
              itemID = tonumber(itemStr) or 0,
            })
          end
        end
        if #objectives > 0 then
          quests[questID] = {
            questID = questID,
            title = title ~= "" and title or ("Quest #" .. tostring(questID)),
            objectives = objectives,
          }
        end
      end
    end
  end

  local extraItems = {}
  if extraStr and extraStr ~= "" then
    for eToken in extraStr:gmatch("[^,]+") do
      local name, cntStr, state, itemStr = eToken:match("^([^%^]+)%^(%d+)%^([TBU])%^(%d+)$")
      if name then
        extraItems[name:lower()] = {
          itemName = name,
          unboundCount = tonumber(cntStr) or 0,
          boundState = state or "U",
          itemID = tonumber(itemStr) or 0,
        }
      end
    end
  end

  return {
    name = DBH:NormalizeName(sender) or sender,
    guid = guid,
    quests = quests,
    extraItems = extraItems,
    updatedAt = GetTime(),
  }
end

function QuestSync:OnPeerQuests(sender, payload)
  local snap = self:DeserializeQuestSnapshot(sender, payload)
  if not snap then
    return
  end
  if DBH:IsSelf(snap.name, snap.guid) then
    return
  end

  DBH.state.peerQuests[snap.name] = snap
  if not DBH.state.activePeer or DBH.state.activePeer == DBH.state.mockPeerName then
    DBH.state.activePeer = snap.name
  end
  -- Rescan locally in case partner has a quest whose items we happen to hold in bags
  self:ScanLocalQuests()
  self:Recompute()
end

-- =========================================================================
-- Combined Dualbox Quest Plan & Split Calculator
-- =========================================================================

local function LookupOwnedInBagSnapshot(bagSnap, lowerName, itemID)
  if not bagSnap or type(bagSnap.items) ~= "table" then
    return 0, "U", 0
  end
  if itemID and itemID > 0 and bagSnap.items[itemID] then
    local cnt = bagSnap.items[itemID].count or 0
    if cnt > 0 then
      return cnt, "T", itemID
    end
  end
  if lowerName and lowerName ~= "" then
    for id, entry in pairs(bagSnap.items) do
      if entry and (entry.count or 0) > 0 then
        local nm = DBH.API.GetItemInfo(id)
        if nm and nm:lower() == lowerName then
          return entry.count, "T", id
        end
      end
    end
  end
  return 0, "U", 0
end

local function LookupOwnedForSnapshot(snap, lowerName, fallbackBagSnap, itemID)
  if snap then
    if snap.bagByName and snap.bagByName[lowerName] then
      local b = snap.bagByName[lowerName]
      if b.unboundCount > 0 then
        return b.unboundCount, "T", b.itemID or 0
      elseif b.boundCount > 0 then
        return 0, "B", b.itemID or 0
      end
    end
    for _, q in pairs(snap.quests or {}) do
      for _, o in ipairs(q.objectives or {}) do
        if o.itemName and o.itemName:lower() == lowerName then
          if (o.unboundCount or 0) > 0 or o.boundState == "B" then
            return o.unboundCount or 0, o.boundState or "U", o.itemID or 0
          end
        end
      end
    end
    local extra = snap.extraItems and snap.extraItems[lowerName]
    if extra and ((extra.unboundCount or 0) > 0 or extra.boundState == "B") then
      return extra.unboundCount or 0, extra.boundState or "U", extra.itemID or 0
    end
  end

  -- Fallback to synced tradeable BagSync snapshot (covers items held by partner even before Q| arrives or when partner doesn't have the quest)
  if fallbackBagSnap then
    local cnt, st, id = LookupOwnedInBagSnapshot(fallbackBagSnap, lowerName, itemID)
    if cnt > 0 then
      return cnt, st, id
    end
  end
  return 0, "U", 0
end

function QuestSync:ComputeQuestPlan(localQ, peerQ)
  local plan = {
    peerName = peerQ and peerQ.name or nil,
    quests = {},        -- ordered array of combined tradeable quests
    readyQuests = 0,
    totalQuests = 0,
    outgoingSplits = {}, -- aggregated { itemName, itemID, qty, questTitles = {...} }
    incomingSplits = {},
    byItemName = {},     -- [lowerName] = array of { questID, title, totalOwned, totalReq, myOwned, peerOwned, isReady, giveQty, receiveQty }
  }

  if not localQ then
    return plan
  end

  local allQuestIDs = {}
  local seen = {}
  for qID in pairs(localQ.quests or {}) do
    seen[qID] = true
    table.insert(allQuestIDs, qID)
  end
  if peerQ then
    for qID in pairs(peerQ.quests or {}) do
      if not seen[qID] then
        seen[qID] = true
        table.insert(allQuestIDs, qID)
      end
    end
  end
  table.sort(allQuestIDs)

  -- Track total demand per itemName across ALL active quests (so if two quests use the same item, splits account for both!)
  local aggMyReq = {}
  local aggPeerReq = {}
  local aggItemMeta = {}

  for _, qID in ipairs(allQuestIDs) do
    local lq = localQ.quests and localQ.quests[qID]
    local pq = peerQ and peerQ.quests and peerQ.quests[qID]
    local title = (lq and lq.title) or (pq and pq.title) or ("Quest #" .. tostring(qID))

    -- Merge objectives by lowercase itemName
    local objOrder = {}
    local objByKey = {}

    local function AddObjSource(sourceQuest, isLocal)
      if not sourceQuest then
        return
      end
      for _, o in ipairs(sourceQuest.objectives or {}) do
        local key = o.itemName:lower()
        local entry = objByKey[key]
        if not entry then
          entry = {
            itemName = o.itemName,
            key = key,
            myReq = 0,
            peerReq = 0,
            myState = "U",
            peerState = "U",
            itemID = 0,
          }
          objByKey[key] = entry
          table.insert(objOrder, entry)
        end
        if isLocal then
          entry.myReq = o.numRequired or 0
          entry.myState = o.boundState or "U"
        else
          entry.peerReq = o.numRequired or 0
          entry.peerState = o.boundState or "U"
        end
        if (o.itemID or 0) > 0 and entry.itemID == 0 then
          entry.itemID = o.itemID
        end
      end
    end

    AddObjSource(lq, true)
    AddObjSource(pq, false)

    local tradeableObjs = {}
    local readyCount = 0
    local allReady = true

    for _, e in ipairs(objOrder) do
      local peerKey = (peerQ and peerQ.name) or DBH.state.activePeer
      local peerBags = peerKey and DBH.state.peers and DBH.state.peers[peerKey] or nil
      local myOwned, myBagState, myItemID = LookupOwnedForSnapshot(localQ, e.key, DBH.state.localSnapshot, e.itemID)
      local peerOwned, peerBagState, peerItemID = LookupOwnedForSnapshot(peerQ, e.key, peerBags, (e.itemID > 0 and e.itemID) or myItemID)

      local isBound = (e.myState == "B") or (e.peerState == "B") or (myBagState == "B") or (peerBagState == "B")
      if not isBound then
        local itemID = e.itemID
        if itemID == 0 then
          itemID = (myItemID > 0 and myItemID) or (peerItemID > 0 and peerItemID) or 0
        end

        local totalReq = e.myReq + e.peerReq
        local totalOwned = myOwned + peerOwned
        local isReady = (totalReq > 0 and totalOwned >= totalReq)

        local mySurplus = math.max(0, myOwned - e.myReq)
        local peerNeed = math.max(0, e.peerReq - peerOwned)
        local giveQty = peerQ and math.min(mySurplus, peerNeed) or 0

        local peerSurplus = math.max(0, peerOwned - e.peerReq)
        local myNeed = math.max(0, e.myReq - myOwned)
        local receiveQty = peerQ and math.min(peerSurplus, myNeed) or 0

        if isReady then
          readyCount = readyCount + 1
        else
          allReady = false
        end

        local confirmedTradeable = (e.myState == "T") or (e.peerState == "T") or (myBagState == "T") or (peerBagState == "T")
        local objSummary = {
          questID = qID,
          title = title,
          itemName = e.itemName,
          key = e.key,
          itemID = itemID,
          confirmedTradeable = confirmedTradeable,
          myReq = e.myReq,
          peerReq = e.peerReq,
          totalReq = totalReq,
          myOwned = myOwned,
          peerOwned = peerOwned,
          totalOwned = totalOwned,
          remaining = math.max(0, totalReq - totalOwned),
          isReady = isReady,
          giveQty = giveQty,
          receiveQty = receiveQty,
        }
        table.insert(tradeableObjs, objSummary)

        plan.byItemName[e.key] = plan.byItemName[e.key] or {}
        table.insert(plan.byItemName[e.key], objSummary)

        aggMyReq[e.key] = (aggMyReq[e.key] or 0) + e.myReq
        aggPeerReq[e.key] = (aggPeerReq[e.key] or 0) + e.peerReq
        if not aggItemMeta[e.key] then
          aggItemMeta[e.key] = {
            itemName = e.itemName,
            itemID = itemID,
            myOwned = myOwned,
            peerOwned = peerOwned,
            titles = { title },
          }
        else
          if aggItemMeta[e.key].itemID == 0 and itemID > 0 then
            aggItemMeta[e.key].itemID = itemID
          end
          table.insert(aggItemMeta[e.key].titles, title)
        end
      end
    end

    if #tradeableObjs > 0 then
      local sharedStatus = "BOTH"
      if lq and not pq then
        sharedStatus = peerQ and "LOCAL_ONLY" or "SOLO"
      elseif pq and not lq then
        sharedStatus = "PEER_ONLY"
      end

      if allReady then
        plan.readyQuests = plan.readyQuests + 1
      end
      plan.totalQuests = plan.totalQuests + 1

      table.insert(plan.quests, {
        questID = qID,
        title = title,
        sharedStatus = sharedStatus,
        readyCount = readyCount,
        totalCount = #tradeableObjs,
        allReady = allReady,
        objectives = tradeableObjs,
      })
    end
  end

  -- Build aggregated outgoing & incoming split transfer lists (respecting combined demand across quests)
  if peerQ then
    local keys = {}
    for k in pairs(aggItemMeta) do
      table.insert(keys, k)
    end
    table.sort(keys)

    for _, k in ipairs(keys) do
      local meta = aggItemMeta[k]
      local myReq = aggMyReq[k] or 0
      local peerReq = aggPeerReq[k] or 0

      local mySurplus = math.max(0, meta.myOwned - myReq)
      local peerNeed = math.max(0, peerReq - meta.peerOwned)
      local giveQty = math.min(mySurplus, peerNeed)
      if giveQty > 0 then
        table.insert(plan.outgoingSplits, {
          itemName = meta.itemName,
          key = k,
          itemID = meta.itemID,
          qty = giveQty,
          myOwned = meta.myOwned,
          myReq = myReq,
          peerOwned = meta.peerOwned,
          peerReq = peerReq,
          titles = meta.titles,
        })
      end

      local peerSurplus = math.max(0, meta.peerOwned - peerReq)
      local myNeed = math.max(0, myReq - meta.myOwned)
      local recvQty = math.min(peerSurplus, myNeed)
      if recvQty > 0 then
        table.insert(plan.incomingSplits, {
          itemName = meta.itemName,
          key = k,
          itemID = meta.itemID,
          qty = recvQty,
          myOwned = meta.myOwned,
          myReq = myReq,
          peerOwned = meta.peerOwned,
          peerReq = peerReq,
          titles = meta.titles,
        })
      end
    end
  end

  return plan
end

function QuestSync:CheckReadyNotifications(plan)
  if not plan or not plan.peerName then
    return
  end
  for _, q in ipairs(plan.quests or {}) do
    local key = plan.peerName .. ":" .. tostring(q.questID)
    if q.sharedStatus == "BOTH" and q.allReady then
      if not announcedReadyQuests[key] then
        announcedReadyQuests[key] = true
        DBH:Print(string.format("|cff4ce080Quest Ready for BOTH:|r %s — all tradeable items collected!", q.title))
        if PlaySound and SOUNDKIT and SOUNDKIT.IG_QUEST_LIST_COMPLETE then
          pcall(PlaySound, SOUNDKIT.IG_QUEST_LIST_COMPLETE)
        end
      end
    else
      announcedReadyQuests[key] = nil
    end
  end
end

function QuestSync:GetQuestInfoForItemName(itemName)
  if not itemName then
    return nil
  end
  local plan = DBH.state.lastQuestPlan
  if not plan or not plan.byItemName then
    return nil
  end
  return plan.byItemName[itemName:lower()]
end

function QuestSync:Recompute()
  local localQ = DBH.state.localQuests or self:ScanLocalQuests()
  local peerKey = DBH.state.activePeer
  local peerQ = peerKey and DBH.state.peerQuests[peerKey] or nil

  local plan = self:ComputeQuestPlan(localQ, peerQ)
  DBH.state.lastQuestPlan = plan
  self:CheckReadyNotifications(plan)

  if DBH.UI then
    DBH.UI:Refresh()
  end
  if DBH.TradeHelper then
    DBH.TradeHelper:UpdateTradeButton()
  end
end

-- =========================================================================
-- Scanning & Scheduling
-- =========================================================================

function QuestSync:ScanAndSync(forceBroadcast)
  local snap = self:ScanLocalQuests()
  local payload = self:SerializeQuestSnapshot(snap)
  local now = GetTime()

  self:Recompute()

  if forceBroadcast or payload ~= lastSentQuestPayload or (now - lastSentQuestAt) > 30 then
    lastSentQuestPayload = payload
    lastSentQuestAt = now
    if DBH.Comm then
      DBH.Comm:BroadcastQuests(payload)
    end
  end
end

function QuestSync:ScheduleScan(forceBroadcast)
  if pendingScanTimer then
    return
  end
  pendingScanTimer = true
  if C_Timer and C_Timer.After then
    C_Timer.After(0.3, function()
      pendingScanTimer = false
      QuestSync:ScanAndSync(forceBroadcast)
    end)
  else
    pendingScanTimer = false
    self:ScanAndSync(forceBroadcast)
  end
end

function QuestSync:Initialize()
  local frame = CreateFrame("Frame")
  frame:RegisterEvent("QUEST_LOG_UPDATE")
  frame:RegisterEvent("QUEST_ACCEPTED")
  frame:RegisterEvent("QUEST_REMOVED")
  frame:RegisterEvent("BAG_UPDATE_DELAYED")
  frame:SetScript("OnEvent", function()
    QuestSync:ScheduleScan(false)
  end)

  if C_Timer and C_Timer.After then
    C_Timer.After(1.4, function()
      QuestSync:ScanAndSync(true)
    end)
  else
    self:ScanAndSync(true)
  end
end
