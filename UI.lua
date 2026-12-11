local _, DBH = ...

local UI = {}
DBH.UI = UI

local WINDOW_WIDTH = 476
local WINDOW_HEIGHT = 446
local ROW_HEIGHT = 30
local VISIBLE_ROWS = 7
local BACKDROP_TEMPLATE = BackdropTemplateMixin and "BackdropTemplate" or nil
local TRACKER_WIDTH = 256
local TRACKER_MAX_LINES = 16
local TRACKER_LINE_HEIGHT = 17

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
  profOut = { 0.98, 0.68, 0.28, 1.0 },
  profIn = { 0.56, 0.88, 0.98, 1.0 },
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
      if DBH.GearSync then
        DBH.GearSync:ScanAndSync(true)
      end
      if DBH.QuestSync then
        DBH.QuestSync:ScanAndSync(true)
      end
      if DBH.BankSync then
        DBH.BankSync:ScanAndSync(true)
      end
      if DBH.ProfSync then
        DBH.ProfSync:ScanAndSync(true)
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
      if self.entry.kind == "QUEST_HDR" then
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(self.entry.title or "Quest", COLORS.gold[1], COLORS.gold[2], COLORS.gold[3])
        if self.entry.sharedStatus == "LOCAL_ONLY" then
          GameTooltip:AddLine("Your partner does not have this quest in their log yet.", 1, 0.72, 0.35, true)
        elseif self.entry.sharedStatus == "PEER_ONLY" then
          GameTooltip:AddLine("Only your partner has this quest in their log.", 1, 0.72, 0.35, true)
        elseif self.entry.allReady then
          GameTooltip:AddLine("All tradeable objectives are collected for both characters! Use Quest Split at turn-in.", 0.30, 0.88, 0.48, true)
        else
          GameTooltip:AddLine(string.format("%d of %d tradeable objectives ready for both characters.", self.entry.readyCount or 0, self.entry.totalCount or 0), 0.9, 0.9, 0.9, true)
        end
        GameTooltip:Show()
        return
      elseif self.entry.kind == "QUEST_OBJ" then
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if self.entry.itemID and self.entry.itemID > 0 then
          GameTooltip:SetItemByID(self.entry.itemID)
          GameTooltip:AddLine(" ")
        else
          GameTooltip:SetText(self.entry.itemName or "Quest Item", 1, 1, 1)
        end
        local peerShort = DBH.state.activePeer and DBH:ShortName(DBH.state.activePeer) or "Partner"
        GameTooltip:AddLine(string.format("Quest: %s", self.entry.title or ""), COLORS.gold[1], COLORS.gold[2], COLORS.gold[3])
        GameTooltip:AddLine(string.format("Combined: %d / %d", self.entry.totalOwned or 0, self.entry.totalReq or 0), 1, 1, 1)
        GameTooltip:AddLine(string.format("You: %d in bags (need %d)", self.entry.myOwned or 0, self.entry.myReq or 0), 0.85, 0.92, 1)
        if DBH.state.activePeer then
          GameTooltip:AddLine(string.format("%s: %d in bags (need %d)", peerShort, self.entry.peerOwned or 0, self.entry.peerReq or 0), 0.85, 0.92, 1)
        end
        if (self.entry.giveQty or 0) > 0 then
          GameTooltip:AddLine(string.format("At turn-in: Split %d -> %s", self.entry.giveQty, peerShort), 0.30, 0.88, 0.48)
        elseif (self.entry.receiveQty or 0) > 0 then
          GameTooltip:AddLine(string.format("At turn-in: Receive %d <- %s", self.entry.receiveQty, peerShort), 0.96, 0.78, 0.28)
        end
        GameTooltip:Show()
        return
      end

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
      elseif self.entry.profFull then
        local who = (self.entry.kind == "OUT" or self.entry.kind == "PROF_OUT" or self.entry.kind == "BANK_WITHDRAW" or self.entry.kind == "BANK_TRADE_OUT")
          and (DBH.state.activePeer and DBH:ShortName(DBH.state.activePeer) or "Partner")
          or DBH:ShortName(DBH:GetPlayerFullName())
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(
          string.format("DualBoxHelper: Smart Profession Routing -> %s (%s)", who, self.entry.profFull),
          0.98, 0.74, 0.34, true
        )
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
  title:SetText("|cff4cc9f0DualBoxHelper|r")

  -- Tab selector pills in title bar
  f.activeTab = "bags"
  local tabBags = CreatePillButton(f, 88, 22, "Bags & Gear", function()
    UI:SetActiveTab("bags")
  end)
  tabBags:SetPoint("LEFT", title, "RIGHT", 12, 0)

  local tabBank = CreatePillButton(f, 80, 22, "Bank", function()
    UI:SetActiveTab("bank")
  end)
  tabBank:SetPoint("LEFT", tabBags, "RIGHT", 5, 0)

  local tabQuests = CreatePillButton(f, 108, 22, "Quests", function()
    UI:SetActiveTab("quests")
  end)
  tabQuests:SetPoint("LEFT", tabBank, "RIGHT", 5, 0)
  f.tabButtons = { bags = tabBags, bank = tabBank, quests = tabQuests }

  local closeBtn = CreateFrame("Button", nil, f, "UIPanelCloseButton")
  closeBtn:SetPoint("TOPRIGHT", -4, -4)
  closeBtn:SetScript("OnClick", function()
    f:Hide()
  end)

  -- Summary card
  local summaryCard = CreateFrame("Frame", nil, f, BACKDROP_TEMPLATE)
  summaryCard:SetPoint("TOPLEFT", 12, -42)
  summaryCard:SetPoint("TOPRIGHT", -12, -42)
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
  bagsText:SetPoint("TOPLEFT", 10, -29)
  bagsText:SetPoint("TOPRIGHT", -10, -29)
  bagsText:SetJustifyH("LEFT")
  bagsText:SetWordWrap(false)
  f.bagsText = bagsText

  local projectedText = summaryCard:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  projectedText:SetPoint("TOPLEFT", 10, -45)
  projectedText:SetPoint("TOPRIGHT", -10, -45)
  projectedText:SetJustifyH("LEFT")
  projectedText:SetWordWrap(false)
  f.projectedText = projectedText

  -- Direction Mode Row (shown on Bags & Gear tab)
  local modeRow = CreateFrame("Frame", nil, f)
  modeRow:SetPoint("TOPLEFT", 12, -112)
  modeRow:SetPoint("TOPRIGHT", -12, -112)
  modeRow:SetHeight(26)
  f.modeRow = modeRow

  local modeLabel = modeRow:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  modeLabel:SetPoint("LEFT", 2, 0)
  modeLabel:SetText("Rule:")
  modeLabel:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3])

  local modeButtons = {}
  local btnBalance = CreatePillButton(modeRow, 68, 22, "Balance", function()
    DBH:SetDirectionPolicy("balance", nil, true)
  end)
  btnBalance:SetPoint("LEFT", modeLabel, "RIGHT", 6, 0)
  modeButtons.balance = btnBalance

  local btnOneWay = CreatePillButton(modeRow, 68, 22, "One-Way", function()
    DBH:SetDirectionPolicy("oneway", nil, true)
  end)
  btnOneWay:SetPoint("LEFT", btnBalance, "RIGHT", 5, 0)
  modeButtons.oneway = btnOneWay

  local btnMe = CreatePillButton(modeRow, 76, 22, "Keep Me", function()
    DBH:SetDirectionPolicy("keeper", DBH:GetPlayerFullName(), true)
  end)
  btnMe:SetPoint("LEFT", btnOneWay, "RIGHT", 5, 0)
  modeButtons.me = btnMe

  local btnPartner = CreatePillButton(modeRow, 86, 22, "Keep Alt", function()
    if DBH.state.activePeer then
      DBH:SetDirectionPolicy("keeper", DBH.state.activePeer, true)
    end
  end)
  btnPartner:SetPoint("LEFT", btnMe, "RIGHT", 5, 0)
  modeButtons.partner = btnPartner

  local btnProfs = CreatePillButton(modeRow, 94, 22, "Smart Profs", function()
    DBH.db.profRoutingEnabled = not DBH.db.profRoutingEnabled
    if DBH.BagSync then
      DBH.BagSync:Recompute()
    end
    if DBH.BankSync then
      DBH.BankSync:Recompute()
    end
  end)
  btnProfs:SetPoint("RIGHT", 0, 0)
  btnProfs:SetScript("OnEnter", function(selfBtn)
    GameTooltip:SetOwner(selfBtn, "ANCHOR_TOP")
    GameTooltip:SetText("Smart Profession Routing", 0.98, 0.74, 0.34)
    GameTooltip:AddLine("Automatically sends Cloth to Tailor, Ore/Stone to Blacksmith/Engineer/Miner, Leather to Leatherworker, Herbs to Alchemist, and Dusts to Enchanter.", 1, 1, 1, true)
    if DBH.ProfSync then
      local myProfs = DBH.ProfSync:FormatProfList(DBH.state.localProfs and DBH.state.localProfs.profs)
      GameTooltip:AddLine(" ")
      GameTooltip:AddLine("You: " .. myProfs, 0.75, 0.90, 1, true)
      if DBH.state.activePeer then
        local peerProfs = DBH.ProfSync:FormatProfList(DBH.ProfSync:GetProfSetForChar(DBH.state.activePeer))
        GameTooltip:AddLine(DBH:ShortName(DBH.state.activePeer) .. ": " .. peerProfs, 0.75, 0.90, 1, true)
      end
    end
    GameTooltip:Show()
  end)
  btnProfs:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  modeButtons.profs = btnProfs

  f.modeButtons = modeButtons

  -- Quest Controls Row (shown on Quests tab)
  local questRow = CreateFrame("Frame", nil, f)
  questRow:SetPoint("TOPLEFT", 12, -112)
  questRow:SetPoint("TOPRIGHT", -12, -112)
  questRow:SetHeight(26)
  questRow:Hide()
  f.questRow = questRow

  local questHint = questRow:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  questHint:SetPoint("LEFT", 2, 0)
  questHint:SetText("Tracks uncapped combined bag counts for tradeable quest items.")
  questHint:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3])

  local trackerToggleBtn = CreatePillButton(questRow, 114, 22, "Mini-HUD: ON", function()
    DBH.db.showQuestTracker = not DBH.db.showQuestTracker
    UI:RefreshQuestTracker()
    UI:Refresh()
  end)
  trackerToggleBtn:SetPoint("RIGHT", 0, 0)
  f.trackerToggleBtn = trackerToggleBtn

  -- Bank Actions Row (shown on Bank tab)
  local bankRow = CreateFrame("Frame", nil, f)
  bankRow:SetPoint("TOPLEFT", 12, -112)
  bankRow:SetPoint("TOPRIGHT", -12, -112)
  bankRow:SetHeight(26)
  bankRow:Hide()
  f.bankRow = bankRow

  local bankStatusLabel = bankRow:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  bankStatusLabel:SetPoint("LEFT", 2, 0)
  bankStatusLabel:SetPoint("RIGHT", -294, 0)
  bankStatusLabel:SetJustifyH("LEFT")
  bankStatusLabel:SetWordWrap(false)
  bankStatusLabel:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3])
  f.bankStatusLabel = bankStatusLabel

  local depositBtn = CreateFrame("Button", nil, bankRow, "UIPanelButtonTemplate")
  depositBtn:SetSize(138, 22)
  depositBtn:SetPoint("RIGHT", -148, 0)
  depositBtn:SetText("Deposit Matches")
  depositBtn:SetScript("OnClick", function()
    if DBH.BankSync then
      DBH.BankSync:DepositLocalMatches()
    end
  end)
  f.depositBtn = depositBtn

  local withdrawBtn = CreateFrame("Button", nil, bankRow, "UIPanelButtonTemplate")
  withdrawBtn:SetSize(144, 22)
  withdrawBtn:SetPoint("RIGHT", 0, 0)
  withdrawBtn:SetText("Withdraw to Trade")
  withdrawBtn:SetScript("OnClick", function()
    if DBH.BankSync then
      DBH.BankSync:WithdrawOutgoingForTrade()
    end
  end)
  f.withdrawBtn = withdrawBtn

  -- List Container
  local listBox = CreateFrame("Frame", nil, f, BACKDROP_TEMPLATE)
  listBox:SetPoint("TOPLEFT", 12, -144)
  listBox:SetPoint("TOPRIGHT", -12, -144)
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
    if DBH.QuestSync then
      DBH.QuestSync:ScanAndSync(true)
    end
    if DBH.BankSync then
      DBH.BankSync:ScanAndSync(true)
    end
    if DBH.ProfSync then
      DBH.ProfSync:ScanAndSync(true)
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
    if not DBH.TradeHelper then
      return
    end
    if f.activeTab == "quests" then
      DBH.TradeHelper:StageQuestSplits()
    else
      DBH.TradeHelper:StageRecommendedItems()
    end
  end)
  f.stageBtn = stageBtn

  f:Hide()
  self.frame = f
