local _, DBH = ...

local UI = {}
DBH.UI = UI

local WINDOW_WIDTH = 460
local WINDOW_HEIGHT = 410
local ROW_HEIGHT = 30
local VISIBLE_ROWS = 7
local BACKDROP_TEMPLATE = BackdropTemplateMixin and "BackdropTemplate" or nil

local COLORS = {
  bg = { 0.08, 0.09, 0.12, 0.94 },
  panel = { 0.12, 0.14, 0.18, 0.9 },
  border = { 0.28, 0.34, 0.44, 0.95 },
  accent = { 0.30, 0.79, 0.94, 1.0 },
  good = { 0.30, 0.85, 0.48, 1.0 },
  gold = { 0.96, 0.78, 0.28, 1.0 },
  muted = { 0.65, 0.70, 0.78, 1.0 },
  purple = { 0.74, 0.56, 0.96, 1.0 },
  gearOut = { 0.25, 0.92, 0.78, 1.0 },
  gearIn = { 0.45, 0.82, 1.00, 1.0 },
}

local function ApplyBackdrop(frame, bg, border)
  if frame.SetBackdrop then
    frame:SetBackdrop({
      bgFile = "Interface\\Buttons\\WHITE8X8",
      edgeFile = "Interface\\Buttons\\WHITE8X8",
      edgeSize = 1,
      insets = { left = 1, right = 1, top = 1, bottom = 1 },
    })
    frame:SetBackdropColor(bg[1], bg[2], bg[3], bg[4])
    frame:SetBackdropBorderColor(border[1], border[2], border[3], border[4])
  end
end

local function SaveFramePosition(frame, dbKey)
  if not DBH.db then
    return
  end
  local point, _, relativePoint, x, y = frame:GetPoint(1)
  DBH.db[dbKey] = {
    point = point or "CENTER",
    relativePoint = relativePoint or "CENTER",
    x = math.floor((x or 0) + 0.5),
    y = math.floor((y or 0) + 0.5),
  }
end

local function RestoreFramePosition(frame, dbKey, fallbackPoint, fallbackX, fallbackY)
  local pos = DBH.db and DBH.db[dbKey]
  frame:ClearAllPoints()
  if pos and pos.point then
    frame:SetPoint(pos.point, UIParent, pos.relativePoint or pos.point, pos.x or 0, pos.y or 0)
  else
    frame:SetPoint(fallbackPoint, UIParent, fallbackPoint, fallbackX, fallbackY)
  end
end

local function CreatePillButton(parent, width, height, text, onClick)
  local btn = CreateFrame("Button", nil, parent, BACKDROP_TEMPLATE)
  btn:SetSize(width, height)
  ApplyBackdrop(btn, { 0.16, 0.19, 0.25, 0.95 }, COLORS.border)

  local label = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  label:SetPoint("CENTER", 0, 0)
  label:SetText(text)
  btn.label = label

  btn:SetScript("OnEnter", function(self)
    if self:IsEnabled() then
      self:SetBackdropBorderColor(COLORS.accent[1], COLORS.accent[2], COLORS.accent[3], 1)
    end
  end)
  btn:SetScript("OnLeave", function(self)
    if self.isActive then
      self:SetBackdropBorderColor(COLORS.accent[1], COLORS.accent[2], COLORS.accent[3], 1)
    else
      self:SetBackdropBorderColor(COLORS.border[1], COLORS.border[2], COLORS.border[3], 0.95)
    end
  end)
  btn:SetScript("OnClick", onClick)

  function btn:SetActive(active)
    self.isActive = active and true or false
    if self.isActive then
      self:SetBackdropColor(0.16, 0.34, 0.44, 0.98)
      self:SetBackdropBorderColor(COLORS.accent[1], COLORS.accent[2], COLORS.accent[3], 1)
      self.label:SetTextColor(1, 1, 1)
    else
      self:SetBackdropColor(0.16, 0.19, 0.25, 0.95)
      self:SetBackdropBorderColor(COLORS.border[1], COLORS.border[2], COLORS.border[3], 0.95)
      self.label:SetTextColor(0.82, 0.86, 0.92)
    end
  end

  return btn
