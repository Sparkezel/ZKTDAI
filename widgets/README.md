
## `unit_newton_pushpull.lua` — Newton Push/Pull Orders

Impulse units (Newton, Zenith, Jugglernaut — any unit with an `impulse` weapon)
normally fire by their stored polarity. This widget adds **F = push attack** and
**D = pull attack** (command buttons on impulse units + hotkeys), using the game's
own polarity state icons (`LuaUI/Images/commands/states/push.png` / `pull.png`).
Pressing F/D sets the unit's `PUSH_PULL` state (cmd 35666) if it differs; a `flip_keys` option swaps them (F=pull, D=push), then
issues a normal ATTACK at the clicked target/ground (or mouse position for the
hotkey). Idle units with no order keep their stored polarity — nothing is forced.
Debug logging behind a `debug` option. Options under
Settings → Gameplay → Sparks → Newton Push/Pull Orders.

## Settings tab icon (energy bolt)

The Settings **menu-tab** icon for `Settings/Gameplay/Sparks` is assigned in the
game's `LuaUI/Configs/epicmenu_conf.lua` (`confdata.subMenuIcons`, a local table in
gui_epicmenu — not reachable from widgets at runtime). The widgets already show
`LuaUI/Images/energy.png` on their option rows. To also icon the tab itself, add
one line to your local `epicmenu_conf.lua` inside `confdata.subMenuIcons`:

```lua
['Settings/Gameplay/Sparks'] = imgPath..'energy.png',
```
