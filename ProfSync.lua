local _, DBH = ...

local ProfSync = {}
DBH.ProfSync = ProfSync

local pendingScanTimer = false
local lastSentProfPayload = nil
local lastSentProfAt = 0

-- Canonical WoW SkillLine IDs (locale-independent)
local PROF = {
  ALCHEMY = 171,
  BLACKSMITHING = 164,
  ENCHANTING = 333,
  ENGINEERING = 202,
  HERBALISM = 182,
  LEATHERWORKING = 165,
  MINING = 186,
  SKINNING = 393,
  TAILORING = 197,
  JEWELCRAFTING = 755,
  INSCRIPTION = 773,
  COOKING = 185,
  FIRST_AID = 129,
  FISHING = 356,
}

local PROF_SHORT_LABEL = {
  [PROF.ALCHEMY] = "Alch",
  [PROF.BLACKSMITHING] = "BS",
  [PROF.ENCHANTING] = "Ench",
  [PROF.ENGINEERING] = "Eng",
  [PROF.HERBALISM] = "Herb",
  [PROF.LEATHERWORKING] = "LW",
  [PROF.MINING] = "Mining",
  [PROF.SKINNING] = "Skin",
  [PROF.TAILORING] = "Tailor",
  [PROF.JEWELCRAFTING] = "JC",
  [PROF.INSCRIPTION] = "Inscr",
  [PROF.COOKING] = "Cook",
  [PROF.FIRST_AID] = "FirstAid",
  [PROF.FISHING] = "Fish",
}

local PROF_FULL_NAME = {
  [PROF.ALCHEMY] = "Alchemy",
  [PROF.BLACKSMITHING] = "Blacksmithing",
  [PROF.ENCHANTING] = "Enchanting",
  [PROF.ENGINEERING] = "Engineering",
  [PROF.HERBALISM] = "Herbalism",
  [PROF.LEATHERWORKING] = "Leatherworking",
  [PROF.MINING] = "Mining",
  [PROF.SKINNING] = "Skinning",
  [PROF.TAILORING] = "Tailoring",
  [PROF.JEWELCRAFTING] = "Jewelcrafting",
  [PROF.INSCRIPTION] = "Inscription",
  [PROF.COOKING] = "Cooking",
  [PROF.FIRST_AID] = "First Aid",
  [PROF.FISHING] = "Fishing",
}

-- Fallback name lookup (English) if a client doesn't return numeric skillLine IDs
local NAME_TO_PROF = {
  ["alchemy"] = PROF.ALCHEMY,
  ["blacksmithing"] = PROF.BLACKSMITHING,
  ["enchanting"] = PROF.ENCHANTING,
  ["engineering"] = PROF.ENGINEERING,
  ["herbalism"] = PROF.HERBALISM,
  ["leatherworking"] = PROF.LEATHERWORKING,
  ["mining"] = PROF.MINING,
  ["skinning"] = PROF.SKINNING,
  ["tailoring"] = PROF.TAILORING,
  ["jewelcrafting"] = PROF.JEWELCRAFTING,
  ["inscription"] = PROF.INSCRIPTION,
  ["cooking"] = PROF.COOKING,
  ["first aid"] = PROF.FIRST_AID,
  ["fishing"] = PROF.FISHING,
}

-- =========================================================================
-- Local Profession Detection (Forever GetProfessions + Classic SkillLines)
-- =========================================================================

function ProfSync:ScanLocalProfessions()
  local profs = {}

  if type(GetProfessions) == "function" and type(GetProfessionInfo) == "function" then
    local slots = { GetProfessions() }
    for _, slot in pairs(slots) do
      if type(slot) == "number" then
        local name, _, _, _, _, _, skillLine = GetProfessionInfo(slot)
        local id = (type(skillLine) == "number" and PROF_FULL_NAME[skillLine]) and skillLine or nil
        if not id and type(name) == "string" then
          id = NAME_TO_PROF[name:lower()]
        end
        if id then
          profs[id] = true
        end
      end
    end
  elseif type(GetNumSkillLines) == "function" and type(GetSkillLineInfo) == "function" then
    local num = GetNumSkillLines() or 0
    for i = 1, num do
      local skillName, isHeader = GetSkillLineInfo(i)
      if not isHeader and type(skillName) == "string" then
        local id = NAME_TO_PROF[skillName:lower()]
        if id then
          profs[id] = true
        end
      end
    end
  end

  local snap = {
    name = DBH:GetPlayerFullName(),
    guid = DBH:GetPlayerGUID(),
    profs = profs,
    updatedAt = GetTime(),
  }
  DBH.state.localProfs = snap
  return snap
