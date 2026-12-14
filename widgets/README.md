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
separate `bvrank` slot), plus a Chili leaderboard window (toggle button in the top-left command bar, endgame reclaim trophy icon; adjustable background opacity). If the Unit Icons widget is
off (or the `use_icons` option is disabled), `Vn` text labels are drawn instead.

Attribution: every `poll_rate` frames it diffs the metal of features that builders
hold single-target `RECLAIM` orders on and credits the loss to those builders
(split proportional to buildpower if shared: the engine's reclaim rate scales
with bp, so a 30 bp con on one wreck earns 3x the exp of a 10 bp one; vet is
still reclaimed / unit cost). Area reclaim and unit reclaim are not
tracked. **Scope option** (Settings → Gameplay → Sparks → Builder Veterancy):
1 = own team only, 2 = whole alliance [default — ZK allies share vision within
the allyteam, so allied units never leave "LOS" unless dead/captured and their
command queues and reclaimed wrecks are readable; this is shared info, not
cheating], 3 = everyone — automatically forced while spectating, since
spectators see all
teams. Options also include: rank icons on/off, text labels + threshold,
panel on/off + rows, poll rate.

License: GPL v2 (same as the repo).

## Settings tab icon (energy bolt)

The Settings **menu-tab** icon for `Settings/Gameplay/Sparks` is assigned in the
game's `LuaUI/Configs/epicmenu_conf.lua` (`confdata.subMenuIcons`, a local table in
gui_epicmenu — not reachable from widgets at runtime). The widgets already show
`LuaUI/Images/energy.png` on their option rows. To also icon the tab itself, add
one line to your local `epicmenu_conf.lua` inside `confdata.subMenuIcons`:

```lua
['Settings/Gameplay/Sparks'] = imgPath..'energy.png',
```
