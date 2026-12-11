local _, DBH = ...

local BagOverlay = {}
DBH.BagOverlay = BagOverlay

local ARROW_TEXTURE = "Interface\\AddOns\\Pawn\\Textures\\UpgradeArrow"
local FALLBACK_TEXTURE = "Interface\\Buttons\\UI-MicroStream-Green"
local RIGHT_ROTATION = -math.pi / 2 -- rotates an up-pointing arrow 90 deg clockwise to point right (->)
local MAX_BAG_INDEX = NUM_BAG_SLOTS or 4

local baganatorRegistered = false
local blizzardHooked = false
local tooltipHooked = false

-- =========================================================================
-- Upgrade Lookup Helpers
-- =========================================================================

local function ExtractItemString(itemLink)
  if not itemLink then
    return nil
  end
  return itemLink:match("|H(item:[^|]+)|h")
end

-- Returns an array of { peerKey, peerName, pctInt, scaleName } if this unbound bag item
-- is a Pawn upgrade for any currently synced party partner; otherwise nil.
function BagOverlay:GetPartnerUpgradesForItem(itemLink, isBound)
  if isBound or not itemLink then
    return nil
  end
  if not DBH.db or not DBH.db.pawnEnabled then
    return nil
  end
  local itemString = ExtractItemString(itemLink)
  if not itemString then
    return nil
  end

  local matches = nil
  for peerKey, requests in pairs(DBH.state.outgoingGearUpgrades or {}) do
    for _, req in ipairs(requests) do
      if req.itemString == itemString then
        matches = matches or {}
        table.insert(matches, {
          peerKey = peerKey,
          peerName = DBH:ShortName(peerKey),
          pctInt = req.pctInt or 0,
          holderPctInt = req.holderPctInt or 0,
          scaleName = req.scaleName or "Pawn",
        })
        break
      end
    end
  end

  if matches and #matches > 1 then
    table.sort(matches, function(a, b)
      if a.pctInt ~= b.pctInt then
        return a.pctInt > b.pctInt
      end
      return a.peerName < b.peerName
    end)
  end

  return matches
end

function BagOverlay:IsBagSlotPartnerUpgrade(bag, slot)
  if not bag or not slot or bag < 0 or bag > MAX_BAG_INDEX then
    return nil
  end
  local info = DBH.API.GetContainerItemInfo(bag, slot)
  if not info or not info.hyperlink then
    return nil
  end
  if DBH.API.IsBagSlotBound(bag, slot, info) then
    return nil
  end
  return self:GetPartnerUpgradesForItem(info.hyperlink, false)
end

local function CreateRightArrowTexture(parent)
  local arrow = parent:CreateTexture(nil, "OVERLAY", nil, 7)
  local tex = (type(PawnIsReady) == "function") and ARROW_TEXTURE or FALLBACK_TEXTURE
  arrow:SetTexture(tex)
  arrow:SetSize(15, 15) -- square bounds prevent corner clipping when rotated 90 deg
  arrow:SetRotation(RIGHT_ROTATION)
  return arrow
end

-- =========================================================================
-- Baganator Corner Widget Integration
-- =========================================================================

function BagOverlay:TryRegisterBaganator()
  if baganatorRegistered then
    return
  end
  if not Baganator or not Baganator.API or not Baganator.API.RegisterCornerWidget then
    return
  end

  baganatorRegistered = true

  Baganator.API.RegisterCornerWidget(
    "Partner Upgrade (DBH)",
    "dbh_partner_upgrade",
    function(_, details)
      if not details or details.isBound or not details.itemLink then
        return false
      end
      -- Only show on this character's live carried bags (not bank or offline alt views)
      -- Note: Baganator stores itemLocation as a plain { bagID, slotIndex } table.
      local loc = details.itemLocation
      if type(loc) ~= "table" then
        return false
      end
      local bag
      if loc.IsBagAndSlot and loc:IsBagAndSlot() then
        bag = loc:GetBagAndSlot()
      elseif type(loc.bagID) == "number" then
        bag = loc.bagID
      end
      if not bag or bag < 0 or bag > MAX_BAG_INDEX then
        return false
      end
      return BagOverlay:GetPartnerUpgradesForItem(details.itemLink, false) ~= nil
    end,
    function(itemButton)
      return CreateRightArrowTexture(itemButton)
    end,
    { corner = "top_right", priority = 1 },
    true
  )
