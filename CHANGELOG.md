# Changelog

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
