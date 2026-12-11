local _, DBH = ...

local TradeHelper = {}
DBH.TradeHelper = TradeHelper

local MAX_TRADE_SLOTS = 6

local function GetEmptyTradeSlots()
  local empty = {}
  for slot = 1, MAX_TRADE_SLOTS do
    local name = GetTradePlayerItemInfo(slot)
    if not name then
      table.insert(empty, slot)
    end
  end
  return empty
end

function TradeHelper:GetFilledTradeSlotCount()
  local filled = 0
  for slot = 1, MAX_TRADE_SLOTS do
    if GetTradePlayerItemInfo(slot) then
      filled = filled + 1
    end
  end
  return filled
end

-- Find the best local bag slot(s) for staging a stack of itemID.
-- By default (allowFullStack == false), NEVER picks a full stack!
local function FindPartialBagSlots(itemID, targetQty, maxStack, usedSlots, allowFullStack)
  local snap = DBH.BagSync and DBH.BagSync:ScanLocalBags()
  if not snap or not snap.items[itemID] then
    return {}
  end

  local candidates = {}
  for _, s in ipairs(snap.items[itemID].slots) do
    local key = s.bag .. ":" .. s.slot
    if not s.isLocked and not usedSlots[key] and (allowFullStack or s.count < maxStack) then
      table.insert(candidates, s)
    end
  end

  if #candidates == 0 then
    return {}
  end

  -- 1. Prefer an exact match to targetQty
  for _, s in ipairs(candidates) do
    if s.count == targetQty then
      return { s }
    end
  end

  -- 2. Otherwise pick smallest partial stacks summing <= targetQty (handles unstacked local partials)
  table.sort(candidates, function(a, b)
    if a.count ~= b.count then
      return a.count < b.count
    end
    if a.bag ~= b.bag then
      return a.bag < b.bag
    end
    return a.slot < b.slot
  end)

  local picked = {}
  local sum = 0
  for _, s in ipairs(candidates) do
    if sum + s.count <= targetQty then
      table.insert(picked, s)
      sum = sum + s.count
      if sum == targetQty then
        break
      end
    end
  end

  return picked
end

function TradeHelper:FindPeerForTrade()
  local tradeGUID = DBH.state.tradePartnerGUID
  local tradeName = DBH.state.tradePartner

  if tradeGUID then
    for peerKey, peerSnap in pairs(DBH.state.peers) do
      if peerSnap.guid and peerSnap.guid == tradeGUID then
        return peerKey, peerSnap
      end
    end
  end
  if tradeName then
    local lower = tradeName:lower()
    for peerKey, peerSnap in pairs(DBH.state.peers) do
      if peerKey:lower() == lower then
        return peerKey, peerSnap
      end
    end
  end
  return nil, nil
end

function TradeHelper:GetOutgoingForActiveTrade()
  if not DBH.state.tradeOpen then
    return {}, {}
  end
  local peerKey, peerSnap = self:FindPeerForTrade()
  if not peerKey or not peerSnap then
    return {}, {}
  end

  local stackOutgoing = {}
  local seenStackIDs = {}
  local plan = DBH.state.lastPlan
  if plan and plan.peerName and plan.peerName:lower() == peerKey:lower() then
    for _, rec in ipairs(plan.outgoing or {}) do
      table.insert(stackOutgoing, rec)
      seenStackIDs[rec.itemID] = true
    end
  elseif DBH.state.localSnapshot and DBH.BagSync then
    local computed = DBH.BagSync:ComputeConsolidationPlan(DBH.state.localSnapshot, peerSnap)
    for _, rec in ipairs(computed.outgoing or {}) do
      table.insert(stackOutgoing, rec)
      seenStackIDs[rec.itemID] = true
    end
  end

  -- Also include bank-consolidation items that have already been withdrawn into our Bags!
  local bankPlan = DBH.state.lastBankPlan
  if bankPlan and bankPlan.peerName and bankPlan.peerName:lower() == peerKey:lower() then
    for _, rec in ipairs(bankPlan.outgoing or {}) do
      if rec.inBagsReady and not seenStackIDs[rec.itemID] then
        table.insert(stackOutgoing, rec)
        seenStackIDs[rec.itemID] = true
      end
    end
  end

  -- Also include proactive profession mat handoffs (e.g., Copper Ore -> Blacksmith)
  if plan and plan.peerName and plan.peerName:lower() == peerKey:lower() then
    for _, rec in ipairs(plan.profOutgoing or {}) do
      if not seenStackIDs[rec.itemID] then
        table.insert(stackOutgoing, rec)
        seenStackIDs[rec.itemID] = true
      end
    end
  end

  local gearOutgoing = {}
  if DBH.GearSync then
    gearOutgoing = select(1, DBH.GearSync:GetGearTransfersForPeer(peerKey)) or {}
  end

  return stackOutgoing, gearOutgoing
