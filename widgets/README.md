
## `unit_slow_spread.lua` — Slow & Burn Spreader

Spreads debuffs across all enemies in range instead of dumping them on one target:

- **Slow mode** (Bolas / hoverheavyraid, commander slow-weapon module, any unit
  whose weapon has `timeslow_*` / `area_damage_is_slow`): while any enemy in
  weapon range has `slowState` (rules param, LOS) below the threshold (default
  40%), attack the least-slowed one; once all are slowed enough, the override is
  released and normal targeting resumes.
- **Burn mode** (Pyro / jumpraid, Dante / striderdante — any weapon with
  `burnChance > 0`): attack the nearest enemy in range that is not `on_fire`
  yet; when all are burning, resume normal targeting.

Units are auto-detected from their weapon defs — no unit list to maintain. A
manual player `ATTACK` order on a managed unit pins it on that target until the
target dies or leaves range (option `respect_manual`). Air units are skipped
(beams/flamers don't hit them). Options under Settings → Unit Behaviour →
Slow & Burn Spreader.
