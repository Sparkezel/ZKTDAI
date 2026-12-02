# Game AI Pro 1 — chapter summaries (study notes)

Source: *Game AI Pro: Collected Wisdom of Game AI Professionals*, ed. Steve Rabin,
CRC Press 2013 — chapters free to read at http://www.gameaipro.com/ (per-chapter PDFs at
`gameaipro.com/GameAIPro/GameAIPro_ChapterNN_<Title>.pdf`). CRC Press retains copyright;
these are **our own summaries**, not the text — read the originals on the site. Official
ebook: O'Reilly / Routledge (ISBN 9781466565975).

★ = directly relevant to ZKTDAI (see `docs/utility-planner.md`, `docs/ecov2.md`).

## Section 1 — General Wisdom
1. **What is Game AI?** (Kevin Dill) — defines game AI vs academic AI; covers the
   Kohan 2 RTS cheating discussion ("cheat only if it improves the experience") and the
   history of RTS AI evolution. ★ (fairness/fog-of-war framing for our `enemy_units()` quirk).
2. **Informing Game AI through the Study of Neurology** (Brett Laming) — maps biological
   signal processing (action potentials, reflex arcs, compartmentalization) onto AI
   design analogies; argues for physically grounded behavior.
3. **Advanced Randomness** (Rabin, Goldblatt, Silva) — Gaussian randomness, filtered
   randomness, and Perlin noise for more natural-looking variation than uniform RNG.

## Section 2 — Architecture
4. **Behavior Selection Algorithms: An Overview** (Dawe et al.) — surveys FSMs, BTs,
   utility AI, planners, GOAP: strengths, weaknesses, when to pick which. ★
5. **Structural Architecture — Common Tricks of the Trade** (Kevin Dill) — practical
   patterns for organizing AI code: blackboards, subsumption-style layering, data-driven
   config.
6. **The Behavior Tree Starter Kit** (Champandard, Dunstan) — a minimal but complete BT
   implementation with design pitfalls (no memory, thrashing) and fixes.
7. **Real-World Behavior Trees in Script** (Dawe) — running BTs from script data instead
   of compiled code; designer-editable trees.
8. **Simulating Behavior Trees: BT/Planner Hybrid** (Hilburn) — using simulation to
   evaluate BT branches before committing (lookahead).
9. **An Introduction to Utility Theory** (Rez Graham) ★ — the canonical utility-AI
   primer: scores from considerations, qualifiers to combine them, curve shapes, avoiding
   oscillation. Directly the model for our `utility.rs`.
10. **Building Utility Decisions into Your Existing Behavior Tree** (Merrill) ★ —
    practical patterns for injecting utility selectors into BTs (utility as a selector
    node, considerations re-evaluated per tick).
11. **Reactivity and Deliberation in Decision-Making Systems** (Côté) ★ — the
    reactive-vs-deliberative spectrum; when slow planning is affordable (our 300 f ticks
    vs per-frame events).
12. **Exploring HTN Planners through Example** (Humphreys) ★ — HTN decomposition with
    compound/primitive tasks, preconditions, culling branches; good primer for a future
    ZKTDAI planner.
13. **Hierarchical Plan-Space Planning for Multi-Unit Combat Maneuvers** (van der
    Sterren) ★ — HTN + A* to coordinate *groups* of units into joint maneuvers (defend /
    attack / load / unload tasks); the closest thing in the book to our army/taskgroup
    planning.
14. **Phenomenal AI LOD Control with the LOD Trader** (Sunshine-Hill) ★ — AI level-of-
    detail: a "trader" that buys/sells thinking budget per agent based on importance, so
    1000 NPCs run at 60 FPS. Directly relevant to our per-module cadences (war %30,
    porc %150, …).
15. **Runtime Compiled C++** (Binks, Jack, Wilson) — hot-reloading C++ at runtime for
    fast AI iteration.
16. **Plumbing the Forbidden Depths: Scripting and AI** (Lewis) — safe sandboxed scripting
    (Lua) embedded in C++ AI, with the security pitfalls.

## Section 3 — Movement and Pathfinding
17. **Pathfinding Architecture Optimizations** (Rabin, Sturtevant) — budgeting pathfinding
    across frames, hierarchies, caching; relevant to our pathing cost concerns.
18. **Choosing a Search Space Representation** (Sturtevant) — grids vs navmeshes vs
    graphs: memory/time/quality tradeoffs.
19. **High-Order Navigation Meshes via Wavefront Edge Expansion** (Hale, Youngblood) —
    generating navmeshes automatically from level geometry.