end

-- =========================================================================
-- Default Blizzard Bag Frame Integration
-- =========================================================================

local function GetOrCreateBlizzardArrow(itemButton)
  if not itemButton.__dbhPartnerArrow then
    local arrow = CreateRightArrowTexture(itemButton)
    arrow:SetPoint("TOPRIGHT", itemButton, "TOPRIGHT", -2, -2)
    arrow:Hide()
    itemButton.__dbhPartnerArrow = arrow
  end
  return itemButton.__dbhPartnerArrow
end

local function UpdateBlizzardItemButton(itemButton)
  if not itemButton or itemButton.isExtended then
    return
  end
  local bag = itemButton.GetBagID and itemButton:GetBagID() or (itemButton:GetParent() and itemButton:GetParent():GetID())
  local slot = itemButton:GetID()
  local matches = BagOverlay:IsBagSlotPartnerUpgrade(bag, slot)
  if matches then
    GetOrCreateBlizzardArrow(itemButton):Show()
  elseif itemButton.__dbhPartnerArrow then
    itemButton.__dbhPartnerArrow:Hide()
  end
end

local function UpdateBlizzardContainerFrame(containerFrame)
  if not containerFrame or not containerFrame:IsShown() then
    return
  end
  if containerFrame.EnumerateValidItems then
    for _, itemButton in containerFrame:EnumerateValidItems() do
      UpdateBlizzardItemButton(itemButton)
    end
  elseif containerFrame.size and containerFrame.GetName then
    local prefix = containerFrame:GetName() .. "Item"
    for i = 1, containerFrame.size do
      local itemButton = _G[prefix .. i]
      if itemButton then
        UpdateBlizzardItemButton(itemButton)
      end
    end
  end
end

function BagOverlay:InstallBlizzardHooks()
  if blizzardHooked then
    return
  end
  blizzardHooked = true

  if ContainerFrameMixin and ContainerFrameMixin.UpdateItems then
    hooksecurefunc(ContainerFrameMixin, "UpdateItems", UpdateBlizzardContainerFrame)
    if ContainerFrameCombinedBags then
      hooksecurefunc(ContainerFrameCombinedBags, "UpdateItems", UpdateBlizzardContainerFrame)
    end
    local numFrames = NUM_TOTAL_BAG_FRAMES or NUM_CONTAINER_FRAMES or 13
    for i = 1, numFrames do
      local bagFrame = _G["ContainerFrame" .. i]
      if bagFrame and bagFrame.UpdateItems then
        hooksecurefunc(bagFrame, "UpdateItems", UpdateBlizzardContainerFrame)
      end
    end
  elseif type(ContainerFrame_Update) == "function" then
    hooksecurefunc("ContainerFrame_Update", UpdateBlizzardContainerFrame)
  end
end

function BagOverlay:RefreshAll()
  self:TryRegisterBaganator()

  if baganatorRegistered and Baganator and Baganator.API and Baganator.API.RequestItemButtonsRefresh then
    local reason = Baganator.Constants and Baganator.Constants.RefreshReason and Baganator.Constants.RefreshReason.ItemWidgets
    if reason then
      Baganator.API.RequestItemButtonsRefresh({ reason })
    else
      Baganator.API.RequestItemButtonsRefresh()
    end
  end

  if ContainerFrameCombinedBags and ContainerFrameCombinedBags:IsShown() then
    UpdateBlizzardContainerFrame(ContainerFrameCombinedBags)
  end
  local numFrames = NUM_TOTAL_BAG_FRAMES or NUM_CONTAINER_FRAMES or 13
  for i = 1, numFrames do
    local bagFrame = _G["ContainerFrame" .. i]
    if bagFrame and bagFrame:IsShown() then
      UpdateBlizzardContainerFrame(bagFrame)
    end
  end
end

-- =========================================================================
-- Bag Item Tooltip Line ("-> Partner (+X%, Scale)")
-- =========================================================================

