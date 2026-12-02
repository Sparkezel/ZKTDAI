# Utility planner (v3 design) — decisions by utility, not thresholds

Goal: replace threshold-gated choices with **utility-scored choices**, while keeping
the doctrine bias (heavy defenses, army massing, eco). Implementation is left to the
local agent; this doc is the design + frank impact assessment.

## 1. What we have today: threshold automata
Nearly every decision is an if-threshold tuned in isolation: `wants_energy`
(income < usage + 2), parity 0.8 solar backup, wind only if `wind_max >= 1.5`,
army/porc fixed spend shares (0.6 / 0.2), storages every 35 m/s, porc ladder by income
tier, `push_size = 12`, all-in after 36000 f without enemy eco, retreat at 35% HP,
sabotage static value table, FOB at 350 behind front, planner con caps
(1 energy / 1 base / 3 expand / 4 reclaim, big projects every 1800 f). Thresholds do
not compete for the same metal and cannot express "this raid is worth more than the
next mex."

## 2. What utility genuinely changes (frank)
1. **Budget becomes a competition.** Inbound raid (threat eta) raises defense utility
   above army's *dynamically*; porc wins the metal this window, army waits, next
   window re-evaluates. Adaptive pacing instead of fixed shares — the biggest win.
2. **Expansion vs army becomes explicit.** Mex utility = marginal income × horizon −
   cost − raid risk; army unit utility = counter-value vs observed enemy comp. On small
   maps or vs early rush: skip the 4th mex, mass army. Today impossible.
3. **Porc by coverage value, not income tier.** Turret utility = (protected value ×
   local threat) − cost − energy upkeep; porc the threatened side first; decon when
   protection utility < reclaim value (decon becomes a comparison, not a radius rule).
4. **Army composition counters dynamically** from sightings (enemy air → AA, enemy
   porc → arty/raiders) instead of a fixed mix.
5. **All-in becomes a win-probability estimate**, not a 20-min timer: trigger when
   (our value − enemy value) × aggression bias crosses zero.
6. **Sabotage** (already quasi-utility): add travel cost + current target relevance.

## 3. What it does NOT change (frank)
- The **opening stays scripted** — ZK's early curve dominates; utility would re-derive
  mex-first anyway. Don't touch it.
- **Hard constraints stay gates, not utilities**: `can_spend`, build-site validity,
  LOS, factory-exit blocking, retreat-at-low-HP. Gates filter candidates *before*
  scoring; utilities never override safety.
- Utility buys most in **mid/late-game tradeoffs**; early game it mostly confirms
  existing thresholds. Risks: oscillation (mitigate with stickiness — Queued/Active
  projects already commit until done/timeout), debuggability (log scores into
  status_json / operator board), noisy enemy-value estimates (our intel is LOS/radar +
  memory). Wrong weights can make the early game *worse* — hence the untouched opening.

## 4. Proposed shape
A shared utility layer over the ecov2 job queue (`docs/ecov2.md`):

```
candidate action (mex site, turret site, unit, energy, project, fob, strike)
  → hard gates (can_spend / build site / LOS / safety) filter
  → score = Σ domain_value × doctrine_weight   (doctrine weights = AIOptions: heavy_defense, army, eco, aggression)
  → highest score wins the window's budget / assignment slot
```

- New module `crates/zktdai/src/utility.rs`: `pub fn score(...)` per domain + a
  `Doctrine` weight struct read from options at Init.
- Substrate already exists: `war_chest.rs` ledger (budget + reservations),
  `threat.rs` (risk/eta), `territory.rs` (map control), sabotage value table,
  `planner.rs` job queue (urgency ≈ utility).
- Estimators we have: our army/eco value (unit count × cost, ledger), threat eta
  (threat.rs), spots value (territory), target values (sabotage). **Gaps**: enemy
  army/eco value beyond LOS/radar (sabotage `seen` only) — extend memory; ally intel
  (v0.3 #18 via `call_lua_rules`).
- Prior art (see `docs/possible-helk-integration.md` + research notes in ecov2):
  MTAS utility task allocation (IEEE TCIAIG 2013), GBC `IntelliCost` cost model, McCoy
  AAAI-08 priority queues + resource locking.

## 5. Migration order (suggested)
1. `utility.rs` skeleton + Doctrine options + score logging into status_json/board.
2. Porc turret choice (most threshold-y): coverage-value scoring per candidate site.
3. Spend allocation: replace fixed army/porc shares with utility competition per
   300 f window (keep reserve floor + High-priority bucket as gates).
4. Army mix from sightings; 5. all-in trigger; 6. expansion skip under raid risk.

## 6. Hard requirements
- Never regress the scripted opening; gates stay gates; stickiness via project
  commitment; scores logged (operator dashboard) so choices stay explainable;
  verify with `tools/headless` A/B vs current thresholds (win rate vs CircuitAI:Normal,
  issue #2).