end

-- =========================================================================
-- Floating Status Pill (Badge)
-- =========================================================================

function UI:CreateBadge()
  if self.badge then
    return
  end

  local badge = CreateFrame("Button", "DualBoxHelperBadge", UIParent, BACKDROP_TEMPLATE)
  badge:SetSize(168, 26)
  badge:SetFrameStrata("MEDIUM")
  badge:SetClampedToScreen(true)
  badge:SetMovable(true)
  badge:EnableMouse(true)
  badge:RegisterForDrag("LeftButton")
  badge:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  ApplyBackdrop(badge, COLORS.bg, COLORS.border)

  RestoreFramePosition(badge, "badgePos", "TOP", 0, -90)

  badge:SetScript("OnDragStart", function(self)
    self:StartMoving()
  end)
  badge:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    SaveFramePosition(self, "badgePos")
  end)
  badge:SetScript("OnClick", function(_, button)
    if button == "RightButton" then
      if DBH.BagSync then
        DBH.BagSync:ScanAndSync(true)
      end
    else
      UI:ToggleMainFrame()
    end
  end)
  badge:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:SetText("DualBoxHelper", COLORS.accent[1], COLORS.accent[2], COLORS.accent[3])
    GameTooltip:AddLine("Left-click: Open bag consolidation panel", 1, 1, 1)
    GameTooltip:AddLine("Right-click: Force sync with partner", 0.85, 0.85, 0.85)
    GameTooltip:AddLine("Drag: Move pill", 0.7, 0.7, 0.7)
    GameTooltip:Show()
  end)
  badge:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)

  local dot = badge:CreateTexture(nil, "ARTWORK")
  dot:SetSize(8, 8)
  dot:SetPoint("LEFT", 10, 0)
  dot:SetTexture("Interface\\Buttons\\WHITE8X8")
  dot:SetVertexColor(0.6, 0.65, 0.7, 1)
  badge.dot = dot

  local text = badge:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  text:SetPoint("LEFT", dot, "RIGHT", 7, 0)
  text:SetPoint("RIGHT", -8, 0)
  text:SetJustifyH("LEFT")
  text:SetText("DBH: Waiting...")
  badge.text = text

  self.badge = badge
  self:UpdateBadgeVisibility()
end

function UI:UpdateBadgeVisibility()
  if not self.badge then
    return
  end
  if not DBH.db.showBadge then
    self.badge:Hide()
    return
  end
  local plan = DBH.state.lastPlan
  local totalSavings = plan and ((plan.crossSlotsSaved or 0) + (plan.localSelfSlotsSaved or 0) + (plan.gearUpgradeCount or 0)) or 0
  if DBH.db.showBadgeOnlyWithSavings and totalSavings == 0 then
    self.badge:Hide()
  else
    self.badge:Show()
  end
end

-- =========================================================================
-- Custom Forever-Safe Scroll List
-- =========================================================================