end

-- Find exact unlocked bag slot for an outgoing Pawn gear upgrade
local function FindGearBagSlot(rec, usedSlots)
  local function MatchesSlot(bag, slot)
    local key = bag .. ":" .. slot
    if usedSlots[key] then
      return false
    end
    local info = DBH.API.GetContainerItemInfo(bag, slot)
    if not info or info.isLocked or DBH.API.IsBagSlotBound(bag, slot, info) then
      return false
    end
    local itemString = info.hyperlink and info.hyperlink:match("|H(item:[^|]+)|h")
    return itemString == rec.itemString
  end

  if rec.bag and rec.slot and MatchesSlot(rec.bag, rec.slot) then
    return { bag = rec.bag, slot = rec.slot }
  end

  local maxBag = NUM_BAG_SLOTS or 4
  for bag = 0, maxBag do
    local numSlots = DBH.API.GetContainerNumSlots(bag)
    for slot = 1, numSlots do
      if MatchesSlot(bag, slot) then
        return { bag = bag, slot = slot }
      end
    end
  end
  return nil
end

function TradeHelper:StageRecommendedItems()
  if not DBH.state.tradeOpen then
    DBH:Print("Open a trade window with your partner first.")
    return 0
  end

  local stackOutgoing, gearOutgoing = self:GetOutgoingForActiveTrade()
  local totalRecommendations = #stackOutgoing + #gearOutgoing
  if totalRecommendations == 0 then
    DBH:Print("No outgoing stacks or gear upgrades to stage for this trade.")
    return 0
  end

  local emptySlots = GetEmptyTradeSlots()
  if #emptySlots == 0 then
    DBH:Print("Trade window is already full (6/6 slots used).")
    return 0
  end

  local usedBagSlots = {}
  local stagedStacks = 0
  local stagedGear = 0
  local emptyIdx = 1

  local function StageSlot(bag, slot)
    local tradeSlot = emptySlots[emptyIdx]
    ClearCursor()
    DBH.API.PickupContainerItem(bag, slot)
    if CursorHasItem() then
      ClickTradeButton(tradeSlot)
      if not CursorHasItem() then
        usedBagSlots[bag .. ":" .. slot] = true
        emptyIdx = emptyIdx + 1
        return true
      else
        ClearCursor()
      end
    end
    return false
  end

  -- 1. Stage stackable partial consolidations first (these work even at 0 free slots!)
  for _, rec in ipairs(stackOutgoing) do
    if emptyIdx > #emptySlots then
      break
    end
    local bagSlots = FindPartialBagSlots(rec.itemID, rec.qty, rec.maxStack, usedBagSlots, rec.allowFullStack)
    for _, s in ipairs(bagSlots) do
      if emptyIdx > #emptySlots then
        break
      end
      if StageSlot(s.bag, s.slot) then
        stagedStacks = stagedStacks + 1
      end
    end
  end

  -- 2. Stage Pawn gear upgrades in remaining trade slots
  for _, rec in ipairs(gearOutgoing) do
    if emptyIdx > #emptySlots then
      break
    end
    local s = FindGearBagSlot(rec, usedBagSlots)
    if s and StageSlot(s.bag, s.slot) then
      stagedGear = stagedGear + 1
    end
  end

  local stagedCount = stagedStacks + stagedGear
  if stagedCount > 0 then
    local detailParts = {}
    if stagedStacks > 0 then
      table.insert(detailParts, string.format("%d stack%s", stagedStacks, stagedStacks == 1 and "" or "s"))
    end
    if stagedGear > 0 then
      table.insert(detailParts, string.format("%d gear upgrade%s", stagedGear, stagedGear == 1 and "" or "s"))
    end
    local remaining = math.max(0, totalRecommendations - stagedCount)
    if remaining > 0 then
      DBH:Print(string.format("Staged %s into trade (%d more for next trade).", table.concat(detailParts, " + "), remaining))
    else
      DBH:Print(string.format("Staged %s into trade. Click Trade to accept!", table.concat(detailParts, " + ")))
    end
  else
    DBH:Print("Could not stage items (items may already be in trade or locked).")
  end

  self:UpdateTradeButton()
  return stagedCount