end

function ProfSync:FormatProfList(profSet)
  if not profSet then
    return "none"
  end
  local names = {}
  local ids = {}
  for id in pairs(profSet) do
    table.insert(ids, id)
  end
  table.sort(ids)
  for _, id in ipairs(ids) do
    table.insert(names, PROF_FULL_NAME[id] or tostring(id))
  end
  if #names == 0 then
    return "none"
  end
  return table.concat(names, ", ")
end

function ProfSync:GetShortLabel(profID)
  return PROF_SHORT_LABEL[profID] or "Prof"
end

function ProfSync:GetFullName(profID)
  return PROF_FULL_NAME[profID] or "Profession"
end

-- =========================================================================
-- Compact Serialization: guid|197,333,185
-- =========================================================================

function ProfSync:SerializeProfessions(snap)
  if not snap then
    return nil
  end
  local ids = {}
  for id in pairs(snap.profs or {}) do
    table.insert(ids, id)
  end
  table.sort(ids)
  local parts = {}
  for _, id in ipairs(ids) do
    table.insert(parts, tostring(id))
  end
  return string.format("%s|%s", snap.guid or "", table.concat(parts, ","))
end

function ProfSync:DeserializeProfessions(sender, payload)
  local guid, listStr = payload:match("^([^|]*)|?(.*)$")
  if not guid then
    return nil
  end
  if guid == "" then
    guid = nil
  end

  local profs = {}
  if listStr and listStr ~= "" then
    for token in listStr:gmatch("%d+") do
      local id = tonumber(token)
      if id and PROF_FULL_NAME[id] then
        profs[id] = true
      end
    end
  end

  return {
    name = DBH:NormalizeName(sender) or sender,
    guid = guid,
    profs = profs,
    updatedAt = GetTime(),
  }
end

function ProfSync:OnPeerProfessions(sender, payload)
  local snap = self:DeserializeProfessions(sender, payload)
  if not snap then
    return
  end
  if DBH:IsSelf(snap.name, snap.guid) then
    return
  end

  DBH.state.peerProfs[snap.name] = snap
  if DBH.BagSync then
    DBH.BagSync:Recompute()
  end
  if DBH.BankSync then
    DBH.BankSync:Recompute()
  end
end

-- =========================================================================
-- Item -> Profession Priority Rules
-- Returns ordered tiers of SkillLine IDs: { { tier1_ids... }, { tier2_ids... } }
-- A tier picks a winner ONLY when one character matches the tier and the other does NOT.
-- =========================================================================