local function CreateRow(parent, index)
  local row = CreateFrame("Button", nil, parent, BACKDROP_TEMPLATE)
  row:SetHeight(ROW_HEIGHT)
  row:SetPoint("LEFT", 0, 0)
  row:SetPoint("RIGHT", -18, 0)
  row:SetPoint("TOP", 0, -(index - 1) * ROW_HEIGHT)

  local bg = row:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  bg:SetColorTexture(0.14, 0.17, 0.22, (index % 2 == 0) and 0.55 or 0.30)
  row.bg = bg

  local hl = row:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints()
  hl:SetColorTexture(0.30, 0.79, 0.94, 0.12)

  local dirTag = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  dirTag:SetPoint("LEFT", 6, 0)
  dirTag:SetWidth(54)
  dirTag:SetJustifyH("LEFT")
  row.dirTag = dirTag

  local icon = row:CreateTexture(nil, "ARTWORK")
  icon:SetSize(22, 22)
  icon:SetPoint("LEFT", dirTag, "RIGHT", 4, 0)
  icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  row.icon = icon

  local nameText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  nameText:SetPoint("LEFT", icon, "RIGHT", 8, 0)
  nameText:SetPoint("RIGHT", -112, 0)
  nameText:SetJustifyH("LEFT")
  nameText:SetWordWrap(false)
  row.nameText = nameText

  local mathText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  mathText:SetPoint("RIGHT", -6, 0)
  mathText:SetWidth(104)
  mathText:SetJustifyH("RIGHT")
  row.mathText = mathText

  row:SetScript("OnEnter", function(self)
    if self.entry then
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      if self.entry.link then
        GameTooltip:SetHyperlink(self.entry.link)
      elseif self.entry.itemString then
        GameTooltip:SetHyperlink(self.entry.itemString)
      elseif self.entry.itemID then
        GameTooltip:SetItemByID(self.entry.itemID)
      end
      if self.entry.kind == "GEAR_OUT" or self.entry.kind == "GEAR_IN" then
        local pctText = DBH.GearSync and DBH.GearSync:FormatPct(self.entry.pctInt) or ""
        local who = (self.entry.kind == "GEAR_OUT")
          and (DBH.state.activePeer and DBH:ShortName(DBH.state.activePeer) or "Partner")
          or DBH:ShortName(DBH:GetPlayerFullName())
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(
          string.format("DualBoxHelper (Pawn): %s upgrade for %s (%s)", pctText, who, self.entry.scaleName or "Pawn"),
          0.25, 0.92, 0.78, true
        )
        if self.entry.holderPctInt and self.entry.holderPctInt > 0 then
          local holdText = DBH.GearSync and DBH.GearSync:FormatPct(self.entry.holderPctInt) or ""
          GameTooltip:AddLine(
            string.format("Holder's Pawn upgrade: %s (smaller benefit)", holdText),
            0.85, 0.78, 0.45, true
          )
        end
      end
      GameTooltip:Show()
    end
  end)
  row:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)

  row:Hide()
  return row
end

-- =========================================================================
-- Main DualBoxHelper Window
-- =========================================================================

