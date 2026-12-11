# Widgets

Player-side LuaUI widgets (not part of the AI DLL). Install by copying a file into
`<Zero-K>/LuaUI/Widgets/` (or a local widgets directory) and enabling it under
Settings → Widgets.

## `builder_veterancy.lua` — Builder Veterancy

Measures reclaim-based veterancy of your constructors: **vet = reclaimed metal /
unit metal cost** (a 300-metal con that reclaimed 600 metal is vet 2). Vet level is
shown with **Zero-K's own rank icons** (`LuaUI/Images/Ranks/rank1-3.png`,
`star.png`, `goldstar.png`, `goldeverything.png` — the same textures and vet→icon
mapping as `unit_rank_icons.lua`, drawn next to the unit via `WG.icons` in a
separate `bvrank` slot), plus a top-10 panel on screen. If the Unit Icons widget is
off (or the `use_icons` option is disabled), `Vn` text labels are drawn instead.

Attribution: every `poll_rate` frames it reads the tracked builders' current
command. For a `RECLAIM` command, `params[1]` is the feature the engine is
currently draining (`featureID + Game.maxUnits` — true for single-target and
area reclaims alike), and the metal lost since the last poll is credited to
that builder, split proportional to buildpower if shared (the engine's reclaim
rate scales with bp, so a 30 bp con on one wreck earns 3x the exp of a 10 bp
one; vet is still reclaimed / unit cost). A feature fully drained between two
polls is credited from its last-seen metal to its last claimants, so fast
reclaims aren't lost. Builders on `FIGHT` orders count too (ZK auto-reclaims
while fighting): each counts as a moving reclaim area of ~150 m around itself.
Unit-target reclaim is not tracked. **Debug logging** (Settings → Unit
Behaviour → Builder Veterancy) samples each builder's first command (logged on
change plus a per-heartbeat tally), logs first-credit and rank-up events, and
adds a ~30s heartbeat with totals. **Scope option** (Settings → Unit Behaviour → Builder Veterancy):
1 = own team only, 2 = whole alliance [default — ZK allies share vision within
the allyteam, so allied units never leave "LOS" unless dead/captured and their
command queues and reclaimed wrecks are readable; this is shared info, not
cheating], 3 = everyone — automatically forced while spectating, since
spectators see all
teams. Options also include: rank icons on/off, text labels + threshold,
panel on/off + rows, poll rate.

License: GPL v2 (same as the repo).
