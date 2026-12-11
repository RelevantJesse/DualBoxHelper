local _, DBH = ...

local BankSync = {}
DBH.BankSync = BankSync

local pendingScanTimer = false
local lastSentBankPayload = nil
local lastSentBankAt = 0

-- =========================================================================
-- Forever / Classic Bank Container Index Discovery
-- =========================================================================

function BankSync:GetBankBagIDs()
  local ids = {}
  -- WoW Forever (16001) & Retail use Enum.BagIndex.CharacterBankTab_1..9
  if Enum and Enum.BagIndex and Enum.BagIndex.CharacterBankTab_1 then
    local tabKeys = {
      "CharacterBankTab_1", "CharacterBankTab_2", "CharacterBankTab_3",
      "CharacterBankTab_4", "CharacterBankTab_5", "CharacterBankTab_6",
      "CharacterBankTab_7", "CharacterBankTab_8", "CharacterBankTab_9",
    }
    for _, key in ipairs(tabKeys) do
      local bagID = Enum.BagIndex[key]
      if bagID ~= nil then
        table.insert(ids, bagID)
      end
    end
  end

  -- Classic Era fallback (-1 main bank + bank bags NUM_BAG_SLOTS+1..NUM_BAG_SLOTS+7)
  if #ids == 0 then
    local mainBank = (Enum and Enum.BagIndex and Enum.BagIndex.Bank) or -1
    table.insert(ids, mainBank)
    local base = NUM_BAG_SLOTS or 4
    for i = 1, 7 do
      table.insert(ids, base + i)
    end
  end

  return ids
end

function BankSync:GetPlayerBagIDs()
  local ids = {}
  local maxBag = NUM_BAG_SLOTS or 4
  for bag = 0, maxBag do
    table.insert(ids, bag)
  end
  if Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag then
    local rBag = Enum.BagIndex.ReagentBag
    if rBag > maxBag and DBH.API.GetContainerNumSlots(rBag) > 0 then
      table.insert(ids, rBag)
    end
  end
  return ids
end

-- =========================================================================
-- Local Bank Scanning + SavedVariables Cache
-- =========================================================================

local function ScanContainerList(bagIDs)
  local freeSlots = 0
  local totalSlots = 0
  local occupiedSlots = 0
  local items = {} -- [itemID] = { itemID, count, maxStack, slotCount, slots = { {bag, slot, count, isLocked}, ... } }
  local anySlotsFound = false

  for _, bag in ipairs(bagIDs) do
    local numSlots = DBH.API.GetContainerNumSlots(bag)
    if numSlots and numSlots > 0 then
      anySlotsFound = true
      local bagFree, bagType = DBH.API.GetContainerNumFreeSlots(bag)
      bagFree = bagFree or 0
      bagType = bagType or 0
      if bagType == 0 then
        freeSlots = freeSlots + bagFree
        totalSlots = totalSlots + numSlots
      end

      for slot = 1, numSlots do
        local info = DBH.API.GetContainerItemInfo(bag, slot)
        if info and info.itemID then
          occupiedSlots = occupiedSlots + 1
          if not info.hasLoot then
            local isBound = DBH.API.IsBagSlotBound(bag, slot, info)
            if not isBound then
              local _, _, _, _, _, _, _, maxStack, _, _, _, _, _, bindType = DBH.API.GetItemInfo(info.itemID)
              if not maxStack then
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
  end

  return items, freeSlots, totalSlots, anySlotsFound, occupiedSlots
end

function BankSync:SaveBankCache(snap)
  if not DBH.db or not snap or not snap.scanned then
    return
  end
  DBH.db.bankCache = DBH.db.bankCache or {}
  local compactItems = {}
  for itemID, entry in pairs(snap.items or {}) do
    compactItems[itemID] = {
      itemID = itemID,
      count = entry.count,
      maxStack = entry.maxStack,
      slotCount = entry.slotCount,
    }
  end
  DBH.db.bankCache[snap.name] = {
    name = snap.name,
    guid = snap.guid,
    freeSlots = snap.freeSlots,
    totalSlots = snap.totalSlots,
    items = compactItems,
    savedAt = time(),
  }
end