function UI:CreateMainFrame()
  if self.frame then
    return
  end

  local f = CreateFrame("Frame", "DualBoxHelperMainFrame", UIParent, BACKDROP_TEMPLATE)
  f:SetSize(WINDOW_WIDTH, WINDOW_HEIGHT)
  f:SetFrameStrata("HIGH")
  f:SetClampedToScreen(true)
  f:SetMovable(true)
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  ApplyBackdrop(f, COLORS.bg, COLORS.border)
  RestoreFramePosition(f, "windowPos", "CENTER", 0, 40)

  f:SetScript("OnDragStart", function(self)
    self:StartMoving()
  end)
  f:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    SaveFramePosition(self, "windowPos")
  end)

  if UISpecialFrames then
    table.insert(UISpecialFrames, "DualBoxHelperMainFrame")
  end

  -- Title bar
  local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  title:SetPoint("TOPLEFT", 14, -12)
  title:SetText("|cff4cc9f0DualBoxHelper|r |cff8899aaBag Optimizer|r")

  local closeBtn = CreateFrame("Button", nil, f, "UIPanelCloseButton")
  closeBtn:SetPoint("TOPRIGHT", -4, -4)
  closeBtn:SetScript("OnClick", function()
    f:Hide()
  end)

  -- Summary card
  local summaryCard = CreateFrame("Frame", nil, f, BACKDROP_TEMPLATE)
  summaryCard:SetPoint("TOPLEFT", 12, -40)
  summaryCard:SetPoint("TOPRIGHT", -12, -40)
  summaryCard:SetHeight(64)
  ApplyBackdrop(summaryCard, COLORS.panel, COLORS.border)

  local savingsText = summaryCard:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  savingsText:SetPoint("TOPLEFT", 10, -8)
  savingsText:SetPoint("TOPRIGHT", -86, -8)
  savingsText:SetJustifyH("LEFT")
  f.savingsText = savingsText

  local peerBtn = CreatePillButton(summaryCard, 74, 20, "Partner", function()
    if DBH.BagSync then
      DBH.BagSync:CycleActivePeer()
    end
  end)
  peerBtn:SetPoint("TOPRIGHT", -8, -7)
  f.peerBtn = peerBtn

  local bagsText = summaryCard:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  bagsText:SetPoint("TOPLEFT", 10, -30)
  bagsText:SetPoint("TOPRIGHT", -10, -30)
  bagsText:SetJustifyH("LEFT")
  f.bagsText = bagsText

  local projectedText = summaryCard:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  projectedText:SetPoint("TOPLEFT", 10, -45)
  projectedText:SetPoint("TOPRIGHT", -10, -45)
  projectedText:SetJustifyH("LEFT")
  f.projectedText = projectedText

  -- Direction Mode Row
  local modeLabel = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  modeLabel:SetPoint("TOPLEFT", 14, -114)
  modeLabel:SetText("Stack rule:")
  modeLabel:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3])

  local modeButtons = {}
  local btnBalance = CreatePillButton(f, 78, 22, "Balance", function()
    DBH:SetDirectionPolicy("balance", nil, true)
  end)
  btnBalance:SetPoint("LEFT", modeLabel, "RIGHT", 8, 0)
  modeButtons.balance = btnBalance

  local btnOneWay = CreatePillButton(f, 76, 22, "One-Way", function()
    DBH:SetDirectionPolicy("oneway", nil, true)
  end)
  btnOneWay:SetPoint("LEFT", btnBalance, "RIGHT", 6, 0)
  modeButtons.oneway = btnOneWay

  local btnMe = CreatePillButton(f, 88, 22, "Keep on Me", function()
    DBH:SetDirectionPolicy("keeper", DBH:GetPlayerFullName(), true)
  end)
  btnMe:SetPoint("LEFT", btnOneWay, "RIGHT", 6, 0)
  modeButtons.me = btnMe

  local btnPartner = CreatePillButton(f, 94, 22, "Keep Partner", function()
    if DBH.state.activePeer then
      DBH:SetDirectionPolicy("keeper", DBH.state.activePeer, true)
    end
  end)
  btnPartner:SetPoint("LEFT", btnMe, "RIGHT", 6, 0)
  modeButtons.partner = btnPartner

  f.modeButtons = modeButtons

  -- List Container
  local listBox = CreateFrame("Frame", nil, f, BACKDROP_TEMPLATE)
  listBox:SetPoint("TOPLEFT", 12, -142)
  listBox:SetPoint("TOPRIGHT", -12, -142)
  listBox:SetHeight(VISIBLE_ROWS * ROW_HEIGHT + 8)
  ApplyBackdrop(listBox, COLORS.panel, COLORS.border)

  local scrollArea = CreateFrame("Frame", nil, listBox)
  scrollArea:SetPoint("TOPLEFT", 4, -4)
  scrollArea:SetPoint("BOTTOMRIGHT", -4, 4)
  scrollArea:EnableMouseWheel(true)

  local slider = CreateFrame("Slider", nil, scrollArea)
  slider:SetWidth(12)
  slider:SetPoint("TOPRIGHT", scrollArea, "TOPRIGHT", -1, 0)
  slider:SetPoint("BOTTOMRIGHT", scrollArea, "BOTTOMRIGHT", -1, 0)
  slider:SetOrientation("VERTICAL")
  slider:SetMinMaxValues(0, 0)
  slider:SetValue(0)
  slider:SetValueStep(1)
  slider:SetObeyStepOnDrag(true)
  slider:SetThumbTexture("Interface\\Buttons\\WHITE8X8")
  local thumb = slider:GetThumbTexture()
  thumb:SetSize(8, 26)
  thumb:SetVertexColor(0.45, 0.56, 0.70, 0.9)

  local track = slider:CreateTexture(nil, "BACKGROUND")
  track:SetAllPoints()
  track:SetColorTexture(0.10, 0.12, 0.16, 0.85)

  f.scrollOffset = 0
  f.displayEntries = {}

  slider:SetScript("OnValueChanged", function(_, value)
    f.scrollOffset = math.floor(value + 0.5)
    UI:RenderRows()
  end)

  scrollArea:SetScript("OnMouseWheel", function(_, delta)
    local low, high = slider:GetMinMaxValues()
    local nextVal = math.max(low, math.min(high, slider:GetValue() - delta))
    slider:SetValue(nextVal)
  end)

  f.slider = slider
  f.rows = {}
  for i = 1, VISIBLE_ROWS do
    f.rows[i] = CreateRow(scrollArea, i)
  end

  local emptyText = scrollArea:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  emptyText:SetPoint("CENTER", 0, 0)
  emptyText:SetWidth(WINDOW_WIDTH - 64)
  emptyText:SetJustifyH("CENTER")
  emptyText:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3])
  f.emptyText = emptyText

  -- Footer Buttons
  local syncBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
  syncBtn:SetSize(88, 24)
  syncBtn:SetPoint("BOTTOMLEFT", 12, 12)
  syncBtn:SetText("Sync Now")
  syncBtn:SetScript("OnClick", function()
    if DBH.BagSync then
      DBH.BagSync:ScanAndSync(true)
    end
    if DBH.GearSync then
      DBH.GearSync:ScanAndSync(true)
    end
  end)
  f.syncBtn = syncBtn

  local tradeBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
  tradeBtn:SetSize(124, 24)
  tradeBtn:SetPoint("LEFT", syncBtn, "RIGHT", 8, 0)
  tradeBtn:SetText("Trade Partner")
  tradeBtn:SetScript("OnClick", function()
    if DBH.TradeHelper then
      DBH.TradeHelper:InitiateTradeWithPartner()
    end
  end)
  f.tradeBtn = tradeBtn

  local stageBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
  stageBtn:SetSize(188, 24)
  stageBtn:SetPoint("BOTTOMRIGHT", -12, 12)
  stageBtn:SetText("Stage Trade")
  stageBtn:SetScript("OnClick", function()
    if DBH.TradeHelper then
      DBH.TradeHelper:StageRecommendedItems()
    end
  end)
  f.stageBtn = stageBtn

  f:Hide()
  self.frame = f
