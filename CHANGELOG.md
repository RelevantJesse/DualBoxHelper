# Changelog

## v0.5.1
- Added **Quest Mob Hover Tooltips** for tradeable (non-soulbound) quest items: hovering a quest mob now appends a `DualBoxHelper (Combined):` section showing live combined bag totals across both characters (e.g., `Goretusk Snout   6/6 (You:4 Alt:2 — Ready!)`).
- Integrates directly with Questie's NPC lookup (`QuestieTooltips.lookupByKey["m_<npcId>"]`) with a tooltip-line fallback and Forever secret-value safety guards, strictly excluding soulbound quest drops even before the first drop.

## v0.5.0
- Added **Smart Profession Routing** (`ProfSync.lua`) with automatic zero-config profession detection (`GetProfessions` / `GetSkillLineInfo`) synced live across both characters:
  - Automatically routes shared stack consolidations (in both **Bags** and **Bank**) to the matching crafter — **Cloth -> Tailor**, **Ore/Bars/Stone -> Blacksmith/Engineer/JC/Miner**, **Leather/Hides -> Leatherworker/Skinner**, **Herbs -> Alchemist/Inscription/Herbalist**, **Dusts/Essences -> Enchanter**, **Parts/Explosives -> Engineer**, **Gems -> JC/BS/Eng**, **Meat -> Cook** (when exclusive to one character).
  - Proactively suggests handing off crafting materials (`MAT ->` / `<- MAT`) even when the crafter currently holds 0 in their bags, while automatically skipping items needed for your active quests.
  - Added a **`Smart Profs`** toggle button (hover to inspect both characters' detected professions) and `/dbh profs [on|off|mats]`.

## v0.4.2
- Fixed `BANKFRAME_CLOSED` wiping cached bank item contents to empty on WoW Forever (where `GetContainerNumSlots` still reports bank size while `GetContainerItemInfo` returns `nil` during close).
- Added a safety guard in `BankSync` that refuses to overwrite a cached bank snapshot if `freeSlots < totalSlots` but 0 items were readable.
- Fixed trade button falsely displaying `"Staged! Click Trade"` when 0 items were actually placed in the trade window.

## v0.4.1
- Fixed Bank Sync losing track of withdrawn items after closing the Bank window (optimistic local bank update on Withdraw/Deposit + final live scan on `BANKFRAME_CLOSED`).
- Locked Bag -> Bank transfer direction so withdrawing items from Bank into Bags never flips trade direction mid-handoff.
- Floating pill now stays highlighted (`DBH: Trade N bank items!`) after closing the Bank until traded.
- Clicking **Trade Partner** while your Bank is open automatically closes your Bank first (and warns if your partner's Bank is still open).
- Prevented summary text overlap in the Bank tab header.

## v0.4.0
- Added **Bank Sync** (`BankSync.lua`) supporting WoW Forever's Character Bank Tabs (`CharacterBankTab_1..9`) with Classic Bank fallback:
  - Scans and caches each character's Bank in SavedVariables (`Live` while at bank, `Cached` between visits) and syncs partial stacks live with your dualbox partner.
  - Detects both **Local Bag -> Bank** partial stack matches and **Cross-Character Bank <-> Bank / Bag <-> Bank** consolidations.
  - Added a dedicated **Bank** tab in `/dbh` (`/dbh bank`) with one-click **`Deposit Matches`** and **`Withdraw to Trade`** buttons (using `UseContainerItem` to pull only partial stacks, never full stacks!).
  - Automatically stages withdrawn bank-consolidation items in `DBH: Stage Trade` once you open Trade with your partner.

## v0.3.0
- Added **Combined Dualbox Quest Supply Tracker** (`QuestSync.lua`) for tradeable item-collection quests (e.g., *Westfall Stew*):
  - Tracks **uncapped** combined bag totals across both characters (solving WoW's single-character quest-log cap) and alerts with chat + sound the moment all tradeable objectives reach 100% for both characters.
  - Flags when one character is missing a shared collect quest and automatically excludes soulbound quest drops.
  - Added both a **Quests** tab inside `/dbh` and an auto-hiding, collapsible **DBH Quest Supply** mini-tracker HUD (`/dbh tracker`).
  - Added **One-Click Quest Split** (`DBH: Quest Split` on `TradeFrame` and in the Quests tab) using `SplitContainerItem` to automatically split exact turn-in counts straight into the trade window.
  - Added combined quest progress lines directly to bag item tooltips.
- Enabled bag stack consolidation for unbound tradeable `Quest`-category items (checking `bindType` instead of blocking all `classID == 12`).

## v0.2.1
- Added green right-pointing arrow (`->`) overlay on unbound bag items that are Pawn upgrades for a party member.
- Added native **Baganator** corner widget support (`Partner Upgrade (DBH)`, auto-placed in top-right) and default Blizzard bag support.
- Added bag item tooltip line showing partner name, Pawn upgrade percentage, and scale name.
- Fixed Pawn readiness detection (`PawnIsReady()`) and large-upgrade threshold (`PawnBigUpgradeThreshold`).
- Added `/dbh debug` diagnostic command for Pawn gear evaluation.

## v0.2.0
- Added optional **Pawn** integration (`GearSync.lua`) to detect unbound gear upgrades for your dualbox partner using their live Pawn scales, equipped gear, level, and armor/weapon proficiencies.
- Extended one-click **Stage Trade** and UI list to include Pawn gear upgrades alongside stack consolidations.
- Added `/dbh pawn` command.

## v0.1.0
- Initial release for WoW Forever (`16001`).
- Live cross-character bag sync with deterministic slot-saving consolidation solver, Forever surname/GUID peer matching, floating status pill, and one-click `TradeFrame` staging button.