20. **Precomputed Pathfinding for Large MMO Worlds** (Gravot, Yokoyama, Miyake) —
    offline precomputation for huge worlds.
21. **Formation Movement Using Steering Circles** (Bjore) — keeping formations while
    steering (relevant to taskgroups moving together).
22. **Collision Avoidance for Pre-Planned Locomotion** (Anguelov) — avoiding collisions
    along precomputed paths (units following the same lane).
23. **Crowd Pathfinding and Steering Using Flow Field Tiles** (Emerson) — flow fields for
    many units on a grid.
24. **Efficient Crowd Simulation for Mobile Games** (Pentheny) — lightweight crowd sim
    for constrained hardware.
25. **Animation-Driven Locomotion with Locomotion Planning** (Ciupinski) — planning
    movement at the animation level.

## Section 4 — Strategy and Tactics
26. **Tactical Position Selection: An Architecture and Query Language** (Matthew Jack) ★★ —
    Crytek's TPS: a bytecode-compiled query language over a point database ("options"
    subqueries with prefer/discard criteria, e.g. hard cover near target, not closer than
    me), scored and filtered — the direct ancestor of "pick porc/turret sites by query +
    weights", i.e. our utility planner's site selection.
27. **Tactical Pathfinding on a NavMesh** (Brewer) — tactical routing that considers
    threat/cover, not just distance.
28. **Beyond the Kung-Fu Circle** (Dawe) — flexible melee attack management instead of
    fixed attack radii.
29. **Hierarchical AI for Multiplayer Bots in Killzone 3** (Straatman et al.) — layered
    bot AI (strategic/tactical/individual) for team bots. ★ (v0.3 archon-mode shape).
30. **Neural Networks for Agent Threat Response** (Robbins) — NN to pick threat responses.

## Section 5 — Agent Awareness and Knowledge Representation
31. **Crytek's Target Tracks Perception System** (Welsh) — perception memory: target
    tracks with confidence decay; how much to remember vs forget. ★ (our threat.rs
    sightings + sabotage `seen`).
32. **How to Catch a Ninja** (Miles) — 2D stealth awareness: vision cones, hearing,
    suspicion states.
33. **Asking the Environment Smart Questions** (Zielinski) ★★ — Bulletstorm's
    environmental query system: context objects + object-type/property queries ("enemies
    on navmesh not visible to enemy, some distance from leader, prefer not visible") —
    cheap spatial queries instead of hardcoded logic. Direct model for porc site picking
    and our territory queries.
34. **A Simple and Robust Knowledge Representation System** (Carlisle) ★ — pragmatic KR
    (facts + rules) that stays debuggable.
35. **A Simple and Practical Social Dynamics System** (Carlisle) — lightweight social
    simulation (relationships, gossip).
36. **Breathing Life into Background Characters** (Rez Graham) — ambient background NPC
    behavior so worlds feel alive.
37. **Alibi Generation** (Sunshine-Hill) — NPCs generating plausible excuses when the
    player catches them; player-model deception.

## Section 6 — Racing
38–42. **Racing AI** (Tomlinson, Melder) — architecture overview; track representation
    and driving line; PID vehicle control; "Heat Vision" optimal track positioning; and a
    rubber-banding system for race management. (Low ZKTDAI relevance; rubber-banding is a
    difficulty tool we don't use.)

## Section 7 — Odds and Ends
43. **Character-Rich Social Simulation** (Mateas, McCoy) — social physics for
    believable characters.
44. **Control-Based Architecture for Animal Behavior** (Ramsey) — control-theory framing
    of animal AI.
45. **Introduction to GPGPU for AI** (Bourke, Bednarz) — GPU compute for AI workloads.
46. **Dynamic Soundscapes via an AI Sound Designer** (Franco) — procedural audio reacting
    to game state.
47. **Robust Third-Person Camera** (Martel) — camera collision/occlusion handling.
48. **N-Grams for Player Prediction / Procgen** (Vasquez) — n-gram models for predicting
    player behavior and generating content.

## Most relevant to ZKTDAI (reading order)
9, 10 (utility core) → 33, 26 (spatial queries / position selection = porc + site picking)
→ 13, 12, 29 (multi-unit planning / hierarchy = army taskgroups, archon mode) →
14 (AI LOD = our module cadences) → 11 (reactivity vs deliberation = tick design) →
31, 34 (perception memory / KR = threat.rs + sabotage memory) → 1 (RTS cheating/fog).