function ProfSync:GetProfessionTiersForItem(itemID)
  if not itemID then
    return nil
  end
  local itemName, _, _, _, _, _, _, _, _, _, _, classID, subClassID = DBH.API.GetItemInfo(itemID)
  if not classID then
    return nil
  end

  -- Only route Trade Goods (classID == 7)
  if classID ~= 7 then
    return nil
  end

  local nameLower = itemName and itemName:lower() or ""

  if subClassID == 5 then
    -- Cloth (Linen, Wool, Silk, Mageweave, Runecloth, etc.)
    return {
      { PROF.TAILORING },
      { PROF.FIRST_AID },
    }
  elseif subClassID == 6 then
    -- Leather (Scraps, Leather, Hides, Scales)
    return {
      { PROF.LEATHERWORKING },
      { PROF.SKINNING },
    }
  elseif subClassID == 7 then
    -- Metal & Stone (Ores, Bars, Stones)
    if nameLower:find("ore", 1, true) then
      -- Ore: Blacksmith/Engineer/JC first, OR Miner who can smelt it
      return {
        { PROF.BLACKSMITHING, PROF.ENGINEERING, PROF.JEWELCRAFTING },
        { PROF.MINING },
      }
    else
      -- Bars & Stones: crafters first, then Miner
      return {
        { PROF.BLACKSMITHING, PROF.ENGINEERING, PROF.JEWELCRAFTING },
        { PROF.MINING },
      }
    end
  elseif subClassID == 9 then
    -- Herbs (Peacebloom, Silverleaf, Earthroot, etc.)
    return {
      { PROF.ALCHEMY, PROF.INSCRIPTION },
      { PROF.HERBALISM },
    }
  elseif subClassID == 12 then
    -- Enchanting (Dusts, Essences, Shards)
    return {
      { PROF.ENCHANTING },
    }
  elseif subClassID == 4 then
    -- Gems / Jewelcrafting
    return {
      { PROF.JEWELCRAFTING },
      { PROF.BLACKSMITHING, PROF.ENGINEERING },
    }
  elseif subClassID == 1 or subClassID == 2 or subClassID == 3 then
    -- Parts, Explosives, Devices
    return {
      { PROF.ENGINEERING },
    }
  elseif subClassID == 8 then
    -- Cooking / Meat (only routes if one char has Cooking and the other doesn't)
    return {
      { PROF.COOKING },
    }
  elseif subClassID == 11 then
    -- Selected "Other" Trade Goods with unambiguous crafters
    if nameLower:find("spider's silk", 1, true) or nameLower:find("spider silk", 1, true) or nameLower:find("bolt of", 1, true) then
      return {
        { PROF.TAILORING },
        { PROF.LEATHERWORKING },
      }
    elseif nameLower:find("pearl", 1, true) then
      return {
        { PROF.TAILORING, PROF.BLACKSMITHING, PROF.ENCHANTING },
      }
    end
  end

  return nil
end

function ProfSync:GetProfSetForChar(charName)
  if not charName then
    return nil
  end
  local me = DBH:GetPlayerFullName()
  if me and charName:lower() == me:lower() then
    local localSnap = DBH.state.localProfs or self:ScanLocalProfessions()
    return localSnap and localSnap.profs or nil
  end
  local peerSnap = DBH.state.peerProfs and DBH.state.peerProfs[charName]
  if not peerSnap then
    local lower = charName:lower()
    for k, v in pairs(DBH.state.peerProfs or {}) do
      if k:lower() == lower then
        peerSnap = v
        break
      end
    end
  end
  return peerSnap and peerSnap.profs or nil
end

local function FindMatchingProfInTier(profSet, tier)
  if not profSet then
    return nil
  end
  for _, profID in ipairs(tier) do
    if profSet[profID] then
      return profID
    end
  end
  return nil
end

-- Determines if one of (charNameA, charNameB) is the exclusive preferred profession owner for itemID.
-- Returns: winner ("A" or "B" or nil), winningProfID (number or nil)
function ProfSync:GetPreferredOwner(itemID, charNameA, charNameB)
  if not DBH.db or not DBH.db.profRoutingEnabled then
    return nil, nil
  end

  local tiers = self:GetProfessionTiersForItem(itemID)
  if not tiers then
    return nil, nil
  end

  local profsA = self:GetProfSetForChar(charNameA)
  local profsB = self:GetProfSetForChar(charNameB)
  if not profsA or not profsB then
    return nil, nil
  end

  for _, tier in ipairs(tiers) do
    local matchA = FindMatchingProfInTier(profsA, tier)
    local matchB = FindMatchingProfInTier(profsB, tier)
    if matchA and not matchB then
      return "A", matchA
    elseif matchB and not matchA then
      return "B", matchB
    elseif matchA and matchB then
      -- Both characters share this profession tier -> no exclusive owner, defer to normal rule
      return nil, nil
    end
  end

  return nil, nil
end

-- =========================================================================
-- Proactive Profession Mat Handoff (even when the crafter currently holds 0!)
-- =========================================================================

local function IsItemNeededForLocalQuest(itemID)
  if not itemID or not DBH.QuestSync then
    return false
  end
  local itemName = DBH.API.GetItemInfo(itemID)
  if not itemName then
    return false
  end
  local qList = DBH.QuestSync:GetQuestInfoForItemName(itemName)
  if not qList then
    return false
  end
  for _, q in ipairs(qList) do
    if (q.myReq or 0) > 0 then
      return true
    end
  end
  return false
end

function ProfSync:ComputeProactiveMatTransfers(localSnap, peerSnap, alreadyPlannedIDs)
  local outgoing = {}
  local incoming = {}

  if not DBH.db or not DBH.db.profRoutingEnabled or not DBH.db.proactiveProfMats then
    return outgoing, incoming
  end
  if not localSnap or not peerSnap then
    return outgoing, incoming
  end
  -- Respect explicit "Keep on Me" / "Keep Partner" manual override
  if DBH.db.directionMode == "keeper" then
    return outgoing, incoming
  end

  local localName = localSnap.name
  local peerName = peerSnap.name
  if not self:GetProfSetForChar(localName) or not self:GetProfSetForChar(peerName) then
    return outgoing, incoming
  end

  -- 1. Check items in OUR bags that belong exclusively to PARTNER's profession
  for itemID, entry in pairs(localSnap.items or {}) do
    if not (alreadyPlannedIDs and alreadyPlannedIDs[itemID]) and (entry.count or 0) > 0 then
      if not IsItemNeededForLocalQuest(itemID) then
        local winner, profID = self:GetPreferredOwner(itemID, localName, peerName)
        if winner == "B" and profID then
          local rem = entry.count % entry.maxStack
          local moveQty = (rem > 0) and rem or math.min(entry.count, entry.maxStack)
          table.insert(outgoing, {
            kind = "PROF_OUT",
            direction = "OUT",
            itemID = itemID,
            qty = moveQty,
            totalOwned = entry.count,
            maxStack = entry.maxStack,
            profID = profID,
            profShort = self:GetShortLabel(profID),
            profFull = self:GetFullName(profID),
            allowFullStack = (rem == 0),
          })
        end
      end
    end
  end

  -- 2. Check items in PARTNER's bags that belong exclusively to OUR profession
  for itemID, entry in pairs(peerSnap.items or {}) do
    if not (alreadyPlannedIDs and alreadyPlannedIDs[itemID]) and (entry.count or 0) > 0 then
      local winner, profID = self:GetPreferredOwner(itemID, localName, peerName)
      if winner == "A" and profID then
        local rem = entry.count % entry.maxStack
        local moveQty = (rem > 0) and rem or math.min(entry.count, entry.maxStack)
        table.insert(incoming, {
          kind = "PROF_IN",
          direction = "IN",
          itemID = itemID,
          qty = moveQty,
          totalOwned = entry.count,
          maxStack = entry.maxStack,
          profID = profID,
          profShort = self:GetShortLabel(profID),
          profFull = self:GetFullName(profID),
        })
      end
    end
  end

  table.sort(outgoing, function(a, b) return a.itemID < b.itemID end)
  table.sort(incoming, function(a, b) return a.itemID < b.itemID end)
  return outgoing, incoming
end

-- =========================================================================
-- Scanning & Scheduling
-- =========================================================================

function ProfSync:ScanAndSync(forceBroadcast)
  local snap = self:ScanLocalProfessions()
  local payload = self:SerializeProfessions(snap)
  local now = GetTime()

  if payload and (forceBroadcast or payload ~= lastSentProfPayload or (now - lastSentProfAt) > 60) then
    lastSentProfPayload = payload
    lastSentProfAt = now
    if DBH.Comm then
      DBH.Comm:BroadcastProfessions(payload)
    end
  end

  if DBH.BagSync then
    DBH.BagSync:Recompute()
  end
  if DBH.BankSync then
    DBH.BankSync:Recompute()
  end
end

function ProfSync:ScheduleScan(forceBroadcast)
  if pendingScanTimer then
    return
  end
  pendingScanTimer = true
  if C_Timer and C_Timer.After then
    C_Timer.After(0.5, function()
      pendingScanTimer = false
      ProfSync:ScanAndSync(forceBroadcast)
    end)
  else
    pendingScanTimer = false
    self:ScanAndSync(forceBroadcast)
  end
end

function ProfSync:PrintStatus()
  local localSnap = DBH.state.localProfs or self:ScanLocalProfessions()
  DBH:Print(string.format(
    "Smart Profession Routing: %s | Proactive Mat Handoff: %s",
    (DBH.db and DBH.db.profRoutingEnabled) and "ON" or "OFF",
    (DBH.db and DBH.db.proactiveProfMats) and "ON" or "OFF"
  ))
  DBH:Print("  You: " .. self:FormatProfList(localSnap and localSnap.profs))
  local peer = DBH.state.activePeer
  if peer then
    local peerProfs = self:GetProfSetForChar(peer)
    DBH:Print("  " .. DBH:ShortName(peer) .. ": " .. self:FormatProfList(peerProfs))
  end
end

function ProfSync:Initialize()
  local frame = CreateFrame("Frame")
  frame:RegisterEvent("SKILL_LINES_CHANGED")
  pcall(frame.RegisterEvent, frame, "LEARNED_SPELL_IN_SKILL_LINE")
  pcall(frame.RegisterEvent, frame, "TRADE_SKILL_LIST_UPDATE")
  frame:SetScript("OnEvent", function()
    ProfSync:ScheduleScan(false)
  end)

  if C_Timer and C_Timer.After then
    C_Timer.After(1.1, function()
      ProfSync:ScanAndSync(true)
    end)
  else
    self:ScanAndSync(true)
  end
end