function BankSync:LoadBankCache()
  if not DBH.db or not DBH.db.bankCache then
    return nil
  end
  local me = DBH:GetPlayerFullName()
  local cached = DBH.db.bankCache[me]
  if not cached then
    return nil
  end
  local items = {}
  for itemID, entry in pairs(cached.items or {}) do
    local id = tonumber(itemID) or entry.itemID
    if id and entry.count and entry.maxStack then
      items[id] = {
        itemID = id,
        count = entry.count,
        maxStack = entry.maxStack,
        slotCount = entry.slotCount or math.ceil(entry.count / entry.maxStack),
        slots = {},
      }
    end
  end
  return {
    name = me,
    guid = DBH:GetPlayerGUID(),
    freeSlots = cached.freeSlots or 0,
    totalSlots = cached.totalSlots or 0,
    items = items,
    scanned = true,
    isLive = false,
    savedAt = cached.savedAt or 0,
    updatedAt = GetTime(),
  }
end

function BankSync:ScanLocalBank()
  local me = DBH:GetPlayerFullName()
  if not DBH.state.bankOpen then
    -- Return cached bank snapshot if we have one
    if DBH.state.localBank and DBH.state.localBank.scanned then
      DBH.state.localBank.isLive = false
      return DBH.state.localBank
    end
    local cached = self:LoadBankCache()
    if cached then
      DBH.state.localBank = cached
      return cached
    end
    local empty = {
      name = me,
      guid = DBH:GetPlayerGUID(),
      freeSlots = 0,
      totalSlots = 0,
      items = {},
      scanned = false,
      isLive = false,
      savedAt = 0,
      updatedAt = GetTime(),
    }
    DBH.state.localBank = empty
    return empty
  end

  local items, freeSlots, totalSlots, anySlotsFound, occupiedSlots = ScanContainerList(self:GetBankBagIDs())
  -- Guard: if the bank reports occupied slots (freeSlots < totalSlots) yet GetContainerItemInfo
  -- returned 0 items, the bank container data isn't readable (e.g. closing/loading) — NEVER wipe cache!
  if not anySlotsFound or (totalSlots > 0 and freeSlots < totalSlots and occupiedSlots == 0) then
    return DBH.state.localBank or self:LoadBankCache()
  end

  local snap = {
    name = me,
    guid = DBH:GetPlayerGUID(),
    freeSlots = freeSlots,
    totalSlots = totalSlots,
    items = items,
    scanned = true,
    isLive = true,
    savedAt = time(),
    updatedAt = GetTime(),
  }
  DBH.state.localBank = snap
  self:SaveBankCache(snap)
  return snap
end

-- =========================================================================
-- Compact Serialization
-- Format: guid|scanned(0/1)|live(0/1)|freeSlots|totalSlots|itemID:count:maxStack:slotCount,...
-- =========================================================================

function BankSync:SerializeBankSnapshot(snap)
  if not snap then
    return nil
  end
  local ids = {}
  for itemID in pairs(snap.items or {}) do
    table.insert(ids, itemID)
  end
  table.sort(ids)

  local itemParts = {}
  for _, itemID in ipairs(ids) do
    local entry = snap.items[itemID]
    local rem = entry.count % entry.maxStack
    local minSlots = math.ceil(entry.count / entry.maxStack)
    if rem > 0 or entry.slotCount > minSlots then
      table.insert(itemParts, string.format("%d:%d:%d:%d", itemID, entry.count, entry.maxStack, entry.slotCount))
    end
  end

  return string.format(
    "%s|%d|%d|%d|%d|%s",
    snap.guid or "",
    snap.scanned and 1 or 0,
    snap.isLive and 1 or 0,
    snap.freeSlots or 0,
    snap.totalSlots or 0,
    table.concat(itemParts, ",")
  )
end

