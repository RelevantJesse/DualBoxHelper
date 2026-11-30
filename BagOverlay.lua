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

function BagOverlay:InstallTooltipHooks()
  if tooltipHooked then
    return
  end
  tooltipHooked = true

  if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
      BagOverlay:AddTooltipLines(tooltip, data)
    end)
    return
  end

  if GameTooltip and type(GameTooltip.HookScript) == "function" then
    GameTooltip:HookScript("OnTooltipSetItem", function(owner)
      BagOverlay:AddTooltipLines(owner, nil)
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