end

function TradeHelper:InitiateTradeWithPartner()
  local peerName = DBH.state.activePeer
  if not peerName then
    DBH:Print("No partner synced yet.")
    return
  end
  if peerName == DBH.state.mockPeerName then
    DBH:Print("Mock partner active — turn off /dbh test to trade a real character.")
    return
  end

  local peerSnap = DBH.state.peers[peerName]
  local unit = DBH:FindPartyUnitForPeer(peerName, peerSnap and peerSnap.guid or nil)
  if not unit then
    DBH:Print(DBH:ShortName(peerName) .. " is not in your current party/raid.")
    return
  end

  if CheckInteractDistance and not CheckInteractDistance(unit, 2) then
    DBH:Print("Move closer to " .. DBH:ShortName(peerName) .. " to initiate trade.")
    return
  end

  -- WoW blocks trading while either player has their Bank window open.
  local peerBank = DBH.state.peerBanks and DBH.state.peerBanks[peerName]
  if DBH.state.bankOpen then
    if C_Bank and C_Bank.CloseBankFrame then
      pcall(C_Bank.CloseBankFrame)
    elseif CloseBankFrame then
      pcall(CloseBankFrame)
    end
    if peerBank and peerBank.isLive then
      DBH:Print("Closed your Bank — also close the Bank window on " .. DBH:ShortName(peerName) .. ", then click Trade Partner.")
      return
    end
    if C_Timer and C_Timer.After then
      local targetUnit = unit
      C_Timer.After(0.15, function()
        if InitiateTrade then
          InitiateTrade(targetUnit)
        end
      end)
      return
    end
  elseif peerBank and peerBank.isLive then
    DBH:Print(DBH:ShortName(peerName) .. " still has their Bank open — close their Bank window first so WoW allows trading.")
    return
  end

  if InitiateTrade then
    InitiateTrade(unit)
  end
end

-- =========================================================================
-- Docked Quick Button on Blizzard's TradeFrame
-- =========================================================================