function BankSync:DeserializeBankSnapshot(sender, payload)
  local guid, scannedStr, liveStr, freeStr, totalStr, itemsStr =
    payload:match("^([^|]*)|(%d)|(%d)|(%d+)|(%d+)|(.*)$")
  if not scannedStr then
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
        if not DBH.API.GetItemInfo(itemID) then
          DBH.API.RequestLoadItemDataByID(itemID)
        end
      end
    end
  end

  return {
    name = DBH:NormalizeName(sender) or sender,
    guid = guid,
    scanned = (scannedStr == "1"),
    isLive = (liveStr == "1"),
    freeSlots = tonumber(freeStr) or 0,
    totalSlots = tonumber(totalStr) or 0,
    items = items,
    updatedAt = GetTime(),
  }
end

function BankSync:OnPeerBankSnapshot(sender, payload)
  local snap = self:DeserializeBankSnapshot(sender, payload)
  if not snap then
    return
  end
  if DBH:IsSelf(snap.name, snap.guid) then
    return
  end

  DBH.state.peerBanks[snap.name] = snap
  self:Recompute()
end

-- =========================================================================
-- Unified Bank Consolidation Solver (Local Bag->Bank + Cross-Char Bank/Bag!)
-- =========================================================================

local function BuildCombinedInventory(bagSnap, bankSnap)
  local combined = {}
  local function AddSource(snap, isBank)
    if not snap or not snap.items then
      return
    end
    for itemID, entry in pairs(snap.items) do
      local c = combined[itemID]
      if not c then
        c = {
          itemID = itemID,
          maxStack = entry.maxStack or 1,
          bagCount = 0,
          bankCount = 0,
          totalCount = 0,
        }
        combined[itemID] = c
      end
      if entry.maxStack and entry.maxStack > c.maxStack then
        c.maxStack = entry.maxStack
      end
      if isBank then
        c.bankCount = c.bankCount + (entry.count or 0)
      else
        c.bagCount = c.bagCount + (entry.count or 0)
      end
      c.totalCount = c.bagCount + c.bankCount
    end
  end
  AddSource(bagSnap, false)
  AddSource(bankSnap, true)
  return combined
end