end

function UI:SetActiveTab(tabName)
  if not self.frame then
    return
  end
  if tabName == "quests" or tabName == "bank" then
    self.frame.activeTab = tabName
  else
    self.frame.activeTab = "bags"
  end
  self.frame.scrollOffset = 0
  self:Refresh()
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

      if entry.kind == "QUEST_HDR" then
        row.bg:SetColorTexture(0.18, 0.22, 0.29, 0.85)
        row.icon:SetTexture("Interface\\GossipFrame\\AvailableQuestIcon")
        row.dirTag:SetText("QUEST")
        row.dirTag:SetTextColor(COLORS.gold[1], COLORS.gold[2], COLORS.gold[3])
        row.nameText:SetText("|cffffd166" .. (entry.title or "Quest") .. "|r")
        if entry.sharedStatus == "LOCAL_ONLY" then
          row.mathText:SetText("|cffff9944Alt missing|r")
        elseif entry.sharedStatus == "PEER_ONLY" then
          row.mathText:SetText("|cffff9944You missing|r")
        elseif entry.allReady then
          row.mathText:SetText("|cff4ce080READY!|r")
        else
          row.mathText:SetText(string.format("|cffaab4c4%d/%d done|r", entry.readyCount or 0, entry.totalCount or 0))
        end
      elseif entry.kind == "QUEST_OBJ" then
        row.bg:SetColorTexture(0.14, 0.17, 0.22, (i % 2 == 0) and 0.55 or 0.30)
        local lookup = (entry.itemID and entry.itemID > 0) and entry.itemID or entry.itemName
        local _, link, _, _, _, _, _, _, _, icon = DBH.API.GetItemInfo(lookup)
        row.icon:SetTexture(icon or "Interface\\Icons\\INV_Misc_Bag_08")
        row.nameText:SetText(link or entry.itemName or "Quest Item")

        if (entry.giveQty or 0) > 0 then
          row.dirTag:SetText(string.format("SPLIT %d", entry.giveQty))
          row.dirTag:SetTextColor(COLORS.good[1], COLORS.good[2], COLORS.good[3])
        elseif (entry.receiveQty or 0) > 0 then
          row.dirTag:SetText(string.format("<- %d", entry.receiveQty))
          row.dirTag:SetTextColor(COLORS.gold[1], COLORS.gold[2], COLORS.gold[3])
        elseif entry.isReady then
          row.dirTag:SetText("READY")
          row.dirTag:SetTextColor(COLORS.good[1], COLORS.good[2], COLORS.good[3])
        else
          row.dirTag:SetText("FARM")
          row.dirTag:SetTextColor(COLORS.muted[1], COLORS.muted[2], COLORS.muted[3])
        end

        local colorHex = entry.isReady and "|cff4ce080" or "|cffffffff"
        row.mathText:SetText(string.format("%s%d/%d|r |cff8899aa(%d+%d)|r", colorHex, entry.totalOwned or 0, entry.totalReq or 0, entry.myOwned or 0, entry.peerOwned or 0))
      else
        row.bg:SetColorTexture(0.14, 0.17, 0.22, (i % 2 == 0) and 0.55 or 0.30)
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
        elseif entry.kind == "BANK_DEPOSIT" then
          row.dirTag:SetText("DEPOSIT")
          row.dirTag:SetTextColor(COLORS.gearOut[1], COLORS.gearOut[2], COLORS.gearOut[3])
          row.mathText:SetText(string.format("|cff40ebc7->Bank|r (%d+%d/%d)", entry.qty, entry.bankExisting, entry.maxStack))
        elseif entry.kind == "BANK_WITHDRAW" then
          row.dirTag:SetText("PULL ->")
          row.dirTag:SetTextColor(COLORS.good[1], COLORS.good[2], COLORS.good[3])
          row.mathText:SetText(string.format("|cff4ce080-%d|r  (%d+%d/%d)", entry.qty, entry.qty, entry.receiverExisting, entry.maxStack))
        elseif entry.kind == "BANK_TRADE_OUT" then
          row.dirTag:SetText("TRADE->")
          row.dirTag:SetTextColor(COLORS.good[1], COLORS.good[2], COLORS.good[3])
          row.mathText:SetText(string.format("|cff4ce080-%d bag|r (%d+%d/%d)", entry.qty, entry.qty, entry.receiverExisting, entry.maxStack))
        elseif entry.kind == "BANK_IN" then
          row.dirTag:SetText("<- BANK")
          row.dirTag:SetTextColor(COLORS.gold[1], COLORS.gold[2], COLORS.gold[3])
          row.mathText:SetText(string.format("|cfff5c747+%d|r  (%d+%d/%d)", entry.qty, entry.receiverExisting, entry.qty, entry.maxStack))
        elseif entry.kind == "BANK_LOCAL" then
          row.dirTag:SetText("BANK")
          row.dirTag:SetTextColor(COLORS.purple[1], COLORS.purple[2], COLORS.purple[3])
          row.mathText:SetText(string.format("|cffbd8ff5-%d slot%s|r (%d/%d)", entry.slotsSaved, entry.slotsSaved == 1 and "" or "s", entry.count, entry.maxStack))
        elseif entry.kind == "PROF_OUT" then
          row.dirTag:SetText("MAT ->")
          row.dirTag:SetTextColor(COLORS.profOut[1], COLORS.profOut[2], COLORS.profOut[3])
          row.mathText:SetText(string.format("|cfffab048-%d|r  |cffc0ccd8%s|r", entry.qty, entry.profShort or "Prof"))
        elseif entry.kind == "PROF_IN" then
          row.dirTag:SetText("<- MAT")
          row.dirTag:SetTextColor(COLORS.profIn[1], COLORS.profIn[2], COLORS.profIn[3])
          row.mathText:SetText(string.format("|cff8fe0fa+%d|r  |cffc0ccd8%s|r", entry.qty, entry.profShort or "Prof"))
        elseif entry.kind == "OUT" then
          row.dirTag:SetText("GIVE ->")
          row.dirTag:SetTextColor(COLORS.good[1], COLORS.good[2], COLORS.good[3])
          if entry.profShort then
            row.mathText:SetText(string.format("|cff4ce080-%d|r |cfffab048%s|r (%d/%d)", entry.qty, entry.profShort, entry.qty + entry.receiverExisting, entry.maxStack))
          else
            row.mathText:SetText(string.format("|cff4ce080-%d|r  (%d+%d/%d)", entry.qty, entry.qty, entry.receiverExisting, entry.maxStack))
          end
        elseif entry.kind == "IN" then
          row.dirTag:SetText("<- GET")
          row.dirTag:SetTextColor(COLORS.gold[1], COLORS.gold[2], COLORS.gold[3])
          if entry.profShort then
            row.mathText:SetText(string.format("|cfff5c747+%d|r |cfffab048%s|r (%d/%d)", entry.qty, entry.profShort, entry.qty + entry.receiverExisting, entry.maxStack))
          else
            row.mathText:SetText(string.format("|cfff5c747+%d|r  (%d+%d/%d)", entry.qty, entry.receiverExisting, entry.qty, entry.maxStack))
          end
        else
          row.dirTag:SetText("LOCAL")
          row.dirTag:SetTextColor(COLORS.purple[1], COLORS.purple[2], COLORS.purple[3])
          row.mathText:SetText(string.format("|cffbd8ff5-%d slot%s|r (%d/%d)", entry.slotsSaved, entry.slotsSaved == 1 and "" or "s", entry.count, entry.maxStack))
        end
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
  local qPlan = DBH.state.lastQuestPlan
  local hasPeer = plan and plan.peerName ~= nil and plan.peerName ~= DBH.state.mockPeerName

  if hasPeer then
    f.tradeBtn:Enable()
  else
    f.tradeBtn:Disable()
  end

  if f.activeTab == "quests" then
    local splitOutCount = qPlan and qPlan.outgoingSplits and #qPlan.outgoingSplits or 0
    if DBH.state.tradeOpen and DBH.TradeHelper then
      local unstagedQ, totalQ = DBH.TradeHelper:GetUnstagedQuestSplitCount()
      if totalQ > 0 and unstagedQ == 0 then
        f.stageBtn:SetText("Quest Staged! Click Trade")
        f.stageBtn:Disable()
      elseif unstagedQ > 0 then
        local batch = math.min(6, unstagedQ)
        f.stageBtn:SetText(string.format("Stage Quest Split (%d)", batch))
        f.stageBtn:Enable()
      else
        f.stageBtn:SetText("No Quest Splits Needed")
        f.stageBtn:Disable()
      end
    else
      if splitOutCount > 0 then
        f.stageBtn:SetText(string.format("Open Trade to Split (%d)", math.min(6, splitOutCount)))
      else
        f.stageBtn:SetText("Stage Quest Split")
      end
      f.stageBtn:Disable()
    end
    return
  end

  if f.activeTab == "bank" then
    local withdrawCount, depositCount, readyTradeCount = 0, 0, 0
    if DBH.BankSync then
      withdrawCount, depositCount, readyTradeCount = DBH.BankSync:GetActionableCounts()
    end

    if f.depositBtn then
      f.depositBtn:SetText(depositCount > 0 and string.format("Deposit (%d)", depositCount) or "Deposit Matches")
      if DBH.state.bankOpen and depositCount > 0 then
        f.depositBtn:Enable()
      else
        f.depositBtn:Disable()
      end
    end
    if f.withdrawBtn then
      f.withdrawBtn:SetText(withdrawCount > 0 and string.format("Withdraw (%d)", withdrawCount) or "Withdraw to Trade")
      if DBH.state.bankOpen and withdrawCount > 0 then
        f.withdrawBtn:Enable()
      else
        f.withdrawBtn:Disable()
      end
    end

    if DBH.state.tradeOpen and DBH.TradeHelper then
      local unstagedCount, totalOut = DBH.TradeHelper:GetUnstagedOutgoingCount()
      if totalOut > 0 and unstagedCount == 0 then
        if DBH.TradeHelper:GetFilledTradeSlotCount() > 0 then
          f.stageBtn:SetText("Staged! Click Trade")
        else
          f.stageBtn:SetText("Withdraw Items First")
        end
        f.stageBtn:Disable()
      elseif unstagedCount > 0 then
        local batch = math.min(6, unstagedCount)
        f.stageBtn:SetText(string.format("Stage Trade (%d item%s)", batch, batch == 1 and "" or "s"))
        f.stageBtn:Enable()
      else
        f.stageBtn:SetText("Withdraw Items First")
        f.stageBtn:Disable()
      end
    else
      if readyTradeCount > 0 then
        f.stageBtn:SetText(string.format("Open Trade (%d ready)", math.min(6, readyTradeCount)))
      elseif withdrawCount > 0 then
        f.stageBtn:SetText("Withdraw First, Then Trade")
      else
        f.stageBtn:SetText("Stage Trade")
      end
      f.stageBtn:Disable()
    end
    return
  end

  local outgoingCount = (plan and plan.outgoing and #plan.outgoing or 0)
    + (plan and plan.gearOutgoing and #plan.gearOutgoing or 0)
    + (plan and plan.profOutgoing and #plan.profOutgoing or 0)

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
  local qPlan = DBH.state.lastQuestPlan
  local bPlan = DBH.state.lastBankPlan
  local crossSaved = plan and plan.crossSlotsSaved or 0
  local selfSaved = plan and plan.localSelfSlotsSaved or 0
  local gearCount = plan and plan.gearUpgradeCount or 0
  local profCount = plan and plan.profMatCount or 0
  local readyQuests = qPlan and qPlan.readyQuests or 0
  local totalQuests = qPlan and qPlan.totalQuests or 0
  local bankSaved = bPlan and ((bPlan.crossSlotsSaved or 0) + (bPlan.localDepositCount or 0)) or 0
  local _, _, bankReadyToTrade = 0, 0, 0
  if DBH.BankSync then
    _, _, bankReadyToTrade = DBH.BankSync:GetActionableCounts()
  end
  local hasPeer = plan and plan.peerName ~= nil

  -- Update Floating Pill
  if self.badge then
    if DBH.state.bankOpen and bankSaved > 0 then
      self.badge.dot:SetVertexColor(COLORS.gearOut[1], COLORS.gearOut[2], COLORS.gearOut[3], 1)
      self.badge.text:SetText(string.format("DBH: Save %d bank slot%s!", bankSaved, bankSaved == 1 and "" or "s"))
    elseif bankReadyToTrade > 0 then
      self.badge.dot:SetVertexColor(COLORS.good[1], COLORS.good[2], COLORS.good[3], 1)
      self.badge.text:SetText(string.format("DBH: Trade %d bank item%s!", bankReadyToTrade, bankReadyToTrade == 1 and "" or "s"))
    elseif not hasPeer then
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
    elseif profCount > 0 then
      self.badge.dot:SetVertexColor(COLORS.profOut[1], COLORS.profOut[2], COLORS.profOut[3], 1)
      self.badge.text:SetText(string.format("DBH: %d craft mat%s!", profCount, profCount == 1 and "" or "s"))
    elseif readyQuests > 0 then
      self.badge.dot:SetVertexColor(COLORS.gold[1], COLORS.gold[2], COLORS.gold[3], 1)
      self.badge.text:SetText(string.format("DBH: %d quest%s ready!", readyQuests, readyQuests == 1 and "" or "s"))
    elseif selfSaved > 0 then
      self.badge.dot:SetVertexColor(COLORS.purple[1], COLORS.purple[2], COLORS.purple[3], 1)
      self.badge.text:SetText(string.format("DBH: Stack %d local", selfSaved))
    else
      self.badge.dot:SetVertexColor(COLORS.accent[1], COLORS.accent[2], COLORS.accent[3], 1)
      self.badge.text:SetText("DBH: Bags optimal")
    end
    self:UpdateBadgeVisibility()
  end

  -- Refresh compact quest supply mini-tracker HUD
  self:RefreshQuestTracker()

  if not self.frame then
    return
  end

  local f = self.frame
  local meShort = DBH:ShortName(DBH:GetPlayerFullName())
  local peerShort = hasPeer and DBH:ShortName(plan.peerName) or nil
  local isQuestsTab = (f.activeTab == "quests")
  local isBankTab = (f.activeTab == "bank")
  local isBagsTab = (not isQuestsTab and not isBankTab)

  -- Tabs highlight & label
  f.tabButtons.bags:SetActive(isBagsTab)
  f.tabButtons.bank:SetActive(isBankTab)
  f.tabButtons.quests:SetActive(isQuestsTab)
  if bankSaved > 0 then
    f.tabButtons.bank.label:SetText(string.format("Bank (%d)", bankSaved))
  else
    f.tabButtons.bank.label:SetText("Bank")
  end
  if readyQuests > 0 then
    f.tabButtons.quests.label:SetText(string.format("Quests (%d!)", readyQuests))
  elseif totalQuests > 0 then
    f.tabButtons.quests.label:SetText(string.format("Quests (%d)", totalQuests))
  else
    f.tabButtons.quests.label:SetText("Quests")
  end

  f.modeRow:SetShown(isBagsTab)
  f.bankRow:SetShown(isBankTab)
  f.questRow:SetShown(isQuestsTab)
  f.trackerToggleBtn.label:SetText(DBH.db.showQuestTracker and "Mini-HUD: ON" or "Mini-HUD: OFF")
  f.trackerToggleBtn:SetActive(DBH.db.showQuestTracker)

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
  if f.modeButtons.profs then
    f.modeButtons.profs:SetActive(DBH.db and DBH.db.profRoutingEnabled)
  end

  -- Summary text
  if isBankTab then
    local localScanned = bPlan and bPlan.localScanned
    local peerScanned = bPlan and bPlan.peerScanned
    local localTag = (bPlan and bPlan.localLive) and "|cff4ce080Live|r" or (localScanned and "|cffaab4c4Cached|r" or "|cffff9944Unscanned|r")
    local peerTag = (bPlan and bPlan.peerLive) and "|cff4ce080Live|r" or (peerScanned and "|cffaab4c4Cached|r" or "|cffff9944Unscanned|r")
    f.bankStatusLabel:SetText(DBH.state.bankOpen and "|cff4ce080Bank Open|r" or "|cff8899aaOpen Bank to act|r")

    if not localScanned and not peerScanned then
      f.savingsText:SetText("|cffaab4c4Open your Bank on both characters to scan & sync|r")
      f.bagsText:SetText("DualBoxHelper remembers your Bank even after you walk away.")
      f.projectedText:SetText("|cff8899aaVisit any Bank NPC on each toon to populate Bank Sync.|r")
    elseif bankSaved > 0 then
      f.savingsText:SetText(string.format(
        "|cff4ce080Can free %d bank/bag slot%s%s!|r",
        bankSaved,
        bankSaved == 1 and "" or "s",
        peerShort and (" with " .. peerShort) or ""
      ))
      f.bagsText:SetText(string.format(
        "You (%s): %d/%d free   |   %s (%s): %d/%d free",
        localTag, bPlan.localBankFree or 0, bPlan.localBankTotal or 0,
        peerShort or "Partner", peerTag, bPlan.peerBankFree or 0, bPlan.peerBankTotal or 0
      ))
      f.projectedText:SetText("|cff88d4ff1)|r Withdraw  |cff88d4ff2)|r Close both Banks & Trade  |cff88d4ff3)|r Partner Deposits")
    else
      f.savingsText:SetText(string.format("|cff4cc9f0Banks optimal%s (0 bank slots to free)|r", peerShort and (" with " .. peerShort) or ""))
      f.bagsText:SetText(string.format(
        "You (%s): %d/%d free   |   %s (%s): %d/%d free",
        localTag, bPlan.localBankFree or 0, bPlan.localBankTotal or 0,
        peerShort or "Partner", peerTag, bPlan.peerBankFree or 0, bPlan.peerBankTotal or 0
      ))
      if not localScanned or (peerShort and not peerScanned) then
        f.projectedText:SetText("|cffff9944Open Bank on any 'Unscanned' character to compare both banks.|r")
      else
        f.projectedText:SetText("|cff8899aaAll shared bank & bag-to-bank partial stacks are consolidated.|r")
      end
    end
  elseif isQuestsTab then
    local splitOut = qPlan and qPlan.outgoingSplits and #qPlan.outgoingSplits or 0
    local splitIn = qPlan and qPlan.incomingSplits and #qPlan.incomingSplits or 0
    if totalQuests == 0 then
      f.savingsText:SetText("|cffaab4c4No active tradeable collect quests|r")
      f.bagsText:SetText("Accept a tradeable collect quest (e.g. Westfall Stew) to track combined totals.")
      f.projectedText:SetText("|cff8899aaSoulbound quest drops are excluded automatically.|r")
    elseif readyQuests > 0 then
      f.savingsText:SetText(string.format("|cff4ce080%d of %d quest%s ready for BOTH characters!|r", readyQuests, totalQuests, totalQuests == 1 and "" or "s"))
      f.bagsText:SetText(string.format("Synced with %s   |   Turn-in splits: %d out, %d in", peerShort or "solo", splitOut, splitIn))
      f.projectedText:SetText("|cff88d4ffAt quest giver:|r Open trade and click |cff4ce080Stage Quest Split|r to divide exact stacks.")
    else
      f.savingsText:SetText(string.format("|cffffd166Tracking %d tradeable collect quest%s|r", totalQuests, totalQuests == 1 and "" or "s"))
      f.bagsText:SetText(string.format("Combined uncapped bag counts across %s & %s", meShort, peerShort or "(waiting for partner)"))
      f.projectedText:SetText("|cff8899aaYou'll get a Ready alert the moment combined bags hit 100% for both.|r")
    end
  elseif not hasPeer then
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
    elseif profCount > 0 then
      f.savingsText:SetText(string.format("|cfffab048%d craft mat%s to route by profession with %s!|r", profCount, profCount == 1 and "" or "s", peerShort))
    else
      f.savingsText:SetText(string.format("|cff4cc9f0Optimal with %s (0 slots, gear, or mats to trade)|r", peerShort))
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

  -- Build display rows for active tab
  local display = {}
  if isBankTab then
    if bPlan then
      for _, dep in ipairs(bPlan.localDeposits or {}) do
        table.insert(display, dep)
      end
      for _, rec in ipairs(bPlan.allTransfers or {}) do
        table.insert(display, rec)
      end
      for _, loc in ipairs(bPlan.localBankSelfItems or {}) do
        table.insert(display, {
          kind = "BANK_LOCAL",
          itemID = loc.itemID,
          count = loc.count,
          maxStack = loc.maxStack,
          slotsSaved = loc.slotsSaved,
        })
      end
    end
  elseif isQuestsTab then
    if qPlan and qPlan.quests then
      for _, q in ipairs(qPlan.quests) do
        table.insert(display, {
          kind = "QUEST_HDR",
          questID = q.questID,
          title = q.title,
          sharedStatus = q.sharedStatus,
          readyCount = q.readyCount,
          totalCount = q.totalCount,
          allReady = q.allReady,
        })
        for _, obj in ipairs(q.objectives or {}) do
          table.insert(display, {
            kind = "QUEST_OBJ",
            questID = q.questID,
            title = q.title,
            itemName = obj.itemName,
            itemID = obj.itemID,
            myReq = obj.myReq,
            peerReq = obj.peerReq,
            totalReq = obj.totalReq,
            myOwned = obj.myOwned,
            peerOwned = obj.peerOwned,
            totalOwned = obj.totalOwned,
            remaining = obj.remaining,
            isReady = obj.isReady,
            giveQty = obj.giveQty,
            receiveQty = obj.receiveQty,
          })
        end
      end
    end
  elseif plan then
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
        profID = rec.profID,
        profShort = rec.profShort,
        profFull = rec.profFull,
      })
    end
    for _, pm in ipairs(plan.profOutgoing or {}) do
      table.insert(display, pm)
    end
    for _, pm in ipairs(plan.profIncoming or {}) do
      table.insert(display, pm)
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
    if isBankTab then
      if bPlan and (bPlan.localScanned or bPlan.peerScanned) then
        f.emptyText:SetText("No overlapping partial stacks between your Banks & Bags right now.")
      else
        f.emptyText:SetText("Open your Bank on both characters to scan and compare bank stacks.\n\nBank contents stay cached automatically between visits.")
      end
    elseif isQuestsTab then
      f.emptyText:SetText("No active tradeable item-collection quests found.\n\nQuests like Westfall Stew will appear here automatically with combined dualbox totals.")
    elseif hasPeer then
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

-- =========================================================================
-- Auto-Hiding Quest Supply Mini-Tracker HUD
-- =========================================================================

function UI:CreateQuestTracker()
  if self.questTracker then
    return
  end

  local t = CreateFrame("Frame", "DualBoxHelperQuestTracker", UIParent, BACKDROP_TEMPLATE)
  t:SetWidth(TRACKER_WIDTH)
  t:SetHeight(60)
  t:SetFrameStrata("MEDIUM")
  t:SetClampedToScreen(true)
  t:SetMovable(true)
  t:EnableMouse(true)
  t:RegisterForDrag("LeftButton")
  ApplyBackdrop(t, { 0.07, 0.08, 0.11, 0.86 }, COLORS.border)
  RestoreFramePosition(t, "trackerPos", "RIGHT", -40, 80)

  local function StartTrackerDrag()
    t:StartMoving()
  end
  local function StopTrackerDrag()
    t:StopMovingOrSizing()
    SaveFramePosition(t, "trackerPos")
  end

  t:SetScript("OnDragStart", StartTrackerDrag)
  t:SetScript("OnDragStop", StopTrackerDrag)

  local headerBtn = CreateFrame("Button", nil, t)
  headerBtn:SetPoint("TOPLEFT", 6, -4)
  headerBtn:SetPoint("TOPRIGHT", -26, -4)
  headerBtn:SetHeight(18)
  headerBtn:RegisterForDrag("LeftButton")
  headerBtn:SetScript("OnDragStart", StartTrackerDrag)
  headerBtn:SetScript("OnDragStop", StopTrackerDrag)
  headerBtn:SetScript("OnClick", function()
    UI:ShowMainFrame("quests")
  end)
  headerBtn:SetScript("OnEnter", function(selfBtn)
    GameTooltip:SetOwner(selfBtn, "ANCHOR_LEFT")
    GameTooltip:SetText("DualBoxHelper Quest Supply", COLORS.accent[1], COLORS.accent[2], COLORS.accent[3])
    GameTooltip:AddLine("Click: Open Quests tab", 1, 1, 1)
    GameTooltip:AddLine("Drag panel: Move tracker", 0.75, 0.75, 0.75)
    GameTooltip:AddLine("Use /dbh tracker to disable", 0.65, 0.65, 0.65)
    GameTooltip:Show()
  end)
  headerBtn:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)

  local title = headerBtn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  title:SetPoint("LEFT", 2, 0)
  title:SetText("|cff4cc9f0DBH Quest Supply|r")
  t.title = title

  local collapseBtn = CreatePillButton(t, 18, 16, "-", function()
    DBH.db.trackerCollapsed = not DBH.db.trackerCollapsed
    UI:RefreshQuestTracker()
  end)
  collapseBtn:SetPoint("TOPRIGHT", -5, -5)
  t.collapseBtn = collapseBtn

  t.lines = {}
  for i = 1, TRACKER_MAX_LINES do
    local line = CreateFrame("Button", nil, t)
    line:SetHeight(TRACKER_LINE_HEIGHT)
    line:SetPoint("TOPLEFT", 8, -(24 + (i - 1) * TRACKER_LINE_HEIGHT))
    line:SetPoint("TOPRIGHT", -8, -(24 + (i - 1) * TRACKER_LINE_HEIGHT))

    local left = line:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    left:SetPoint("LEFT", 0, 0)
    left:SetPoint("RIGHT", -68, 0)
    left:SetJustifyH("LEFT")
    left:SetWordWrap(false)
    line.left = left

    local right = line:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    right:SetPoint("RIGHT", 0, 0)
    right:SetWidth(66)
    right:SetJustifyH("RIGHT")
    line.right = right

    line:RegisterForDrag("LeftButton")
    line:SetScript("OnDragStart", StartTrackerDrag)
    line:SetScript("OnDragStop", StopTrackerDrag)
    line:SetScript("OnClick", function()
      UI:ShowMainFrame("quests")
    end)
    line:SetScript("OnEnter", function(selfLine)
      local d = selfLine.data
      if not d then
        return
      end
      GameTooltip:SetOwner(selfLine, "ANCHOR_LEFT")
      if d.isHeader then
        GameTooltip:SetText(d.title or "Quest", COLORS.gold[1], COLORS.gold[2], COLORS.gold[3])
        GameTooltip:AddLine("Click to open DualBoxHelper Quests tab", 0.85, 0.85, 0.85)
      else
        local peerShort = DBH.state.activePeer and DBH:ShortName(DBH.state.activePeer) or "Partner"
        GameTooltip:SetText(d.itemName or "Quest Item", 1, 1, 1)
        GameTooltip:AddLine(string.format("Combined: %d / %d", d.totalOwned or 0, d.totalReq or 0), 0.30, 0.88, 0.48)
        GameTooltip:AddLine(string.format("You: %d (need %d)", d.myOwned or 0, d.myReq or 0), 0.85, 0.92, 1)
        if DBH.state.activePeer then
          GameTooltip:AddLine(string.format("%s: %d (need %d)", peerShort, d.peerOwned or 0, d.peerReq or 0), 0.85, 0.92, 1)
        end
        if (d.giveQty or 0) > 0 then
          GameTooltip:AddLine(string.format("At turn-in: Split %d -> %s", d.giveQty, peerShort), 0.30, 0.88, 0.48)
        elseif (d.receiveQty or 0) > 0 then
          GameTooltip:AddLine(string.format("At turn-in: Receive %d <- %s", d.receiveQty, peerShort), 0.96, 0.78, 0.28)
        end
      end
      GameTooltip:Show()
    end)
    line:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)

    line:Hide()
    t.lines[i] = line
  end

  t:Hide()
  self.questTracker = t
