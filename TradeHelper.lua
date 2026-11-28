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

-- Find the best local bag slot(s) for staging a partial stack of itemID (never picks a full stack!)
local function FindPartialBagSlots(itemID, targetQty, maxStack, usedSlots)
  local snap = DBH.BagSync and DBH.BagSync:ScanLocalBags()
  if not snap or not snap.items[itemID] then
    return {}
  end

  local candidates = {}
  for _, s in ipairs(snap.items[itemID].slots) do
    local key = s.bag .. ":" .. s.slot
    if not s.isLocked and not usedSlots[key] and s.count < maxStack then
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
  local plan = DBH.state.lastPlan
  if plan and plan.peerName and plan.peerName:lower() == peerKey:lower() then
    stackOutgoing = plan.outgoing or {}
  elseif DBH.state.localSnapshot and DBH.BagSync then
    local computed = DBH.BagSync:ComputeConsolidationPlan(DBH.state.localSnapshot, peerSnap)
    stackOutgoing = computed.outgoing or {}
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
    local bagSlots = FindPartialBagSlots(rec.itemID, rec.qty, rec.maxStack, usedBagSlots)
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
    local bagSlots = FindPartialBagSlots(rec.itemID, rec.qty, rec.maxStack, used)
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

function TradeHelper:UpdateTradeButton()
  self:EnsureTradeFrameButton()
  local unstagedCount, totalOutgoing = self:GetUnstagedOutgoingCount()
  local emptySlots = DBH.state.tradeOpen and GetEmptyTradeSlots() or {}

  if self.tradeButton then
    if DBH.state.tradeOpen and totalOutgoing > 0 then
      if unstagedCount == 0 then
        self.tradeButton:SetText("DBH: Staged! Click Trade")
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
    elseif event == "TRADE_PLAYER_ITEM_CHANGED" or event == "TRADE_TARGET_ITEM_CHANGED" then
      TradeHelper:UpdateTradeButton()
    end
  end)
end