end

function UI:RenderRows()
  local f = self.frame
  if not f then
    return
  end

  local entries = f.displayEntries or {}
  local total = #entries
  local maxOffset = math.max(0, total - VISIBLE_ROWS)
  f.scrollOffset = math.min(f.scrollOffset or 0, maxOffset)

  f.slider:SetMinMaxValues(0, maxOffset)
  if f.slider:GetValue() ~= f.scrollOffset then
    f.slider:SetValue(f.scrollOffset)
  end
  f.slider:SetShown(maxOffset > 0)

  for i = 1, VISIBLE_ROWS do
    local row = f.rows[i]
    local entry = entries[f.scrollOffset + i]
    if entry then
      row.entry = entry
      row.itemID = entry.itemID
      local lookup = entry.link or entry.itemString or entry.itemID
      local name, link, _, _, _, _, _, _, _, icon = DBH.API.GetItemInfo(lookup)
      row.icon:SetTexture(icon or "Interface\\Icons\\INV_Misc_QuestionMark")
      row.nameText:SetText(link or entry.link or name or ("Item #" .. tostring(entry.itemID)))

      if entry.kind == "GEAR_OUT" then
        row.dirTag:SetText("GEAR ->")
        row.dirTag:SetTextColor(COLORS.gearOut[1], COLORS.gearOut[2], COLORS.gearOut[3])
        local pctText = DBH.GearSync and DBH.GearSync:FormatPct(entry.pctInt) or "UPG"
        row.mathText:SetText(string.format("|cff40ebc7%s|r  |cff9ab4c7Pawn|r", pctText))
      elseif entry.kind == "GEAR_IN" then
        row.dirTag:SetText("<- GEAR")
        row.dirTag:SetTextColor(COLORS.gearIn[1], COLORS.gearIn[2], COLORS.gearIn[3])
        local pctText = DBH.GearSync and DBH.GearSync:FormatPct(entry.pctInt) or "UPG"
        row.mathText:SetText(string.format("|cff73d1ff%s|r  |cff9ab4c7Pawn|r", pctText))
      elseif entry.kind == "OUT" then
        row.dirTag:SetText("GIVE ->")
        row.dirTag:SetTextColor(COLORS.good[1], COLORS.good[2], COLORS.good[3])
        row.mathText:SetText(string.format("|cff4ce080-%d|r  (%d+%d/%d)", entry.qty, entry.qty, entry.receiverExisting, entry.maxStack))
      elseif entry.kind == "IN" then
        row.dirTag:SetText("<- GET")
        row.dirTag:SetTextColor(COLORS.gold[1], COLORS.gold[2], COLORS.gold[3])
        row.mathText:SetText(string.format("|cfff5c747+%d|r  (%d+%d/%d)", entry.qty, entry.receiverExisting, entry.qty, entry.maxStack))
      else
        row.dirTag:SetText("LOCAL")
        row.dirTag:SetTextColor(COLORS.purple[1], COLORS.purple[2], COLORS.purple[3])
        row.mathText:SetText(string.format("|cffbd8ff5-%d slot%s|r (%d/%d)", entry.slotsSaved, entry.slotsSaved == 1 and "" or "s", entry.count, entry.maxStack))
      end

      row:Show()
    else
      row.entry = nil
      row.itemID = nil
      row:Hide()
    end
  end
