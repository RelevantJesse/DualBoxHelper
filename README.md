# DualBoxHelper

A lightweight, 100% ToS-compliant World of Warcraft Forever (`16001`) addon built to eliminate the most tedious parts of dualboxing: **cross-character bag space optimization**, **live Pawn gear upgrade detection**, and **one-click trade window staging**.

## Features

### 1. Cross-Character Bag Stack Consolidation
- Automatically syncs tradeable partial stacks live between your grouped characters over hidden addon messages (`PARTY` / `RAID` / `INSTANCE_CHAT`, or optional `WHISPER` when ungrouped).
- Detects every shared stackable item where merging partial stacks frees a full bag slot (e.g., 4 Linen Cloth + 5 Linen Cloth -> 9/20, freeing 1 slot — even when both characters are at 0 free slots!).
- Ignores soulbound, quest, and lootable items, and counts general bag slots separately from quivers/specialty bags.
- Also flags **local self-stacking** opportunities if a single character has unstacked partials in their own bags.
- **Smart Profession Routing (`Smart Profs`):** Automatically detects both characters' learned professions and routes Trade Goods to the rightful crafter in both Bags and Bank (Cloth -> Tailor, Ore/Stone -> Blacksmith/Engineer/Miner, Leather -> Leatherworker, Herbs -> Alchemist, Dusts/Essences -> Enchanter, etc.) — even proactively handing off mats when the crafter currently holds `0` (while protecting items needed for your active quests).
- **4 synchronized stack-direction rules** (synced across both clients):
  - **Balance** — frees slots on whichever character has fewer free spaces, keeping both bags even.
  - **One-Way** — funnels all partial stacks in one direction for fewer clicks.
  - **Keep on Me** / **Keep Partner** — always routes consolidatable stacks to your chosen mule/main.

### 2. Cross-Character Bank Sync & One-Click Withdraw/Deposit
- Scans WoW Forever's Character Bank Tabs (`CharacterBankTab_1..9`, plus Classic fallback) and caches each character's bank in SavedVariables so you can inspect bank overlap even when away from town.
- Detects both **Local Bag -> Bank** matching stacks and **Cross-Character Bank <-> Bank / Bag <-> Bank** consolidations in the **`Bank`** tab (`/dbh bank`).
- **3-Click Bank Cleanup:** Click **`Withdraw to Trade`** to pull exact outgoing partial stacks from your Bank into your Bags -> open Trade & click **`DBH: Stage Trade`** -> partner clicks **`Deposit Matches`** to merge straight into their Bank!

### 3. Live Pawn Gear Upgrade Sharing (Optional `Pawn` Integration)
- When **Pawn** is active, both characters scan unbound weapons and armor in their bags and evaluate them live using the **receiving character's own Pawn scales, equipped gear, class/armor proficiencies, and level** (preserving random suffixes like *"of the Owl"* / *"of the Bear"*).
- Never suggests trading away an item that is an equal or larger upgrade for the character currently holding it, and deduplicates per slot so only the best upgrade per equipment slot is recommended.
- **In-Bag Right-Arrow Overlay:** Displays a crisp green right-pointing arrow (`->`) in the top-right corner of unbound bag items that are upgrades for your party member — supports **Baganator** (via native `RegisterCornerWidget`) and **default Blizzard bags**, plus adds a tooltip line showing who the upgrade is for, the `%` gain, and the Pawn scale.

### 3. Combined Tradeable Quest Supply & Turn-In Split
- Tracks **uncapped** combined bag counts across both characters for tradeable item-collection quests (like *Westfall Stew*, *Goretusk Liver Pie*, or *Green Hills of Stranglethorn*), solving WoW's per-character objective cap (`3/3`) that hides surplus items in Questie/RestedXP.
- Displays live combined progress (`6/6`) in both a **Quests** tab inside `/dbh` and a compact, auto-hiding **DBH Quest Supply** mini-tracker HUD, adds combined totals to bag item tooltips, and appends a **`DualBoxHelper (Combined):`** block when hovering quest mobs (integrating with **Questie** while strictly excluding soulbound quest drops).
- Alerts you the moment combined totals hit 100% for both characters, flags when a partner is missing the quest, and excludes soulbound quest drops automatically.
- **One-Click Quest Split at Turn-In:** Keep everything stacked on one character while farming to save bag slots, then click **`DBH: Quest Split`** when trading at the quest giver to automatically split exact needed counts straight into the trade window.

### 4. One-Click Trade Staging
- Docks a **`DBH: Stage N Items`** button right above Blizzard's Trade window (and inside `/dbh`).
- One click loads up to 6 recommended partial stacks and Pawn gear upgrades directly into empty trade slots without ever touching full stacks.
- You still click **Trade** manually in compliance with Blizzard's protected trade API.

## Commands

| Command | Action |
| --- | --- |
| `/dbh` | Toggle the DualBoxHelper window |
| `/dbh bank` | Open the Bank Sync tab |
| `/dbh quests` | Open the combined Quests tab |
| `/dbh tracker` | Toggle the auto-hiding quest supply mini-tracker HUD |
| `/dbh sync` | Force a bag, bank, gear & quest sync with your partner |
| `/dbh profs [on\|off\|mats]` | View detected professions or toggle Smart Profession Routing / proactive mat handoffs |
| `/dbh mode balance \| oneway \| me \| partner` | Switch stack-direction rule |
| `/dbh pawn` | Toggle Pawn gear upgrade recommendations |
| `/dbh partner <Name>` | Set optional whisper partner when ungrouped (`/dbh partner clear` to reset) |
| `/dbh badge` | Toggle the floating status pill |
| `/dbh test` | Toggle solo mock partner mode to preview the UI |
| `/dbh debug` | Print Pawn gear evaluation diagnostics |

## Installation

1. Install **DualBoxHelper** on both characters/accounts.
2. Group your characters together — syncing starts automatically with zero configuration.
3. *(Optional)* Enable **Pawn** for cross-character gear upgrade detection and **Baganator** for native corner-widget positioning.

## License

MIT License — see [LICENSE](LICENSE).
