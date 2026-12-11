# Widgets

Player-side LuaUI widgets (not part of the AI DLL). Install by copying a file into
`<Zero-K>/LuaUI/Widgets/` (or a local widgets directory) and enabling it under
Settings → Widgets.

## `builder_veterancy.lua` — Builder Veterancy

Measures reclaim-based veterancy of your constructors: **vet = reclaimed metal /
unit metal cost** (a 300-metal con that reclaimed 600 metal is vet 2). Draws `Vn`
labels over builders in world space (green → gold) and a top-10 panel on screen.

Attribution: every `poll_rate` frames it diffs the metal of features that builders
hold single-target `RECLAIM` orders on and credits the loss to those builders
(split equally if several share the feature). Area reclaim and unit reclaim are not
tracked. Options (Settings → Unit Behaviour → Builder Veterancy): labels on/off,
label threshold, panel on/off + rows, poll rate.

License: GPL v2 (same as the repo).