end

function UI:UpdateActionButtons()
  local f = self.frame
  if not f then
    return
  end

  local plan = DBH.state.lastPlan
  local hasPeer = plan and plan.peerName ~= nil and plan.peerName ~= DBH.state.mockPeerName
  local outgoingCount = (plan and plan.outgoing and #plan.outgoing or 0) + (plan and plan.gearOutgoing and #plan.gearOutgoing or 0)

  if hasPeer then
    f.tradeBtn:Enable()
  else
    f.tradeBtn:Disable()
  end

  if DBH.state.tradeOpen and DBH.TradeHelper then
    local unstagedCount, totalOut = DBH.TradeHelper:GetUnstagedOutgoingCount()
    if totalOut > 0 and unstagedCount == 0 then
      f.stageBtn:SetText("Staged! Click Trade")
      f.stageBtn:Disable()
    elseif unstagedCount > 0 then
      local batch = math.min(6, unstagedCount)
      f.stageBtn:SetText(string.format("Stage Trade (%d item%s)", batch, batch == 1 and "" or "s"))
      f.stageBtn:Enable()
    else
      f.stageBtn:SetText("Nothing to Stage")
      f.stageBtn:Disable()
    end
  else
    if outgoingCount > 0 then
      f.stageBtn:SetText(string.format("Open Trade to Stage (%d)", math.min(6, outgoingCount)))
    else
      f.stageBtn:SetText("Stage Trade")
    end
    f.stageBtn:Disable()
  end
end

function UI:Refresh()
  local plan = DBH.state.lastPlan
  local crossSaved = plan and plan.crossSlotsSaved or 0
  local selfSaved = plan and plan.localSelfSlotsSaved or 0
  local gearCount = plan and plan.gearUpgradeCount or 0
  local hasPeer = plan and plan.peerName ~= nil

  -- Update Floating Pill
  if self.badge then
    if not hasPeer then
      if selfSaved > 0 then
        self.badge.dot:SetVertexColor(COLORS.purple[1], COLORS.purple[2], COLORS.purple[3], 1)
        self.badge.text:SetText(string.format("DBH: Stack %d local", selfSaved))
      else
        self.badge.dot:SetVertexColor(0.6, 0.65, 0.7, 1)
        self.badge.text:SetText("DBH: Waiting for alt")
      end
    elseif crossSaved > 0 and gearCount > 0 then
      self.badge.dot:SetVertexColor(COLORS.gearOut[1], COLORS.gearOut[2], COLORS.gearOut[3], 1)
      self.badge.text:SetText(string.format("DBH: %d slot%s, %d gear!", crossSaved, crossSaved == 1 and "" or "s", gearCount))
    elseif gearCount > 0 then
      self.badge.dot:SetVertexColor(COLORS.gearOut[1], COLORS.gearOut[2], COLORS.gearOut[3], 1)
      self.badge.text:SetText(string.format("DBH: %d gear upgrade%s!", gearCount, gearCount == 1 and "" or "s"))
    elseif crossSaved > 0 then
      self.badge.dot:SetVertexColor(COLORS.good[1], COLORS.good[2], COLORS.good[3], 1)
      self.badge.text:SetText(string.format("DBH: Save %d slot%s!", crossSaved, crossSaved == 1 and "" or "s"))
    elseif selfSaved > 0 then
      self.badge.dot:SetVertexColor(COLORS.purple[1], COLORS.purple[2], COLORS.purple[3], 1)
      self.badge.text:SetText(string.format("DBH: Stack %d local", selfSaved))
    else
      self.badge.dot:SetVertexColor(COLORS.accent[1], COLORS.accent[2], COLORS.accent[3], 1)
      self.badge.text:SetText("DBH: Bags optimal")
    end
    self:UpdateBadgeVisibility()
  end

  if not self.frame then
    return
  end

  local f = self.frame
  local meShort = DBH:ShortName(DBH:GetPlayerFullName())
  local peerShort = hasPeer and DBH:ShortName(plan.peerName) or nil

  -- Peer switcher button
  local peers = DBH.BagSync and DBH.BagSync:GetPeerList() or {}
  if #peers > 1 then
    f.peerBtn.label:SetText("Next (" .. #peers .. ")")
    f.peerBtn:Show()
  else
    f.peerBtn:Hide()
  end

  -- Mode buttons highlight
  local mode = DBH.db.directionMode or "balance"
  local keeper = DBH.db.keeperName and DBH.db.keeperName:lower() or nil
  local meLower = DBH:GetPlayerFullName():lower()
  f.modeButtons.balance:SetActive(mode == "balance")
  f.modeButtons.oneway:SetActive(mode == "oneway")
  f.modeButtons.me:SetActive(mode == "keeper" and keeper == meLower)
  f.modeButtons.partner:SetActive(mode == "keeper" and keeper ~= nil and keeper ~= meLower)

  -- Summary text
  if not hasPeer then
    f.savingsText:SetText("|cffaab4c4No dualbox partner synced yet|r")
    f.bagsText:SetText(string.format("%s: %d/%d general slots free", meShort, plan and plan.localFree or 0, plan and plan.localTotal or 0))
    f.projectedText:SetText("|cff8899aaGroup with your alt (both running DualBoxHelper) or use /dbh test|r")
  else
    if crossSaved > 0 and gearCount > 0 then
      f.savingsText:SetText(string.format(
        "|cff4ce080Free %d slot%s|r + |cff40ebc7%d Pawn upgrade%s|r with %s",
        crossSaved, crossSaved == 1 and "" or "s",
        gearCount, gearCount == 1 and "" or "s",
        peerShort
      ))
    elseif gearCount > 0 then
      f.savingsText:SetText(string.format(
        "|cff40ebc7%d Pawn gear upgrade%s|r to trade with %s!",
        gearCount, gearCount == 1 and "" or "s",
        peerShort
      ))
    elseif crossSaved > 0 then
      f.savingsText:SetText(string.format("|cff4ce080Can free %d bag slot%s with %s!|r", crossSaved, crossSaved == 1 and "" or "s", peerShort))
    else
      f.savingsText:SetText(string.format("|cff4cc9f0Optimal with %s (0 slots or upgrades to trade)|r", peerShort))
    end
    f.bagsText:SetText(string.format(
      "%s: %d/%d free   |   %s: %d/%d free",
      meShort, plan.localFree or 0, plan.localTotal or 0,
      peerShort, plan.peerFree or 0, plan.peerTotal or 0
    ))
    if crossSaved > 0 then
      f.projectedText:SetText(string.format(
        "|cff88d4ffAfter stacking:|r %s %d free (%+d)   |   %s %d free (%+d)",
        meShort, plan.projectedLocalFree or 0, (plan.projectedLocalFree or 0) - (plan.localFree or 0),
        peerShort, plan.projectedPeerFree or 0, (plan.projectedPeerFree or 0) - (plan.peerFree or 0)
      ))
    elseif gearCount > 0 then
      f.projectedText:SetText("|cff40ebc7Pawn upgrades detected — hover items for stat % & scale, click Stage Trade.|r")
    elseif selfSaved > 0 then
      f.projectedText:SetText(string.format("|cffbd8ff5Tip: %d slot%s can be freed by stacking your own bags.|r", selfSaved, selfSaved == 1 and "" or "s"))
    else
      local pawnNote = (DBH.GearSync and DBH.GearSync:IsPawnActive()) and "Pawn active." or "Install/enable Pawn for gear upgrades."
      f.projectedText:SetText("|cff8899aaAll shared stacks consolidated. " .. pawnNote .. "|r")
    end
  end

  -- Build display rows: Pawn gear upgrades first (OUT then IN), then bag stack consolidations, then local self-stack
  local display = {}
  if plan then
    for _, g in ipairs(plan.gearOutgoing or {}) do
      table.insert(display, g)
    end
    for _, g in ipairs(plan.gearIncoming or {}) do
      table.insert(display, g)
    end
    for _, rec in ipairs(plan.allTransfers or {}) do
      table.insert(display, {
        kind = rec.direction,
        itemID = rec.itemID,
        qty = rec.qty,
        receiverExisting = rec.receiverExisting,
        maxStack = rec.maxStack,
      })
    end
    for _, loc in ipairs(plan.localSelfItems or {}) do
      table.insert(display, {
        kind = "LOCAL",
        itemID = loc.itemID,
        count = loc.count,
        maxStack = loc.maxStack,
        slotsSaved = loc.slotsSaved,
      })
    end
  end

  f.displayEntries = display
  if #display == 0 then
    if hasPeer then
      f.emptyText:SetText("No overlapping partial stacks or Pawn gear upgrades right now.")
    else
      f.emptyText:SetText("Waiting for partner's bag snapshot...\n\nMake sure both characters have DualBoxHelper enabled and are in the same party (or set /dbh partner Name).")
    end
    f.emptyText:Show()
  else
    f.emptyText:Hide()
  end

  self:RenderRows()
  self:UpdateActionButtons()
end

function UI:ShowMainFrame()
  if not self.frame then
    self:CreateMainFrame()
  end
  self:Refresh()
  self.frame:Show()
end

function UI:ToggleMainFrame()
  if not self.frame then
    self:CreateMainFrame()
  end
  if self.frame:IsShown() then
    self.frame:Hide()
  else
    self:ShowMainFrame()
  end
end

function UI:Initialize()
  self:CreateBadge()
  self:CreateMainFrame()
  self:Refresh()
end
