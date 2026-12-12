local ADDON_NAME, DBH = ...

DBH.name = ADDON_NAME
DBH.version = "0.5.2"
DBH.prefix = "DBH1"

DBH.defaults = {
  directionMode = "balance", -- "balance", "oneway", "keeper"
  keeperName = nil,          -- normalized "Name-Realm" when directionMode == "keeper"
  manualPartner = nil,       -- optional whisper partner when not grouped
  pawnEnabled = true,        -- auto-suggest tradeable Pawn gear upgrades when Pawn is active
  pawnIncludeHigherLevel = false,
  profRoutingEnabled = true, -- route cloth->Tailor, ore->BS/Eng/Miner, leather->LW, herbs->Alch, etc.
  proactiveProfMats = true,  -- also suggest sending craft mats even when the crafter holds 0
  showBadge = true,
  showBadgeOnlyWithSavings = false,
  autoShowOnSavings = false,
  showQuestTracker = true,   -- auto-hiding mini-tracker for tradeable collect quests
  trackerCollapsed = false,
  bankCache = {},            -- [charName] = cached bank snapshot
  badgePos = { point = "TOP", relativePoint = "TOP", x = 0, y = -90 },
  windowPos = { point = "CENTER", relativePoint = "CENTER", x = 0, y = 40 },
  trackerPos = { point = "RIGHT", relativePoint = "RIGHT", x = -40, y = 80 },
}

DBH.state = {
  localSnapshot = nil,
  peers = {},                 -- [normalizedName] = snapshot
  activePeer = nil,           -- normalizedName currently selected
  lastPlan = nil,
  localProfs = nil,           -- local learned professions snapshot
  peerProfs = {},             -- [peerKey] = peer professions snapshot
  bankOpen = false,
  localBank = nil,            -- local bank snapshot (live or cached)
  peerBanks = {},             -- [peerKey] = peer bank snapshot
  lastBankPlan = nil,         -- unified bank consolidation plan
  localGear = {},             -- array of local tradeable BoE gear
  peerGear = {},              -- [peerKey] = { name, guid, gear = {...}, updatedAt }
  outgoingGearUpgrades = {},  -- [peerKey] = array of items in OUR bags that upgrade peer
  incomingGearUpgrades = {},  -- [peerKey] = array of items in PEER bags that upgrade us
  localQuests = nil,          -- local quest collect snapshot
  peerQuests = {},            -- [peerKey] = peer quest collect snapshot
  lastQuestPlan = nil,        -- combined dualbox quest plan
  mockEnabled = false,
  mockPeerName = "TwinBox-Demo",
  tradePartner = nil,         -- normalizedName of current trade target
  tradePartnerGUID = nil,
  tradeOpen = false,
}

-- =========================================================================
-- API Compatibility Wrappers (Forever 16001 + Classic fallbacks)
-- =========================================================================

DBH.API = {}

function DBH.API.GetContainerNumSlots(bag)
  if C_Container and C_Container.GetContainerNumSlots then
    return C_Container.GetContainerNumSlots(bag) or 0
  end
  if GetContainerNumSlots then
    return GetContainerNumSlots(bag) or 0
  end
  return 0
end

function DBH.API.GetContainerNumFreeSlots(bag)
  if C_Container and C_Container.GetContainerNumFreeSlots then
    return C_Container.GetContainerNumFreeSlots(bag)
  end
  if GetContainerNumFreeSlots then
    return GetContainerNumFreeSlots(bag)
  end
  return 0, 0
end

function DBH.API.GetContainerItemInfo(bag, slot)
  if C_Container and C_Container.GetContainerItemInfo then
    return C_Container.GetContainerItemInfo(bag, slot)
  end
  if GetContainerItemInfo then
    local texture, itemCount, locked, quality, readable, lootable, itemLink, isFiltered, noValue, itemID, isBound =
      GetContainerItemInfo(bag, slot)
    if not itemID then
      return nil
    end
    return {
      iconFileID = texture,
      stackCount = itemCount,
      isLocked = locked,
      quality = quality,
      isReadable = readable,
      hasLoot = lootable,
      hyperlink = itemLink,
      isFiltered = isFiltered,
      hasNoValue = noValue,
      itemID = itemID,
      isBound = isBound,
    }
  end
  return nil