end

function UI:RefreshQuestTracker()
  if not self.questTracker then
    return
  end
  local t = self.questTracker
  local qPlan = DBH.state.lastQuestPlan

  if not DBH.db or not DBH.db.showQuestTracker or not qPlan or (qPlan.totalQuests or 0) == 0 then
    t:Hide()
    return
  end

  local collapsed = DBH.db.trackerCollapsed and true or false
  t.collapseBtn.label:SetText(collapsed and "+" or "-")

  if qPlan.readyQuests > 0 then
    t.title:SetText(string.format("|cff4ce080DBH Quests (%d Ready!)|r", qPlan.readyQuests))
  else
    t.title:SetText(string.format("|cff4cc9f0DBH Quest Supply (%d)|r", qPlan.totalQuests))
  end

  if collapsed then
    for i = 1, TRACKER_MAX_LINES do
      t.lines[i]:Hide()
    end
    t:SetHeight(26)
    t:Show()
    return
  end

  local rendered = 0
  for _, q in ipairs(qPlan.quests or {}) do
    if rendered >= TRACKER_MAX_LINES then
      break
    end
    rendered = rendered + 1
    local hdrLine = t.lines[rendered]
    hdrLine.data = { isHeader = true, title = q.title }
    hdrLine.left:SetText("|cffffd166" .. q.title .. "|r")
    if q.sharedStatus == "LOCAL_ONLY" then
      hdrLine.right:SetText("|cffff9944Alt miss|r")
    elseif q.sharedStatus == "PEER_ONLY" then
      hdrLine.right:SetText("|cffff9944You miss|r")
    elseif q.allReady then
      hdrLine.right:SetText("|cff4ce080READY!|r")
    else
      hdrLine.right:SetText(string.format("|cffaab4c4%d/%d|r", q.readyCount or 0, q.totalCount or 0))
    end
    hdrLine:Show()

    for _, obj in ipairs(q.objectives or {}) do
      if rendered >= TRACKER_MAX_LINES then
        break
      end
      rendered = rendered + 1
      local objLine = t.lines[rendered]
      objLine.data = obj
      local nameColor = obj.isReady and "|cff8cf0a8" or "|cffe2e8f0"
      objLine.left:SetText("  " .. nameColor .. obj.itemName .. "|r")
      local suffix = ""
      if (obj.giveQty or 0) > 0 then
        suffix = string.format(" |cff4ce080->%d|r", obj.giveQty)
      elseif (obj.receiveQty or 0) > 0 then
        suffix = string.format(" |cfff5c747<-%d|r", obj.receiveQty)
      end
      local countColor = obj.isReady and "|cff4ce080" or "|cffffffff"
      objLine.right:SetText(string.format("%s%d/%d|r%s", countColor, obj.totalOwned or 0, obj.totalReq or 0, suffix))
      objLine:Show()
    end
  end

  for i = rendered + 1, TRACKER_MAX_LINES do
    t.lines[i].data = nil
    t.lines[i]:Hide()
  end

  t:SetHeight(30 + rendered * TRACKER_LINE_HEIGHT)
  t:Show()
end

function UI:ShowMainFrame(tabName)
  if not self.frame then
    self:CreateMainFrame()
  end
  if tabName then
    if tabName == "quests" or tabName == "bank" then
      self.frame.activeTab = tabName
    else
      self.frame.activeTab = "bags"
    end
    self.frame.scrollOffset = 0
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
  self:CreateQuestTracker()
  self:CreateMainFrame()
  self:Refresh()
end