function TradeHelper:EnsureTradeFrameButton()
  if self.tradeButton or not TradeFrame then
    return
  end

  local btn = CreateFrame("Button", "DualBoxHelperTradeStageButton", TradeFrame, "UIPanelButtonTemplate")
  btn:SetSize(156, 24)
  btn:SetPoint("BOTTOMLEFT", TradeFrame, "TOPLEFT", 6, 4)
  btn:SetText("DBH: Stage Trade")
  btn:SetScript("OnClick", function()
    TradeHelper:StageRecommendedItems()
  end)
  btn:SetScript("OnEnter", function(selfBtn)
    GameTooltip:SetOwner(selfBtn, "ANCHOR_TOP")
    GameTooltip:SetText("DualBoxHelper", 0.3, 0.8, 0.95)
    GameTooltip:AddLine("Loads up to 6 recommended partial stacks and Pawn gear upgrades into the trade window.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  btn:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  btn:Hide()

  self.tradeButton = btn

  local qBtn = CreateFrame("Button", "DualBoxHelperTradeQuestSplitButton", TradeFrame, "UIPanelButtonTemplate")
  qBtn:SetSize(156, 24)
  qBtn:SetPoint("LEFT", btn, "RIGHT", 6, 0)
  qBtn:SetText("DBH: Quest Split")
  qBtn:SetScript("OnClick", function()
    TradeHelper:StageQuestSplits()
  end)
  qBtn:SetScript("OnEnter", function(selfBtn)
    GameTooltip:SetOwner(selfBtn, "ANCHOR_TOP")
    GameTooltip:SetText("DualBoxHelper — Quest Turn-In Split", 0.3, 0.85, 0.55)
    GameTooltip:AddLine("Automatically splits exact tradeable quest item quantities from your stacks into the trade window so both characters can turn in.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  qBtn:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  qBtn:Hide()

  self.questTradeButton = qBtn
end

function TradeHelper:GetUnstagedOutgoingCount()
  local stackOutgoing, gearOutgoing = self:GetOutgoingForActiveTrade()
  local total = #stackOutgoing + #gearOutgoing
  if total == 0 then
    return 0, 0
  end
  local used = {}
  local unstaged = 0

  for _, rec in ipairs(stackOutgoing) do
    local bagSlots = FindPartialBagSlots(rec.itemID, rec.qty, rec.maxStack, used, rec.allowFullStack)
    if #bagSlots > 0 then
      for _, s in ipairs(bagSlots) do
        used[s.bag .. ":" .. s.slot] = true
      end
      unstaged = unstaged + 1
    end
  end

  for _, rec in ipairs(gearOutgoing) do
    local s = FindGearBagSlot(rec, used)
    if s then
      used[s.bag .. ":" .. s.slot] = true
      unstaged = unstaged + 1
    end
  end

  return unstaged, total
end

-- =========================================================================
-- Quest Turn-In Split Staging (uses SplitContainerItem for exact counts!)
-- =========================================================================

function TradeHelper:GetQuestSplitsForActiveTrade()
  if not DBH.state.tradeOpen or not DBH.QuestSync then
    return {}
  end
  local peerKey = self:FindPeerForTrade()
  if not peerKey then
    return {}
  end
  local plan = DBH.state.lastQuestPlan
  if plan and plan.peerName and plan.peerName:lower() == peerKey:lower() then
    return plan.outgoingSplits or {}
  end
  local localQ = DBH.state.localQuests or DBH.QuestSync:ScanLocalQuests()
  local peerQ = DBH.state.peerQuests and DBH.state.peerQuests[peerKey]
  if localQ and peerQ then
    local computed = DBH.QuestSync:ComputeQuestPlan(localQ, peerQ)
    return computed.outgoingSplits or {}
  end
  return {}
end

local function GetAlreadyTradedCountByItemName(lowerName)
  local traded = 0
  for slot = 1, MAX_TRADE_SLOTS do
    local name, _, quantity = GetTradePlayerItemInfo(slot)
    if name and name:lower() == lowerName then
      traded = traded + (quantity or 1)
    end
  end
  return traded
end

local function FindQuestSlotsForQty(lowerName, neededQty, usedSlots)
  if neededQty <= 0 or not DBH.QuestSync then
    return {}
  end
  local bagByName = DBH.QuestSync:BuildLocalBagNameIndex()
  local entry = bagByName[lowerName]
  if not entry then
    return {}
  end

  local available = {}
  for _, s in ipairs(entry.unboundSlots or {}) do
    local key = s.bag .. ":" .. s.slot
    if not s.isLocked and not usedSlots[key] and (s.count or 0) > 0 then
      table.insert(available, s)
    end
  end
  if #available == 0 then
    return {}
  end

  -- 1. Prefer an exact whole stack match (1 trade slot, no split needed)
  for _, s in ipairs(available) do
    if s.count == neededQty then
      return { { bag = s.bag, slot = s.slot, qty = neededQty, split = false } }
    end
  end

  -- 2. Next prefer the smallest single stack strictly larger than neededQty (1 trade slot via SplitContainerItem!)
  local bestLarger = nil
  for _, s in ipairs(available) do
    if s.count > neededQty then
      if not bestLarger or s.count < bestLarger.count then
        bestLarger = s
      end
    end
  end
  if bestLarger then
    return { { bag = bestLarger.bag, slot = bestLarger.slot, qty = neededQty, split = true } }
  end

  -- 3. Otherwise combine multiple smaller stacks (largest first), splitting the last if needed
  table.sort(available, function(a, b)
    return a.count > b.count
  end)
  local plan = {}
  local rem = neededQty
  for _, s in ipairs(available) do
    if rem <= 0 then
      break
    end
    if s.count <= rem then
      table.insert(plan, { bag = s.bag, slot = s.slot, qty = s.count, split = false })
      rem = rem - s.count
    else
      table.insert(plan, { bag = s.bag, slot = s.slot, qty = rem, split = true })
      rem = 0
    end
  end
  return plan
end

function TradeHelper:GetUnstagedQuestSplitCount()
  local splits = self:GetQuestSplitsForActiveTrade()
  if #splits == 0 then
    return 0, 0
  end
  local used = {}
  local unstaged = 0
  for _, sp in ipairs(splits) do
    local already = GetAlreadyTradedCountByItemName(sp.key)
    local rem = math.max(0, (sp.qty or 0) - already)
    if rem > 0 then
      local steps = FindQuestSlotsForQty(sp.key, rem, used)
      if #steps > 0 then
        for _, st in ipairs(steps) do
          used[st.bag .. ":" .. st.slot] = true
        end
        unstaged = unstaged + 1
      end
    end
  end
  return unstaged, #splits
end

function TradeHelper:StageQuestSplits()
  if not DBH.state.tradeOpen then
    DBH:Print("Open a trade window with your partner first.")
    return 0
  end

  local splits = self:GetQuestSplitsForActiveTrade()
  if #splits == 0 then
    DBH:Print("No quest turn-in items need splitting for this trade.")
    return 0
  end

  local emptySlots = GetEmptyTradeSlots()
  if #emptySlots == 0 then
    DBH:Print("Trade window is already full (6/6 slots used).")
    return 0
  end

  local usedBagSlots = {}
  local stagedItems = 0
  local emptyIdx = 1

  for _, sp in ipairs(splits) do
    if emptyIdx > #emptySlots then
      break
    end
    local already = GetAlreadyTradedCountByItemName(sp.key)
    local rem = math.max(0, (sp.qty or 0) - already)
    if rem > 0 then
      local steps = FindQuestSlotsForQty(sp.key, rem, usedBagSlots)
      local stagedForThis = false
      for _, st in ipairs(steps) do
        if emptyIdx > #emptySlots then
          break
        end
        local tradeSlot = emptySlots[emptyIdx]
        ClearCursor()
        if st.split then
          DBH.API.SplitContainerItem(st.bag, st.slot, st.qty)
        else
          DBH.API.PickupContainerItem(st.bag, st.slot)
        end
        if CursorHasItem() then
          ClickTradeButton(tradeSlot)
          if not CursorHasItem() then
            usedBagSlots[st.bag .. ":" .. st.slot] = true
            emptyIdx = emptyIdx + 1
            stagedForThis = true
          else
            ClearCursor()
          end
        end
      end
      if stagedForThis then
        stagedItems = stagedItems + 1
      end
    end
  end

  if stagedItems > 0 then
    DBH:Print(string.format("Staged %d quest turn-in item%s into trade. Click Trade to accept!", stagedItems, stagedItems == 1 and "" or "s"))
  else
    DBH:Print("All needed quest turn-in items are already staged or unavailable.")
  end

  self:UpdateTradeButton()
  return stagedItems
end

function TradeHelper:UpdateTradeButton()
  self:EnsureTradeFrameButton()
  local unstagedCount, totalOutgoing = self:GetUnstagedOutgoingCount()
  local unstagedQuests, totalQuests = self:GetUnstagedQuestSplitCount()
  local emptySlots = DBH.state.tradeOpen and GetEmptyTradeSlots() or {}

  local showMainBtn = DBH.state.tradeOpen and totalOutgoing > 0
  local showQuestBtn = DBH.state.tradeOpen and totalQuests > 0

  if self.tradeButton then
    if showMainBtn then
      if unstagedCount == 0 then
        if self:GetFilledTradeSlotCount() > 0 then
          self.tradeButton:SetText("DBH: Staged! Click Trade")
        else
          self.tradeButton:SetText("DBH: Nothing in Bags")
        end
        self.tradeButton:Disable()
      elseif #emptySlots == 0 then
        self.tradeButton:SetText("DBH: Trade Full (6/6)")
        self.tradeButton:Disable()
      else
        local canStage = math.min(unstagedCount, #emptySlots)
        self.tradeButton:SetText(string.format("DBH: Stage %d Item%s", canStage, canStage == 1 and "" or "s"))
        self.tradeButton:Enable()
      end
      self.tradeButton:Show()
    else
      self.tradeButton:Hide()
    end
  end

  if self.questTradeButton then
    if showQuestBtn then
      self.questTradeButton:ClearAllPoints()
      if showMainBtn and self.tradeButton then
        self.questTradeButton:SetPoint("LEFT", self.tradeButton, "RIGHT", 6, 0)
      else
        self.questTradeButton:SetPoint("BOTTOMLEFT", TradeFrame, "TOPLEFT", 6, 4)
      end

      if unstagedQuests == 0 then
        self.questTradeButton:SetText("DBH: Quest Staged!")
        self.questTradeButton:Disable()
      elseif #emptySlots == 0 then
        self.questTradeButton:SetText("DBH: Trade Full (6/6)")
        self.questTradeButton:Disable()
      else
        local canStage = math.min(unstagedQuests, #emptySlots)
        self.questTradeButton:SetText(string.format("DBH: Quest Split (%d)", canStage))
        self.questTradeButton:Enable()
      end
      self.questTradeButton:Show()
    else
      self.questTradeButton:Hide()
    end
  end

  if DBH.UI and DBH.UI.UpdateActionButtons then
    DBH.UI:UpdateActionButtons()
  end
end

function TradeHelper:Initialize()
  local frame = CreateFrame("Frame")
  frame:RegisterEvent("TRADE_SHOW")
  frame:RegisterEvent("TRADE_CLOSED")
  frame:RegisterEvent("TRADE_PLAYER_ITEM_CHANGED")
  frame:RegisterEvent("TRADE_TARGET_ITEM_CHANGED")
  frame:SetScript("OnEvent", function(_, event)
    if event == "TRADE_SHOW" then
      DBH.state.tradeOpen = true
      DBH.state.tradePartner = DBH:GetUnitFullName("npc")
      DBH.state.tradePartnerGUID = UnitGUID and UnitGUID("npc") or nil
      -- If trading with a known peer, automatically select them in UI
      local matchedKey = TradeHelper:FindPeerForTrade()
      if matchedKey then
        DBH.state.activePeer = matchedKey
        if DBH.BagSync then
          DBH.BagSync:Recompute()
        end
      end
      TradeHelper:UpdateTradeButton()
    elseif event == "TRADE_CLOSED" then
      DBH.state.tradeOpen = false
      DBH.state.tradePartner = nil
      DBH.state.tradePartnerGUID = nil
      TradeHelper:UpdateTradeButton()
      if DBH.BagSync then
        DBH.BagSync:ScheduleScan()
      end
      if DBH.GearSync then
        DBH.GearSync:ScheduleScan(false)
      end
      if DBH.QuestSync then
        DBH.QuestSync:ScheduleScan(false)
      end
      if DBH.BankSync then
        DBH.BankSync:ScheduleScan(false)
      end
    elseif event == "TRADE_PLAYER_ITEM_CHANGED" or event == "TRADE_TARGET_ITEM_CHANGED" then
      TradeHelper:UpdateTradeButton()
    end
  end)
end