end

function DBH.API.PickupContainerItem(bag, slot)
  if C_Container and C_Container.PickupContainerItem then
    return C_Container.PickupContainerItem(bag, slot)
  end
  if PickupContainerItem then
    return PickupContainerItem(bag, slot)
  end
end

function DBH.API.SplitContainerItem(bag, slot, amount)
  if C_Container and C_Container.SplitContainerItem then
    return C_Container.SplitContainerItem(bag, slot, amount)
  end
  if SplitContainerItem then
    return SplitContainerItem(bag, slot, amount)
  end
end

function DBH.API.UseContainerItem(bag, slot)
  if C_Container and C_Container.UseContainerItem then
    return C_Container.UseContainerItem(bag, slot)
  end
  if UseContainerItem then
    return UseContainerItem(bag, slot)
  end
end

function DBH.API.GetItemInfo(itemID)
  if C_Item and C_Item.GetItemInfo then
    return C_Item.GetItemInfo(itemID)
  end
  if GetItemInfo then
    return GetItemInfo(itemID)
  end
  return nil
end

function DBH.API.RequestLoadItemDataByID(itemID)
  if C_Item and C_Item.RequestLoadItemDataByID then
    C_Item.RequestLoadItemDataByID(itemID)
  end
end

function DBH.API.IsBagSlotBound(bag, slot, itemInfo)
  if itemInfo and itemInfo.isBound then
    return true
  end
  if C_Item and C_Item.IsBound and ItemLocation and ItemLocation.CreateFromBagAndSlot then
    local loc = ItemLocation:CreateFromBagAndSlot(bag, slot)
    if loc and loc:IsValid() then
      local ok, bound = pcall(C_Item.IsBound, loc)
      if ok and bound then
        return true
      end
    end
  end
  return false
end

function DBH.API.RegisterAddonMessagePrefix(prefix)
  if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
    return C_ChatInfo.RegisterAddonMessagePrefix(prefix)
  end
  if RegisterAddonMessagePrefix then
    return RegisterAddonMessagePrefix(prefix)
  end
  return false
end

function DBH.API.SendAddonMessage(prefix, msg, chatType, target)
  if C_ChatInfo and C_ChatInfo.SendAddonMessage then
    return C_ChatInfo.SendAddonMessage(prefix, msg, chatType, target)
  end
  if SendAddonMessage then
    return SendAddonMessage(prefix, msg, chatType, target)
  end
  return false
end

-- =========================================================================
-- Utilities
-- =========================================================================

local function CopyDefaults(target, defaults)
  for k, v in pairs(defaults) do
    if type(v) == "table" then
      if type(target[k]) ~= "table" then
        target[k] = {}
      end
      CopyDefaults(target[k], v)
    elseif target[k] == nil then
      target[k] = v
    end
  end
end

function DBH:Print(msg)
  DEFAULT_CHAT_FRAME:AddMessage("|cff4cc9f0DualBoxHelper:|r " .. tostring(msg))
end

function DBH:GetRealmNormalized()
  local realm
  if type(GetNormalizedRealmName) == "function" then
    realm = GetNormalizedRealmName()
  end
  if not realm or realm == "" then
    realm = GetRealmName()
  end
  if not realm or realm == "" then
    return ""
  end
  return realm:gsub("%s+", "")
end

function DBH:NormalizeName(name)
  if not name or name == "" then
    return nil
  end
  name = name:gsub("^%s+", ""):gsub("%s+$", "")
  -- Strip any trailing hyphen(s) (Forever can send "First Last-" when realm is empty)
  name = name:gsub("%-+$", "")
  name = name:gsub("^%s+", ""):gsub("%s+$", "")
  if name == "" then
    return nil
  end
  local base, realm = name:match("^([^%-]+)%-(.+)$")
  if base and realm then
    realm = realm:gsub("%s+", "")
    local myRealm = self:GetRealmNormalized()
    if realm == "" or (myRealm ~= "" and realm:lower() == myRealm:lower()) then
      return base
    end
    return base .. "-" .. realm
  end
  return name
