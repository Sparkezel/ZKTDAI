
## `unit_newton_pushpull.lua` — Newton Push/Pull Orders

Impulse units (Newton, Zenith, Jugglernaut — any unit with an `impulse` weapon)
normally fire by their stored polarity. This widget adds **F = push attack** and
**D = pull attack** (command buttons on impulse units + hotkeys), using the game's
own polarity state icons (`LuaUI/Images/commands/states/push.png` / `pull.png`).
Pressing F/D sets the unit's `PUSH_PULL` state (cmd 35666) if it differs, then
issues a normal ATTACK at the clicked target/ground (or mouse position for the
hotkey). Idle units with no order keep their stored polarity — nothing is forced.
Debug logging behind a `debug` option. Options under
Settings → Gameplay → Sparks → Newton Push/Pull Orders.
