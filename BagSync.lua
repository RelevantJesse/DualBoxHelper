local _, DBH = ...

local BagSync = {}
DBH.BagSync = BagSync

local MAX_BAG_INDEX = NUM_BAG_SLOTS or 4
local pendingScanTimer = false
local pendingItemReload = {}
local lastSentSerialized = nil
local lastSentAt = 0

-- =========================================================================
-- Local Bag Scanning
-- =========================================================================

function BagSync:ScanLocalBags()
  local me = DBH:GetPlayerFullName()
  local freeGeneral = 0
  local totalGeneral = 0
  local totalFree = 0
  local items = {} -- [itemID] = { itemID, count, maxStack, slotCount, slots = { {bag, slot, count, locked}, ... } }
  local missingItemCache = false

  for bag = 0, MAX_BAG_INDEX do
    local numSlots = DBH.API.GetContainerNumSlots(bag)
    if numSlots and numSlots > 0 then
      local bagFree, bagType = DBH.API.GetContainerNumFreeSlots(bag)
      bagFree = bagFree or 0
      bagType = bagType or 0

      totalFree = totalFree + bagFree
      if bagType == 0 then
        freeGeneral = freeGeneral + bagFree
        totalGeneral = totalGeneral + numSlots
      end

      for slot = 1, numSlots do
        local info = DBH.API.GetContainerItemInfo(bag, slot)
        if info and info.itemID and not info.hasLoot then
          local isBound = DBH.API.IsBagSlotBound(bag, slot, info)
          if not isBound then
            local _, _, _, _, _, _, _, maxStack, _, _, _, _, _, bindType = DBH.API.GetItemInfo(info.itemID)
            if not maxStack then
              missingItemCache = true
              pendingItemReload[info.itemID] = true
              DBH.API.RequestLoadItemDataByID(info.itemID)
            elseif maxStack > 1 and bindType ~= 4 and bindType ~= 1 then
              local entry = items[info.itemID]
              if not entry then
                entry = {
                  itemID = info.itemID,
                  count = 0,
                  maxStack = maxStack,
                  slotCount = 0,
                  slots = {},
                }
                items[info.itemID] = entry
              end
              local qty = info.stackCount or 1
              entry.count = entry.count + qty
              entry.slotCount = entry.slotCount + 1
              table.insert(entry.slots, {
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

  local snapshot = {
    name = me,
    guid = DBH:GetPlayerGUID(),
    freeGeneral = freeGeneral,
    totalGeneral = totalGeneral,
    totalFree = totalFree,
    items = items,
    updatedAt = GetTime(),
    missingItemCache = missingItemCache,
  }

  DBH.state.localSnapshot = snapshot
  return snapshot
end

-- =========================================================================
-- Compact Serialization
-- Format: guid|freeGeneral|totalGeneral|totalFree|itemID:count:maxStack:slotCount,...
-- =========================================================================

function BagSync:SerializeSnapshot(snap)
  if not snap then
    return nil
  end
  local itemParts = {}
  local ids = {}
  for itemID in pairs(snap.items) do
    table.insert(ids, itemID)
  end
  table.sort(ids)

  for _, itemID in ipairs(ids) do
    local entry = snap.items[itemID]
    -- Only need to transmit items that either have a partial stack (count % maxStack > 0)
    -- or have multiple unstacked partial slots. Items that are purely exact full stacks
    -- can never save a bag slot by merging with a partner!
    local rem = entry.count % entry.maxStack
    local minSlots = math.ceil(entry.count / entry.maxStack)
    local isProfMat = DBH.ProfSync and DBH.ProfSync:GetProfessionTiersForItem(itemID) ~= nil
    if rem > 0 or entry.slotCount > minSlots or isProfMat then
      table.insert(itemParts, string.format("%d:%d:%d:%d", itemID, entry.count, entry.maxStack, entry.slotCount))
    end
  end

  return string.format(
    "%s|%d|%d|%d|%s",
    snap.guid or "",
    snap.freeGeneral or 0,
    snap.totalGeneral or 0,
    snap.totalFree or 0,
    table.concat(itemParts, ",")
  )
end

function BagSync:DeserializeSnapshot(sender, payload)
  local guid, freeG, totalG, totalF, itemsStr = payload:match("^([^|]*)|(%d+)|(%d+)|(%d+)|(.*)$")
  if not freeG then
    -- Legacy fallback without guid field
    guid = nil
    freeG, totalG, totalF, itemsStr = payload:match("^(%d+)|(%d+)|(%d+)|(.*)$")
  end
  if not freeG then
    return nil
  end
  if guid == "" then
    guid = nil
  end

  local items = {}
  if itemsStr and itemsStr ~= "" then
    for token in itemsStr:gmatch("[^,]+") do
      local idStr, countStr, maxStr, slotsStr = token:match("^(%d+):(%d+):(%d+):(%d+)$")
      local itemID = tonumber(idStr)
      local count = tonumber(countStr)
      local maxStack = tonumber(maxStr)
      local slotCount = tonumber(slotsStr)
      if itemID and count and maxStack and maxStack > 1 then
        items[itemID] = {
          itemID = itemID,
          count = count,
          maxStack = maxStack,
          slotCount = slotCount or math.ceil(count / maxStack),
        }
        -- Pre-warm item cache for tooltips and names
        if not DBH.API.GetItemInfo(itemID) then
          pendingItemReload[itemID] = true
          DBH.API.RequestLoadItemDataByID(itemID)
        end
      end
    end
  end

  return {
    name = DBH:NormalizeName(sender) or sender,
    guid = guid,
    freeGeneral = tonumber(freeG) or 0,
    totalGeneral = tonumber(totalG) or 0,
    totalFree = tonumber(totalF) or 0,
    items = items,
    updatedAt = GetTime(),
  }
end

-- =========================================================================
-- Peer Tracking
-- =========================================================================

function BagSync:OnPeerSnapshot(sender, payload)
  local snap = self:DeserializeSnapshot(sender, payload)
  if not snap then
    return
  end

  -- Never record ourselves as a peer (handles Forever surname/realm format differences)
  if DBH:IsSelf(snap.name, snap.guid) then
    return
  end

  local key = snap.name
  DBH.state.peers[key] = snap

  if not DBH.state.activePeer or DBH.state.activePeer == DBH.state.mockPeerName then
    DBH.state.activePeer = key
  end

  self:Recompute()
  if DBH.QuestSync then
    DBH.QuestSync:Recompute()
  end
  if DBH.BankSync then
    DBH.BankSync:Recompute()
  end
end

function BagSync:PruneMissingPeers()
  local manual = DBH.db and DBH.db.manualPartner
  for peerName in pairs(DBH.state.peers) do
    if peerName ~= DBH.state.mockPeerName then
      local inGroup = DBH:FindPartyUnitForName(peerName) ~= nil
      local isManual = manual and peerName:lower() == manual:lower()
      if not inGroup and not isManual then
        -- Keep briefly if recently updated (e.g. regrouping), prune after 5 minutes
        local snap = DBH.state.peers[peerName]
        if snap and (GetTime() - (snap.updatedAt or 0)) > 300 then
          DBH.state.peers[peerName] = nil
        end
      end
    end
  end

  if DBH.state.activePeer and not DBH.state.peers[DBH.state.activePeer] then
    DBH.state.activePeer = nil
    for peerName in pairs(DBH.state.peers) do
      DBH.state.activePeer = peerName
      break
    end
  end

  self:Recompute()
end

function BagSync:GetPeerList()
  local list = {}
  for name in pairs(DBH.state.peers) do
    table.insert(list, name)
  end
  table.sort(list)
  return list
end

function BagSync:CycleActivePeer()
  local list = self:GetPeerList()
  if #list <= 1 then
    return
  end
  local currentIdx = 1
  for i, name in ipairs(list) do
    if name == DBH.state.activePeer then
      currentIdx = i
      break
    end
  end
  local nextIdx = (currentIdx % #list) + 1
  DBH.state.activePeer = list[nextIdx]
  self:Recompute()
  if DBH.QuestSync then
    DBH.QuestSync:Recompute()
  end
  if DBH.BankSync then
    DBH.BankSync:Recompute()
  end
end

-- =========================================================================
-- Optimal Space-Saving Solver (Deterministic across both clients!)
-- =========================================================================

function BagSync:ComputeConsolidationPlan(localSnap, peerSnap)
  local plan = {
    localName = localSnap and localSnap.name or DBH:GetPlayerFullName(),
    peerName = peerSnap and peerSnap.name or nil,
    localFree = localSnap and localSnap.freeGeneral or 0,
    localTotal = localSnap and localSnap.totalGeneral or 0,
    peerFree = peerSnap and peerSnap.freeGeneral or 0,
    peerTotal = peerSnap and peerSnap.totalGeneral or 0,
    crossSlotsSaved = 0,
    localSelfSlotsSaved = 0,
    localSelfItems = {},   -- items where local char alone has unstacked partials
    outgoing = {},         -- items local char should GIVE to peer
    incoming = {},         -- items local char should RECEIVE from peer
    allTransfers = {},     -- combined list sorted for display
  }

  if not localSnap then
    return plan
  end

  -- 1. Check local self-stacking opportunities (e.g., 4 linen + 5 linen on same char)
  for itemID, entry in pairs(localSnap.items) do
    local minSlots = math.ceil(entry.count / entry.maxStack)
    if entry.slotCount > minSlots then
      local saved = entry.slotCount - minSlots
      plan.localSelfSlotsSaved = plan.localSelfSlotsSaved + saved
      table.insert(plan.localSelfItems, {
        itemID = itemID,
        count = entry.count,
        maxStack = entry.maxStack,
        slotCount = entry.slotCount,
        minSlots = minSlots,
        slotsSaved = saved,
      })
    end
  end
  table.sort(plan.localSelfItems, function(a, b)
    if a.slotsSaved ~= b.slotsSaved then
      return a.slotsSaved > b.slotsSaved
    end
    return a.itemID < b.itemID
  end)

  if not peerSnap then
    return plan
  end

  -- 2. Sort the two characters canonically by name so BOTH clients run the exact
  --    same simulation and always agree on every item's transfer direction!
  local charA, charB
  if localSnap.name:lower() <= peerSnap.name:lower() then
    charA, charB = localSnap, peerSnap
  else
    charA, charB = peerSnap, localSnap
  end

  -- Collect all shared items that save 1 full slot when merged
  local candidates = {}
  for itemID, itemA in pairs(charA.items) do
    local itemB = charB.items[itemID]
    if itemB then
      local maxStack = math.max(itemA.maxStack or 1, itemB.maxStack or 1)
      if maxStack > 1 then
        local remA = itemA.count % maxStack
        local remB = itemB.count % maxStack
        if remA > 0 and remB > 0 and (remA + remB) <= maxStack then
          table.insert(candidates, {
            itemID = itemID,
            maxStack = maxStack,
            remA = remA,
            remB = remB,
            countA = itemA.count,
            countB = itemB.count,
          })
        end
      end
    end
  end

  -- Sort candidates deterministically (by itemID ascending)
  table.sort(candidates, function(a, b)
    return a.itemID < b.itemID
  end)

  local mode = (DBH.db and DBH.db.directionMode) or "balance"
  local keeperLower = (DBH.db and DBH.db.keeperName) and DBH.db.keeperName:lower() or nil

  local simFreeA = charA.freeGeneral or 0
  local simFreeB = charB.freeGeneral or 0

  -- For "oneway", decide once which character gives everything (the one with fewer free slots)
  local oneWayFromA = true
  if mode == "oneway" then
    if simFreeA < simFreeB then
      oneWayFromA = true
    elseif simFreeB < simFreeA then
      oneWayFromA = false
    else
      -- Tie: send from whichever character has smaller total remainder sum
      local sumA, sumB = 0, 0
      for _, c in ipairs(candidates) do
        sumA = sumA + c.remA
        sumB = sumB + c.remB
      end
      oneWayFromA = (sumA <= sumB)
    end
  end

  for _, c in ipairs(candidates) do
    local fromA = true
    local routedProfID = nil

    if mode == "keeper" and keeperLower then
      if charA.name:lower() == keeperLower then
        fromA = false -- B gives to A (keeper)
      elseif charB.name:lower() == keeperLower then
        fromA = true  -- A gives to B (keeper)
      else
        -- Keeper is neither of these two chars; fallback to balance
        fromA = (simFreeA <= simFreeB)
      end
    else
      -- Smart profession routing: send Cloth->Tailor, Ore/Stone->BS/Eng/Miner, Leather->LW, Herbs->Alch, etc.
      local profWinner, profID = nil, nil
      if DBH.ProfSync then
        profWinner, profID = DBH.ProfSync:GetPreferredOwner(c.itemID, charA.name, charB.name)
      end
      if profWinner == "A" then
        fromA = false -- B gives to A (the crafter)
        routedProfID = profID
      elseif profWinner == "B" then
        fromA = true  -- A gives to B (the crafter)
        routedProfID = profID
      elseif mode == "oneway" then
        fromA = oneWayFromA
      else
        -- "balance": giver gains +1 free slot, receiver changes by 0.
        -- So whoever currently has FEWER free slots gives their partial stack!
        if simFreeA < simFreeB then
          fromA = true
        elseif simFreeB < simFreeA then
          fromA = false
        else
          -- Free slots equal: move the smaller partial stack (deterministic tie -> A gives)
          if c.remA < c.remB then
            fromA = true
          elseif c.remB < c.remA then
            fromA = false
          else
            fromA = true
          end
        end
      end
    end

    if fromA then
      simFreeA = simFreeA + 1
    else
      simFreeB = simFreeB + 1
    end

    local fromChar = fromA and charA or charB
    local toChar = fromA and charB or charA
    local transferQty = fromA and c.remA or c.remB
    local recvExisting = fromA and c.remB or c.remA
    local direction = (fromChar.name:lower() == localSnap.name:lower()) and "OUT" or "IN"

    local rec = {
      itemID = c.itemID,
      maxStack = c.maxStack,
      fromName = fromChar.name,
      toName = toChar.name,
      direction = direction, -- "OUT" (local gives) or "IN" (local receives)
      qty = transferQty,
      receiverExisting = recvExisting,
      mergedQty = transferQty + recvExisting,
      slotsSaved = 1,
      profID = routedProfID,
      profShort = routedProfID and DBH.ProfSync:GetShortLabel(routedProfID) or nil,
      profFull = routedProfID and DBH.ProfSync:GetFullName(routedProfID) or nil,
    }

    plan.crossSlotsSaved = plan.crossSlotsSaved + 1
    if direction == "OUT" then
      table.insert(plan.outgoing, rec)
    else
      table.insert(plan.incoming, rec)
    end
    table.insert(plan.allTransfers, rec)
  end

  -- Sort display list: outgoing first (actionable for this window), then incoming, then by itemID
  table.sort(plan.allTransfers, function(a, b)
    if a.direction ~= b.direction then
      return a.direction == "OUT"
    end
    return a.itemID < b.itemID
  end)

  if charA.name:lower() == localSnap.name:lower() then
    plan.projectedLocalFree = simFreeA
    plan.projectedPeerFree = simFreeB
  else
    plan.projectedLocalFree = simFreeB
    plan.projectedPeerFree = simFreeA
  end

  return plan
end

function BagSync:Recompute()
  local localSnap = DBH.state.localSnapshot or self:ScanLocalBags()
  local peerSnap = DBH.state.activePeer and DBH.state.peers[DBH.state.activePeer] or nil

  local plan = self:ComputeConsolidationPlan(localSnap, peerSnap)

  -- Attach Pawn gear upgrade transfers for the active peer
  local gearOut, gearIn = {}, {}
  if DBH.GearSync and plan.peerName then
    gearOut, gearIn = DBH.GearSync:GetGearTransfersForPeer(plan.peerName)
  end
  plan.gearOutgoing = gearOut
  plan.gearIncoming = gearIn
  plan.gearUpgradeCount = #gearOut + #gearIn

  -- Attach proactive profession mat handoffs (e.g., send Copper Ore to Blacksmith even when BS holds 0)
  local profOut, profIn = {}, {}
  if DBH.ProfSync and peerSnap then
    local plannedIDs = {}
    for _, rec in ipairs(plan.allTransfers or {}) do
      plannedIDs[rec.itemID] = true
    end
    profOut, profIn = DBH.ProfSync:ComputeProactiveMatTransfers(localSnap, peerSnap, plannedIDs)
  end
  plan.profOutgoing = profOut
  plan.profIncoming = profIn
  plan.profMatCount = #profOut + #profIn

  DBH.state.lastPlan = plan

  if DBH.BankSync and not self._inBankSync then
    self._inBankSync = true
    DBH.BankSync:Recompute()
    self._inBankSync = nil
  end

  if DBH.UI then
    DBH.UI:Refresh()
  end
  if DBH.BagOverlay then
    DBH.BagOverlay:RefreshAll()
  end
  if DBH.TradeHelper then
    DBH.TradeHelper:UpdateTradeButton()
  end
end

-- =========================================================================
-- Scanning & Sync Scheduling
-- =========================================================================

function BagSync:ScanAndSync(forceBroadcast)
  local snap = self:ScanLocalBags()
  local serialized = self:SerializeSnapshot(snap)

  self:Recompute()

  local now = GetTime()
  if forceBroadcast or serialized ~= lastSentSerialized or (now - lastSentAt) > 30 then
    lastSentSerialized = serialized
    lastSentAt = now
    if DBH.Comm then
      if forceBroadcast then
        DBH.Comm:SendHello(true)
      end
      DBH.Comm:BroadcastSnapshot(serialized)
    end
  end
end

function BagSync:ScheduleScan()
  if pendingScanTimer then
    return
  end
  pendingScanTimer = true
  if C_Timer and C_Timer.After then
    C_Timer.After(0.25, function()
      pendingScanTimer = false
      BagSync:ScanAndSync(false)
    end)
  else
    pendingScanTimer = false
    self:ScanAndSync(false)
  end
end

-- =========================================================================
-- Solo Test Mode (creates a mock partner using partial stacks in your bags)
-- =========================================================================

function BagSync:ToggleMockPartner()
  if DBH.state.mockEnabled then
    DBH.state.mockEnabled = false
    DBH.state.peers[DBH.state.mockPeerName] = nil
    if DBH.state.activePeer == DBH.state.mockPeerName then
      DBH.state.activePeer = nil
      for peerName in pairs(DBH.state.peers) do
        DBH.state.activePeer = peerName
        break
      end
    end
    self:Recompute()
    DBH:Print("Mock partner disabled.")
    return
  end

  local localSnap = self:ScanLocalBags()
  local mockItems = {}
  local matched = 0

  -- Build mock partial stacks complementary to items currently in your bags
  for itemID, entry in pairs(localSnap.items) do
    local rem = entry.count % entry.maxStack
    if rem > 0 and rem < entry.maxStack and matched < 6 then
      local partnerQty = math.min(entry.maxStack - rem, math.max(1, math.floor((entry.maxStack - rem) / 2)))
      mockItems[itemID] = {
        itemID = itemID,
        count = partnerQty,
        maxStack = entry.maxStack,
        slotCount = 1,
      }
      matched = matched + 1
    end
  end

  -- If your bags had no partial stacks, add a classic Linen Cloth / Peacebloom demo
  if matched == 0 then
    DBH:Print("Tip: Carry a partial stack of any stackable item (like Linen Cloth) to see live mock matches.")
  end

  DBH.state.mockEnabled = true
  DBH.state.peers[DBH.state.mockPeerName] = {
    name = DBH.state.mockPeerName,
    freeGeneral = math.max(0, (localSnap.freeGeneral or 2) - 1),
    totalGeneral = localSnap.totalGeneral or 64,
    totalFree = math.max(0, (localSnap.totalFree or 2) - 1),
    items = mockItems,
    updatedAt = GetTime(),
  }
  DBH.state.activePeer = DBH.state.mockPeerName
  self:Recompute()

  if DBH.UI then
    DBH.UI:ShowMainFrame()
  end
  DBH:Print(string.format("Mock partner enabled (%d matching partial stacks). Run /dbh test again to turn off.", matched))
end

function BagSync:Initialize()
  local frame = CreateFrame("Frame")
  frame:RegisterEvent("BAG_UPDATE_DELAYED")
  frame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
  frame:SetScript("OnEvent", function(_, event, arg1)
    if event == "BAG_UPDATE_DELAYED" then
      BagSync:ScheduleScan()
    elseif event == "GET_ITEM_INFO_RECEIVED" then
      if arg1 and pendingItemReload[arg1] then
        pendingItemReload[arg1] = nil
        BagSync:ScheduleScan()
      end
    end
  end)

  -- Initial scan & hello slightly after login
  if C_Timer and C_Timer.After then
    C_Timer.After(1.0, function()
      BagSync:ScanAndSync(true)
    end)
  else
    self:ScanAndSync(true)
  end
end