end

function DBH:ShortName(fullName)
  if not fullName or fullName == "" then
    return "?"
  end
  local clean = self:NormalizeName(fullName) or fullName
  local base = clean:match("^([^%-]+)%-.+$")
  return base or clean
end

-- Forever-aware unit name: combines first name + surname when returned separately
function DBH:GetUnitFullName(unit)
  if not unit or not UnitExists(unit) then
    return nil
  end
  local name, surname = UnitName(unit)
  if not name or name == "" or name == UNKNOWNOBJECT then
    return nil
  end
  if surname and surname ~= "" then
    local myRealm = self:GetRealmNormalized()
    local surnameClean = surname:gsub("%s+", "")
    if myRealm == "" or surnameClean:lower() ~= myRealm:lower() then
      local suffix = " " .. surname
      if name:sub(-#suffix):lower() ~= suffix:lower() then
        name = name .. suffix
      end
    end
  end
  return self:NormalizeName(name)
end

function DBH:GetPlayerFullName()
  local full = self:GetUnitFullName("player")
  if full then
    return full
  end
  local name = UnitName("player") or "Player"
  return self:NormalizeName(name) or name
end

function DBH:GetPlayerGUID()
  return UnitGUID and UnitGUID("player") or nil
end

function DBH:IsSelf(name, guid)
  local myGUID = self:GetPlayerGUID()
  if guid and guid ~= "" and myGUID and guid == myGUID then
    return true
  end
  if name then
    local norm = self:NormalizeName(name)
    local me = self:GetPlayerFullName()
    if norm and me and norm:lower() == me:lower() then
      return true
    end
  end
  return false
end

function DBH:FindPartyUnitForPeer(targetName, targetGUID)
  local targetNorm = targetName and self:NormalizeName(targetName) or nil
  local targetLower = targetNorm and targetNorm:lower() or nil

  local function MatchesUnit(unit)
    if not UnitExists(unit) or UnitIsUnit(unit, "player") then
      return false
    end
    if targetGUID and targetGUID ~= "" then
      local uGUID = UnitGUID(unit)
      if uGUID and uGUID == targetGUID then
        return true
      end
    end
    if targetLower then
      local uName = self:GetUnitFullName(unit)
      if uName and uName:lower() == targetLower then
        return true
      end
    end
    return false
  end

  if IsInRaid() then
    for i = 1, GetNumGroupMembers() do
      local unit = "raid" .. i
      if MatchesUnit(unit) then
        return unit
      end
    end
  elseif IsInGroup() then
    for i = 1, 4 do
      local unit = "party" .. i
      if MatchesUnit(unit) then
        return unit
      end
    end
  end
  return nil
end

function DBH:FindPartyUnitForName(targetFullName)
  local peerSnap = targetFullName and self.state.peers[targetFullName] or nil
  return self:FindPartyUnitForPeer(targetFullName, peerSnap and peerSnap.guid or nil)
end

function DBH:InitDB()
  if type(DualBoxHelperDB) ~= "table" then
    DualBoxHelperDB = {}
  end
  CopyDefaults(DualBoxHelperDB, self.defaults)
  self.db = DualBoxHelperDB
end

function DBH:SetDirectionPolicy(mode, keeperName, broadcast)
  if mode ~= "balance" and mode ~= "oneway" and mode ~= "keeper" then
    return
  end
  self.db.directionMode = mode
  if mode == "keeper" then
    self.db.keeperName = self:NormalizeName(keeperName) or self:GetPlayerFullName()
  else
    self.db.keeperName = nil
  end

  if broadcast and self.Comm and self.Comm.BroadcastPolicy then
    self.Comm:BroadcastPolicy(self.db.directionMode, self.db.keeperName)
  end

  if self.BagSync and self.BagSync.Recompute then
    self.BagSync:Recompute()
  end
  if self.BankSync and self.BankSync.Recompute then
    self.BankSync:Recompute()
  end
end

-- =========================================================================
-- Slash Commands
-- =========================================================================

local function PrintHelp()
  DBH:Print("Commands:")
  DBH:Print("  /dbh - Toggle the DualBoxHelper window")
  DBH:Print("  /dbh sync - Force bag, bank, prof, gear & quest sync with partner")
  DBH:Print("  /dbh bank - Open the Bank Sync tab")
  DBH:Print("  /dbh quests - Open the combined Quests tab")
  DBH:Print("  /dbh tracker - Toggle the floating quest supply mini-tracker")
  DBH:Print("  /dbh profs [on|off|mats] - Show/toggle smart profession mat routing")
  DBH:Print("  /dbh mode balance | oneway | me | partner - Set stack direction rule")
  DBH:Print("  /dbh pawn - Toggle Pawn gear upgrade recommendations (requires Pawn)")
  DBH:Print("  /dbh partner <Name> - Set optional whisper partner when ungrouped (/dbh partner clear)")
  DBH:Print("  /dbh badge - Toggle floating status pill")
  DBH:Print("  /dbh test - Toggle solo mock partner demo")
end

SLASH_DUALBOXHELPER1 = "/dbh"
SLASH_DUALBOXHELPER2 = "/dualboxhelper"
SlashCmdList["DUALBOXHELPER"] = function(msg)
  msg = (msg or ""):gsub("^%s+", ""):gsub("%s+$", "")
  local cmd, rest = msg:match("^(%S+)%s*(.*)$")
  cmd = cmd and cmd:lower() or ""

  if cmd == "" then
    if DBH.UI then
      DBH.UI:ToggleMainFrame()
    end
  elseif cmd == "bank" then
    if DBH.UI then
      DBH.UI:ShowMainFrame("bank")
    end
  elseif cmd == "quests" or cmd == "quest" then
    if DBH.UI then
      DBH.UI:ShowMainFrame("quests")
    end
  elseif cmd == "tracker" then
    DBH.db.showQuestTracker = not DBH.db.showQuestTracker
    if DBH.UI then
      DBH.UI:RefreshQuestTracker()
    end
    DBH:Print("Quest supply mini-tracker " .. (DBH.db.showQuestTracker and "enabled (auto-shows when on collect quests)." or "hidden."))
  elseif cmd == "profs" or cmd == "prof" then
    local sub = (rest or ""):lower()
    if sub == "on" then
      DBH.db.profRoutingEnabled = true
    elseif sub == "off" then
      DBH.db.profRoutingEnabled = false
    elseif sub == "mats" then
      DBH.db.proactiveProfMats = not DBH.db.proactiveProfMats
    elseif sub == "" then
      if DBH.ProfSync then
        DBH.ProfSync:PrintStatus()
      end
      return
    else
      DBH.db.profRoutingEnabled = not DBH.db.profRoutingEnabled
    end
    if DBH.ProfSync then
      DBH.ProfSync:PrintStatus()
    end
    if DBH.BagSync then
      DBH.BagSync:Recompute()
    end
    if DBH.BankSync then
      DBH.BankSync:Recompute()
    end
  elseif cmd == "sync" then
    if DBH.ProfSync then
      DBH.ProfSync:ScanAndSync(true)
    end
    if DBH.BagSync then
      DBH.BagSync:ScanAndSync(true)
    end
    if DBH.BankSync then
      DBH.BankSync:ScanAndSync(true)
    end
    if DBH.GearSync then
      DBH.GearSync:ScanAndSync(true)
    end
    if DBH.QuestSync then
      DBH.QuestSync:ScanAndSync(true)
    end
    DBH:Print("Requested full bag, bank, prof, gear & quest sync with partner.")
  elseif cmd == "pawn" then
    DBH.db.pawnEnabled = not DBH.db.pawnEnabled
    local pawnLoaded = DBH.GearSync and DBH.GearSync:IsPawnActive()
    if DBH.db.pawnEnabled then
      DBH:Print("Pawn gear upgrade sharing enabled" .. (pawnLoaded and " (Pawn active)." or " (Pawn not detected on this character)."))
      if DBH.GearSync then
        DBH.GearSync:ScanAndSync(true)
      end
    else
      DBH:Print("Pawn gear upgrade sharing disabled.")
      if DBH.BagSync then
        DBH.BagSync:Recompute()
      end
    end
  elseif cmd == "badge" then
    DBH.db.showBadge = not DBH.db.showBadge
    if DBH.UI then
      DBH.UI:UpdateBadgeVisibility()
    end
    DBH:Print("Floating pill " .. (DBH.db.showBadge and "shown." or "hidden."))
  elseif cmd == "partner" then
    rest = (rest or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if rest == "" then
      DBH:Print("Current whisper partner: " .. (DBH.db.manualPartner or "none (auto party)"))
    elseif rest:lower() == "clear" or rest:lower() == "none" then
      DBH.db.manualPartner = nil
      DBH:Print("Cleared manual whisper partner.")
    else
      DBH.db.manualPartner = DBH:NormalizeName(rest)
      DBH:Print("Whisper partner set to " .. DBH.db.manualPartner .. ". Sending sync...")
      if DBH.BagSync then
        DBH.BagSync:ScanAndSync(true)
      end
    end
  elseif cmd == "mode" then
    local mode = (rest or ""):lower()
    if mode == "balance" then
      DBH:SetDirectionPolicy("balance", nil, true)
      DBH:Print("Mode set to Balance Free Space.")
    elseif mode == "oneway" then
      DBH:SetDirectionPolicy("oneway", nil, true)
      DBH:Print("Mode set to One-Way (fewer clicks).")
    elseif mode == "me" then
      DBH:SetDirectionPolicy("keeper", DBH:GetPlayerFullName(), true)
      DBH:Print("Mode set to Keep on " .. DBH:ShortName(DBH:GetPlayerFullName()) .. ".")
    elseif mode == "partner" then
      local peer = DBH.state.activePeer
      if peer then
        DBH:SetDirectionPolicy("keeper", peer, true)
        DBH:Print("Mode set to Keep on " .. DBH:ShortName(peer) .. ".")
      else
        DBH:Print("No partner synced yet.")
      end
    else
      DBH:Print("Usage: /dbh mode balance | oneway | me | partner")
    end
  elseif cmd == "test" then
    if DBH.BagSync then
      DBH.BagSync:ToggleMockPartner()
    end
  elseif cmd == "debug" then
    if DBH.GearSync then
      DBH.GearSync:PrintDebug()
    end
  else
    PrintHelp()
  end
end

-- =========================================================================
-- Bootstrap Event Frame
-- =========================================================================

local bootFrame = CreateFrame("Frame")
bootFrame:RegisterEvent("ADDON_LOADED")
bootFrame:RegisterEvent("PLAYER_LOGIN")
bootFrame:SetScript("OnEvent", function(_, event, arg1)
  if event == "ADDON_LOADED" and arg1 == ADDON_NAME then
    DBH:InitDB()
  elseif event == "PLAYER_LOGIN" then
    if not DBH.db then
      DBH:InitDB()
    end
    if DBH.Comm then
      DBH.Comm:Initialize()
    end
    if DBH.ProfSync then
      DBH.ProfSync:Initialize()
    end
    if DBH.BagSync then
      DBH.BagSync:Initialize()
    end
    if DBH.BankSync then
      DBH.BankSync:Initialize()
    end
    if DBH.GearSync then
      DBH.GearSync:Initialize()
    end
    if DBH.QuestSync then
      DBH.QuestSync:Initialize()
    end
    if DBH.BagOverlay then
      DBH.BagOverlay:Initialize()
    end
    if DBH.TradeHelper then
      DBH.TradeHelper:Initialize()
    end
    if DBH.UI then
      DBH.UI:Initialize()
    end
    DBH:Print("v" .. DBH.version .. " loaded. Type /dbh to open or /dbh help for commands.")
  end
end)