function BankSync:ComputeBankPlan(localBags, localBank, peerBags, peerBank)
  local plan = {
    localName = DBH:GetPlayerFullName(),
    peerName = (peerBank and peerBank.name) or (peerBags and peerBags.name) or nil,
    localScanned = localBank and localBank.scanned or false,
    localLive = localBank and localBank.isLive or false,
    peerScanned = peerBank and peerBank.scanned or false,
    peerLive = peerBank and peerBank.isLive or false,
    localBankFree = localBank and localBank.freeSlots or 0,
    localBankTotal = localBank and localBank.totalSlots or 0,
    peerBankFree = peerBank and peerBank.freeSlots or 0,
    peerBankTotal = peerBank and peerBank.totalSlots or 0,
    localDepositCount = 0,
    crossSlotsSaved = 0,
    localBankSelfSaved = 0,
    localDeposits = {},      -- items in YOUR bags that stack into YOUR bank partial stacks
    localBankSelfItems = {}, -- unstacked duplicate partials inside YOUR bank
    outgoing = {},           -- items YOU should send to partner (location = "BANK" or "BAG" or "BOTH")
    incoming = {},           -- items partner should send to YOU
    allTransfers = {},
  }

  -- 1. Local Bank self-stacking & Local Bag -> Local Bank deposits
  if localBank and localBank.scanned then
    for itemID, bankEntry in pairs(localBank.items or {}) do
      local maxStack = bankEntry.maxStack or 1
      if maxStack > 1 then
        local minSlots = math.ceil(bankEntry.count / maxStack)
        if (bankEntry.slotCount or minSlots) > minSlots then
          local saved = bankEntry.slotCount - minSlots
          plan.localBankSelfSaved = plan.localBankSelfSaved + saved
          table.insert(plan.localBankSelfItems, {
            itemID = itemID,
            count = bankEntry.count,
            maxStack = maxStack,
            slotsSaved = saved,
          })
        end

        -- Check if local BAGS also hold a partial stack of this same item that merges into bank!
        local bagEntry = localBags and localBags.items and localBags.items[itemID]
        if bagEntry and bagEntry.count > 0 then
          local bankRem = bankEntry.count % maxStack
          local bagRem = bagEntry.count % maxStack
          if bankRem > 0 and bagRem > 0 and (bankRem + bagRem) <= maxStack then
            plan.localDepositCount = plan.localDepositCount + 1
            table.insert(plan.localDeposits, {
              kind = "BANK_DEPOSIT",
              itemID = itemID,
              qty = bagRem,
              bankExisting = bankRem,
              maxStack = maxStack,
              slotsSaved = 1,
            })
          end
        end
      end
    end
  end

  table.sort(plan.localDeposits, function(a, b) return a.itemID < b.itemID end)
  table.sort(plan.localBankSelfItems, function(a, b) return a.itemID < b.itemID end)

  if not plan.peerName or (not plan.localScanned and not plan.peerScanned) then
    return plan
  end

  -- 2. Cross-character Bank-involved consolidation (deterministic across both clients!)
  --    Involves any item where at least ONE character holds part of it in their Bank,
  --    and merging the two characters' combined (bag+bank) remainders frees 1 full slot!
  local localInv = BuildCombinedInventory(localBags, localBank)
  local peerInv = BuildCombinedInventory(peerBags, peerBank)

  local localWrap = {
    name = plan.localName,
    freeBank = plan.localBankFree,
    inv = localInv,
  }
  local peerWrap = {
    name = plan.peerName,
    freeBank = plan.peerBankFree,
    inv = peerInv,
  }

  local charA, charB
  if localWrap.name:lower() <= peerWrap.name:lower() then
    charA, charB = localWrap, peerWrap
  else
    charA, charB = peerWrap, localWrap
  end

  local candidates = {}
  for itemID, itemA in pairs(charA.inv) do
    local itemB = charB.inv[itemID]
    if itemB then
      -- Only include items where at least one character has some in their BANK
      -- (pure Bag <-> Bag items are already handled by the Bags & Gear tab!)
      if (itemA.bankCount > 0) or (itemB.bankCount > 0) then
        local maxStack = math.max(itemA.maxStack or 1, itemB.maxStack or 1)
        if maxStack > 1 then
          local remA = itemA.totalCount % maxStack
          local remB = itemB.totalCount % maxStack
          if remA > 0 and remB > 0 and (remA + remB) <= maxStack then
            table.insert(candidates, {
              itemID = itemID,
              maxStack = maxStack,
              remA = remA,
              remB = remB,
              itemA = itemA,
              itemB = itemB,
            })
          end
        end
      end
    end
  end

  table.sort(candidates, function(a, b) return a.itemID < b.itemID end)

  local mode = (DBH.db and DBH.db.directionMode) or "balance"
  local keeperLower = (DBH.db and DBH.db.keeperName) and DBH.db.keeperName:lower() or nil

  local simFreeA = charA.freeBank or 0
  local simFreeB = charB.freeBank or 0

  local oneWayFromA = true
  if mode == "oneway" then
    if simFreeA < simFreeB then
      oneWayFromA = true
    elseif simFreeB < simFreeA then
      oneWayFromA = false
    else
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
    local aOnlyBags = (c.itemA.bankCount == 0 and c.itemA.bagCount > 0)
    local bOnlyBags = (c.itemB.bankCount == 0 and c.itemB.bagCount > 0)

    if mode == "keeper" and keeperLower then
      if charA.name:lower() == keeperLower then
        fromA = false
      elseif charB.name:lower() == keeperLower then
        fromA = true
      else
        fromA = (simFreeA <= simFreeB)
      end
    elseif aOnlyBags and not bOnlyBags then
      -- Item is already in A's bags (e.g. just withdrawn!) and in B's bank:
      -- always send Bag -> Bank so withdrawing never flips trade direction!
      fromA = true
    elseif bOnlyBags and not aOnlyBags then
      -- Item is already in B's bags and in A's bank: always send B -> A!
      fromA = false
    else
      local profWinner, profID = nil, nil
      if DBH.ProfSync then
        profWinner, profID = DBH.ProfSync:GetPreferredOwner(c.itemID, charA.name, charB.name)
      end
      if profWinner == "A" then
        fromA = false
        routedProfID = profID
      elseif profWinner == "B" then
        fromA = true
        routedProfID = profID
      elseif mode == "oneway" then
        fromA = oneWayFromA
      else
        if simFreeA < simFreeB then
          fromA = true
        elseif simFreeB < simFreeA then
          fromA = false
        elseif c.remA < c.remB then
          fromA = true
        elseif c.remB < c.remA then
          fromA = false
        else
          fromA = true
        end
      end
    end

    if fromA and c.itemA.bankCount > 0 then
      simFreeA = simFreeA + 1
    elseif (not fromA) and c.itemB.bankCount > 0 then
      simFreeB = simFreeB + 1
    end

    local fromChar = fromA and charA or charB
    local toChar = fromA and charB or charA
    local fromItem = fromA and c.itemA or c.itemB
    local transferQty = fromA and c.remA or c.remB
    local recvExisting = fromA and c.remB or c.remA
    local direction = (fromChar.name:lower() == localWrap.name:lower()) and "OUT" or "IN"

    -- Determine whether the giver's partial stack is currently in Bags (ready to trade!) or Bank (needs withdraw!)
    local bagRem = (fromItem.bagCount or 0) % c.maxStack
    local bankRem = (fromItem.bankCount or 0) % c.maxStack
    local inBagsReady = (bagRem >= transferQty) or ((fromItem.bagCount or 0) >= transferQty and bankRem == 0)
    local needsWithdraw = (not inBagsReady) and ((fromItem.bankCount or 0) > 0)

    local rec = {
      kind = (direction == "OUT") and (needsWithdraw and "BANK_WITHDRAW" or "BANK_TRADE_OUT") or "BANK_IN",
      direction = direction,
      itemID = c.itemID,
      maxStack = c.maxStack,
      fromName = fromChar.name,
      toName = toChar.name,
      qty = transferQty,
      receiverExisting = recvExisting,
      mergedQty = transferQty + recvExisting,
      needsWithdraw = needsWithdraw,
      inBagsReady = inBagsReady,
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

  table.sort(plan.allTransfers, function(a, b)
    if a.direction ~= b.direction then
      return a.direction == "OUT"
    end
    if a.needsWithdraw ~= b.needsWithdraw then
      return a.needsWithdraw
    end
    return a.itemID < b.itemID
  end)

  if charA.name:lower() == localWrap.name:lower() then
    plan.projectedLocalBankFree = simFreeA
    plan.projectedPeerBankFree = simFreeB
  else
    plan.projectedLocalBankFree = simFreeB
    plan.projectedPeerBankFree = simFreeA
  end

  return plan
end

-- =========================================================================
-- One-Click Bank Actions (Withdraw Outgoing Partials & Deposit Local Matches)
-- =========================================================================

function BankSync:GetActionableCounts()
  local plan = DBH.state.lastBankPlan
  if not plan then
    return 0, 0, 0
  end
  local withdrawCount = 0
  local readyTradeCount = 0
  for _, rec in ipairs(plan.outgoing or {}) do
    if rec.needsWithdraw then
      withdrawCount = withdrawCount + 1
    elseif rec.inBagsReady then
      readyTradeCount = readyTradeCount + 1
    end
  end
  local depositCount = #(plan.localDeposits or {})
  return withdrawCount, depositCount, readyTradeCount
end

function BankSync:WithdrawOutgoingForTrade()
  if not DBH.state.bankOpen then
    DBH:Print("Open your Bank first to withdraw items for trading.")
    return 0
  end

  local bankSnap = self:ScanLocalBank()
  local plan = DBH.state.lastBankPlan
  if not plan or not plan.outgoing or #plan.outgoing == 0 then
    DBH:Print("No outgoing bank items to withdraw.")
    return 0
  end

  -- Count current free general bag slots so we don't try to over-withdraw
  local freeBagSlots = 0
  for _, bag in ipairs(self:GetPlayerBagIDs()) do
    local f, t = DBH.API.GetContainerNumFreeSlots(bag)
    if (t or 0) == 0 then
      freeBagSlots = freeBagSlots + (f or 0)
    end
  end

  if freeBagSlots == 0 then
    DBH:Print("Your bags are full (0 free slots). Make room or deposit items first.")
    return 0
  end

  local withdrawn = 0
  local withdrawnMap = {} -- [itemID] = qty withdrawn in this click
  for _, rec in ipairs(plan.outgoing) do
    if rec.needsWithdraw and withdrawn < freeBagSlots then
      local entry = bankSnap and bankSnap.items and bankSnap.items[rec.itemID]
      if entry and entry.slots then
        -- Prefer exact partial stack match (never pull a full stack of 20!)
        local targetSlot = nil
        local targetIdx = nil
        for idx, s in ipairs(entry.slots) do
          if not s.isLocked and s.count < rec.maxStack then
            if s.count == rec.qty then
              targetSlot = s
              targetIdx = idx
              break
            elseif not targetSlot or s.count < targetSlot.count then
              targetSlot = s
              targetIdx = idx
            end
          end
        end
        if targetSlot then
          DBH.API.UseContainerItem(targetSlot.bag, targetSlot.slot)
          withdrawn = withdrawn + 1
          withdrawnMap[rec.itemID] = (withdrawnMap[rec.itemID] or 0) + (targetSlot.count or 0)

          -- Optimistically update localBank immediately so closing the bank right after clicking
          -- Withdraw NEVER leaves a stale bank snapshot that double-counts items!
          entry.count = math.max(0, (entry.count or 0) - (targetSlot.count or 0))
          entry.slotCount = math.max(0, (entry.slotCount or 1) - 1)
          table.remove(entry.slots, targetIdx)
          if entry.count <= 0 then
            bankSnap.items[rec.itemID] = nil
          end
          bankSnap.freeSlots = (bankSnap.freeSlots or 0) + 1
        end
      end
    end
  end

  if withdrawn > 0 then
    -- Save optimistic bank state right away & broadcast so partner stays in sync even if you close bank immediately
    self:SaveBankCache(bankSnap)
    local payload = self:SerializeBankSnapshot(bankSnap)
    if payload and DBH.Comm then
      lastSentBankPayload = payload
      lastSentBankAt = GetTime()
      DBH.Comm:BroadcastBankSnapshot(payload)
    end
    DBH:Print(string.format("Withdrew %d partial stack%s from Bank into your Bags. Close Bank on both toons & open Trade to stage!", withdrawn, withdrawn == 1 and "" or "s"))
  else
    DBH:Print("No unlocked partial stacks found in your Bank to withdraw.")
  end

  -- Re-scan bags & bank shortly after server processes the move
  if DBH.BagSync then
    DBH.BagSync:ScheduleScan()
  end
  self:ScheduleScan(false)
  return withdrawn
end

function BankSync:DepositLocalMatches()
  if not DBH.state.bankOpen then
    DBH:Print("Open your Bank first to deposit matching stacks.")
    return 0
  end

  local bankSnap = self:ScanLocalBank()
  local bagSnap = DBH.BagSync and DBH.BagSync:ScanLocalBags()
  local plan = DBH.state.lastBankPlan
  if not plan or not plan.localDeposits or #plan.localDeposits == 0 then
    DBH:Print("No bag partial stacks match partial stacks in your Bank.")
    return 0
  end

  local deposited = 0
  for _, dep in ipairs(plan.localDeposits) do
    local entry = bagSnap and bagSnap.items and bagSnap.items[dep.itemID]
    if entry and entry.slots then
      local targetSlot = nil
      for _, s in ipairs(entry.slots) do
        if not s.isLocked and s.count < dep.maxStack then
          if s.count == dep.qty then
            targetSlot = s
            break
          elseif not targetSlot or s.count < targetSlot.count then
            targetSlot = s
          end
        end
      end
      if targetSlot then
        DBH.API.UseContainerItem(targetSlot.bag, targetSlot.slot)
        deposited = deposited + 1
        -- Optimistically reflect deposit in localBank immediately
        local bEntry = bankSnap and bankSnap.items and bankSnap.items[dep.itemID]
        if bEntry then
          bEntry.count = (bEntry.count or 0) + (targetSlot.count or 0)
        end
      end
    end
  end

  if deposited > 0 then
    self:SaveBankCache(bankSnap)
    local payload = self:SerializeBankSnapshot(bankSnap)
    if payload and DBH.Comm then
      lastSentBankPayload = payload
      lastSentBankAt = GetTime()
      DBH.Comm:BroadcastBankSnapshot(payload)
    end
    DBH:Print(string.format("Deposited %d matching partial stack%s into your Bank!", deposited, deposited == 1 and "" or "s"))
  else
    DBH:Print("Could not find unlocked bag stacks to deposit.")
  end

  if DBH.BagSync then
    DBH.BagSync:ScheduleScan()
  end
  self:ScheduleScan(false)
  return deposited
end

-- =========================================================================
-- Recompute & Scheduling
-- =========================================================================

function BankSync:Recompute()
  local localBags = DBH.state.localSnapshot or (DBH.BagSync and DBH.BagSync:ScanLocalBags())
  local localBank = DBH.state.localBank or self:ScanLocalBank()
  local peerKey = DBH.state.activePeer
  local peerBags = peerKey and DBH.state.peers and DBH.state.peers[peerKey] or nil
  local peerBank = peerKey and DBH.state.peerBanks and DBH.state.peerBanks[peerKey] or nil

  local plan = self:ComputeBankPlan(localBags, localBank, peerBags, peerBank)
  DBH.state.lastBankPlan = plan

  if DBH.UI then
    DBH.UI:Refresh()
  end
  if DBH.TradeHelper then
    DBH.TradeHelper:UpdateTradeButton()
  end
end

function BankSync:ScanAndSync(forceBroadcast)
  local snap = self:ScanLocalBank()
  local payload = self:SerializeBankSnapshot(snap)
  local now = GetTime()

  self:Recompute()

  if payload and (forceBroadcast or payload ~= lastSentBankPayload or (now - lastSentBankAt) > 30) then
    lastSentBankPayload = payload
    lastSentBankAt = now
    if DBH.Comm then
      DBH.Comm:BroadcastBankSnapshot(payload)
    end
  end
end

function BankSync:ScheduleScan(forceBroadcast)
  if pendingScanTimer then
    return
  end
  pendingScanTimer = true
  if C_Timer and C_Timer.After then
    C_Timer.After(0.25, function()
      pendingScanTimer = false
      BankSync:ScanAndSync(forceBroadcast)
    end)
  else
    pendingScanTimer = false
    self:ScanAndSync(forceBroadcast)
  end
end

function BankSync:Initialize()
  -- Load saved bank cache immediately on login
  DBH.state.localBank = self:LoadBankCache()

  local frame = CreateFrame("Frame")
  frame:RegisterEvent("BANKFRAME_OPENED")
  frame:RegisterEvent("BANKFRAME_CLOSED")
  frame:RegisterEvent("PLAYERBANKSLOTS_CHANGED")
  frame:RegisterEvent("BAG_UPDATE_DELAYED")
  if C_Bank then
    pcall(frame.RegisterEvent, frame, "BANK_TABS_CHANGED")
    pcall(frame.RegisterEvent, frame, "BANK_TAB_SETTINGS_UPDATED")
  end

  frame:SetScript("OnEvent", function(_, event)
    if event == "BANKFRAME_OPENED" then
      DBH.state.bankOpen = true
      BankSync:ScanAndSync(true)
    elseif event == "BANKFRAME_CLOSED" then
      -- Do NOT scan bank slots inside BANKFRAME_CLOSED: WoW clears GetContainerItemInfo
      -- before firing this event, which would overwrite the cached bank with empty items!
      DBH.state.bankOpen = false
      if DBH.state.localBank then
        DBH.state.localBank.isLive = false
      end
      BankSync:ScanAndSync(true)
    elseif event == "PLAYERBANKSLOTS_CHANGED" or event == "BANK_TABS_CHANGED" or event == "BANK_TAB_SETTINGS_UPDATED" then
      if DBH.state.bankOpen then
        BankSync:ScheduleScan(false)
      end
    elseif event == "BAG_UPDATE_DELAYED" then
      if DBH.state.bankOpen then
        BankSync:ScheduleScan(false)
      else
        BankSync:Recompute()
      end
    end
  end)

  if C_Timer and C_Timer.After then
    C_Timer.After(1.6, function()
      BankSync:ScanAndSync(true)
    end)
  else
    self:ScanAndSync(true)
  end
end