local function GetHoveredBagLocation(tooltip, tooltipData)
  -- 1. Modern TooltipDataProcessor guid lookup
  if tooltipData and tooltipData.guid and C_Item and C_Item.GetItemLocation then
    local ok, loc = pcall(C_Item.GetItemLocation, tooltipData.guid)
    if ok and loc and loc.IsBagAndSlot and loc:IsBagAndSlot() then
      local bag, slot = loc:GetBagAndSlot()
      return bag, slot
    end
  end

  -- 2. Inspect tooltip owner button (works for Baganator and Blizzard bag buttons)
  local owner = tooltip and tooltip.GetOwner and tooltip:GetOwner()
  if owner then
    local bag, slot
    if owner.BGR and type(owner.BGR.itemLocation) == "table" then
      bag = owner.BGR.itemLocation.bagID
      slot = owner.BGR.itemLocation.slotIndex
    elseif owner.GetBagID and owner.GetID then
      bag = owner:GetBagID()
      slot = owner:GetID()
    elseif owner.bagID ~= nil and owner.slotID ~= nil then
      bag = owner.bagID
      slot = owner.slotID
    elseif owner.GetParent and owner:GetParent() and owner:GetParent().GetID and owner.GetID then
      -- Avoid matching Character PaperDoll slots (whose parent is CharacterModelScene / PaperDollItemsFrame)
      local parentName = owner:GetParent():GetName()
      if parentName and parentName:match("^ContainerFrame") then
        bag = owner:GetParent():GetID()
        slot = owner:GetID()
      end
    end
    if type(bag) == "number" and type(slot) == "number" and bag >= 0 and bag <= MAX_BAG_INDEX and slot >= 1 then
      return bag, slot
    end
  end

  return nil, nil
end

function BagOverlay:AddTooltipLines(tooltip, tooltipData)
  if not tooltip or tooltip.__dbhBusy then
    return
  end
  if tooltip ~= GameTooltip then
    return
  end

  local bag, slot = GetHoveredBagLocation(tooltip, tooltipData)
  if not bag or not slot then
    return
  end

  local info = DBH.API.GetContainerItemInfo(bag, slot)
  if not info or not info.hyperlink or DBH.API.IsBagSlotBound(bag, slot, info) then
    return
  end

  local gearMatches = self:GetPartnerUpgradesForItem(info.hyperlink, false)
  local itemName = DBH.API.GetItemInfo(info.hyperlink)
  local questMatches = (itemName and DBH.QuestSync) and DBH.QuestSync:GetQuestInfoForItemName(itemName) or nil

  if (not gearMatches or #gearMatches == 0) and (not questMatches or #questMatches == 0) then
    return
  end

  tooltip.__dbhBusy = true
  pcall(function()
    tooltip:AddLine(" ")
    if gearMatches and #gearMatches > 0 then
      for _, m in ipairs(gearMatches) do
        local pctText = DBH.GearSync and DBH.GearSync:FormatPct(m.pctInt) or "UPG"
        tooltip:AddLine(
          string.format("DualBoxHelper: -> %s (%s, %s)", m.peerName, pctText, m.scaleName),
          0.25, 0.92, 0.78, true
        )
      end
    end
    if questMatches and #questMatches > 0 then
      local peerShort = DBH.state.activePeer and DBH:ShortName(DBH.state.activePeer) or "Partner"
      for _, q in ipairs(questMatches) do
        local status = q.isReady and "Ready for both!" or string.format("%d more needed", q.remaining or 0)
        local r, g, b = q.isReady and 0.30 or 0.96, q.isReady and 0.88 or 0.80, q.isReady and 0.48 or 0.30
        if DBH.state.activePeer then
          tooltip:AddLine(
            string.format("DualBoxHelper (%s): %d/%d combined (You: %d, %s: %d — %s)", q.title, q.totalOwned, q.totalReq, q.myOwned, peerShort, q.peerOwned, status),
            r, g, b, true
          )
        else
          tooltip:AddLine(
            string.format("DualBoxHelper (%s): %d/%d in bags", q.title, q.myOwned, q.myReq),
            r, g, b, true
          )
        end
      end
    end
  end)
  tooltip.__dbhBusy = nil
end

-- =========================================================================
-- Mob Tooltip Combined Quest Totals (Non-Soulbound Quest Items Only)
-- =========================================================================

local function IsSecret(value)
  return issecretvalue and issecretvalue(value)
end

local function StripColorCodes(text)
  if not text or IsSecret(text) then
    return ""
  end
  text = tostring(text)
  text = text:gsub("|c%x%x%x%x%x%x%x%x", "")
  text = text:gsub("|cn[^:]+:", "")
  text = text:gsub("|r", "")
  text = text:gsub("|T.-|t", "")
  return text
end

local function IsQuestObjectiveTradeable(obj, fallbackItemID)
  if not obj then
    return false
  end
  if obj.confirmedTradeable then
    return true
  end
  local checkID = (obj.itemID and obj.itemID > 0) and obj.itemID or fallbackItemID
  local lookup = checkID or obj.itemName
  if lookup then
    local _, _, _, _, _, _, _, _, _, _, _, _, _, bindType = DBH.API.GetItemInfo(lookup)
    if bindType ~= nil then
      -- 0 = None, 2 = BoE, 3 = BoU are tradeable; 1 = BoP and 4 = Quest-bound are soulbound
      return bindType ~= 1 and bindType ~= 4
    elseif type(checkID) == "number" and checkID > 0 then
      DBH.API.RequestLoadItemDataByID(checkID)
    end
  end
  return false
end

local function GetQuestieTooltipsModule()
  if not QuestieLoader or type(QuestieLoader.ImportModule) ~= "function" then
    return nil
  end
  local ok, mod = pcall(QuestieLoader.ImportModule, QuestieLoader, "QuestieTooltips")
  if ok and type(mod) == "table" and type(mod.lookupByKey) == "table" then
    return mod
  end
  return nil
end

local function CollectMobTradeableQuestMatches(tooltip, unitToken)
  local qPlan = DBH.state.lastQuestPlan
  if not qPlan or not qPlan.quests or #qPlan.quests == 0 then
    return nil
  end

  -- Build fast lookup by questID -> objectives
  local byQuestID = {}
  for _, q in ipairs(qPlan.quests) do
    byQuestID[q.questID] = q
  end

  local matches = {}
  local seenKey = {}

  local function AddMatch(obj, fallbackItemID)
    if not obj or not IsQuestObjectiveTradeable(obj, fallbackItemID) then
      return
    end
    local dedupe = tostring(obj.questID) .. ":" .. (obj.key or "")
    if not seenKey[dedupe] then
      seenKey[dedupe] = true
      table.insert(matches, obj)
    end
  end

  -- 1. Exact Questie NPC lookup via UnitGUID -> "m_<npcId>"
  local guid = unitToken and UnitGUID(unitToken)
  if (not guid or IsSecret(guid)) and UnitGUID then
    guid = UnitGUID("mouseover")
  end
  if guid and not IsSecret(guid) and type(guid) == "string" then
    local unitType, _, _, _, _, npcId = strsplit("-", guid)
    if (unitType == "Creature" or unitType == "Vehicle") and npcId and npcId ~= "" then
      local qTooltips = GetQuestieTooltipsModule()
      local entries = qTooltips and qTooltips.lookupByKey and qTooltips.lookupByKey["m_" .. npcId]
      if type(entries) == "table" then
        for _, rec in pairs(entries) do
          local qid = rec and rec.questId
          local objective = rec and rec.objective
          local q = qid and byQuestID[qid]
          if q and objective and objective.Type == "item" then
            local objDescLower = (type(objective.Description) == "string") and objective.Description:lower() or nil
            local objItemId = tonumber(objective.Id)
            for _, myObj in ipairs(q.objectives or {}) do
              local idMatch = objItemId and (myObj.itemID or 0) > 0 and myObj.itemID == objItemId
              local nameMatch = objDescLower and myObj.key and (objDescLower == myObj.key or objDescLower:find(myObj.key, 1, true) ~= nil)
              if idMatch or nameMatch then
                AddMatch(myObj, objItemId)
              end
            end
          end
        end
      end
    end
  end

  -- 2. Fallback: match already-rendered quest tooltip lines (works with Questie or Blizzard native tooltips)
  if #matches == 0 and qPlan.byItemName and tooltip and tooltip.NumLines and tooltip.GetName then
    local ttName = tooltip:GetName()
    if ttName then
      local numLines = tooltip:NumLines() or 0
      for i = 2, numLines do
        local leftFS = _G[ttName .. "TextLeft" .. i]
        local raw = leftFS and leftFS.GetText and leftFS:GetText()
        if raw and not IsSecret(raw) then
          local cleanLower = StripColorCodes(raw):lower()
          if cleanLower ~= "" and not cleanLower:find("dualboxhelper", 1, true) then
            for itemKey, objList in pairs(qPlan.byItemName) do
              if #itemKey >= 3 and cleanLower:find(itemKey, 1, true) then
                for _, obj in ipairs(objList) do
                  AddMatch(obj, nil)
                end
              end
            end
          end
        end
      end
    end
  end

  if #matches == 0 then
    return nil
  end
  return matches
end

function BagOverlay:AddUnitTooltipLines(tooltip)
  if not tooltip or tooltip ~= GameTooltip or tooltip.__dbhUnitBusy then
    return
  end
  if tooltip.IsForbidden and tooltip:IsForbidden() then
    return
  end
  if not DBH.state.activePeer then
    return
  end

  local name, unitToken = tooltip:GetUnit()
  if IsSecret(name) or IsSecret(unitToken) or not unitToken then
    return
  end

  -- Prevent duplicate lines if multiple tooltip hooks fire for the same hover
  local ttName = tooltip:GetName()
  if ttName then
    local numLines = tooltip:NumLines() or 0
    for i = 1, numLines do
      local fs = _G[ttName .. "TextLeft" .. i]
      local txt = fs and fs.GetText and fs:GetText()
      if txt and not IsSecret(txt) and tostring(txt):find("DualBoxHelper %(Combined%)", 1) then
        return
      end
    end
  end

  local matches = CollectMobTradeableQuestMatches(tooltip, unitToken)
  if not matches or #matches == 0 then
    return
  end

  local peerShort = DBH:ShortName(DBH.state.activePeer)
  local meShort = DBH:ShortName(DBH:GetPlayerFullName())
  local pFirst, pRest = peerShort:match("^(%S+)%s+(.+)$")
  local mFirst = meShort:match("^(%S+)")
  if pFirst and pRest and mFirst and pFirst:lower() == mFirst:lower() then
    peerShort = pRest
  end
  tooltip.__dbhUnitBusy = true
  pcall(function()
    tooltip:AddLine(" ")
    tooltip:AddLine("DualBoxHelper (Combined):", 0.30, 0.79, 0.94)
    for _, obj in ipairs(matches) do
      local status
      local r, g, b
      if obj.isReady then
        status = "Ready!"
        r, g, b = 0.30, 0.88, 0.48
      else
        status = string.format("%d left", obj.remaining or 0)
        r, g, b = 0.96, 0.82, 0.32
      end
      tooltip:AddDoubleLine(
        string.format("  %s", obj.itemName),
        string.format("%d/%d (You:%d %s:%d — %s)", obj.totalOwned or 0, obj.totalReq or 0, obj.myOwned or 0, peerShort, obj.peerOwned or 0, status),
        0.92, 0.95, 1.0,
        r, g, b
      )
    end
  end)
  tooltip.__dbhUnitBusy = nil
end

function BagOverlay:InstallTooltipHooks()
  if tooltipHooked then
    return
  end
  tooltipHooked = true

  if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
      BagOverlay:AddTooltipLines(tooltip, data)
    end)
    if Enum.TooltipDataType.Unit then
      TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tooltip)
        BagOverlay:AddUnitTooltipLines(tooltip)
      end)
    end
    return
  end

  if GameTooltip and type(GameTooltip.HookScript) == "function" then
    GameTooltip:HookScript("OnTooltipSetItem", function(owner)
      BagOverlay:AddTooltipLines(owner, nil)
    end)
    GameTooltip:HookScript("OnTooltipSetUnit", function(owner)
      BagOverlay:AddUnitTooltipLines(owner)
    end)
  end
end

function BagOverlay:Initialize()
  self:TryRegisterBaganator()
  self:InstallBlizzardHooks()
  self:InstallTooltipHooks()

  -- In case Baganator finishes loading slightly after DualBoxHelper
  local frame = CreateFrame("Frame")
  frame:RegisterEvent("ADDON_LOADED")
  frame:SetScript("OnEvent", function(_, _, addonName)
    if addonName == "Baganator" then
      BagOverlay:RefreshAll()
    end
  end)
end
