# Movement calculation audit

The supplied JSON covers an optimization and a later review of E:/bugfix/Block-Move. The working project in E:/Block-Move already contains the spatial grids. Its frontage behavior differs. Keep the grid optimization for now. Investigate the two changed outcomes before accepting new reference hashes.

## What changed in the results

I ran tests/perf_frontage.gd on Godot 4.7.2 in three isolated copies. All three used the current test and current supporting scripts. The first used soldiers.gd from the reviewed directory. The third kept current steering, restored the older cross-group candidate scan from edge-run and scanned every live obstacle and reserved position for the grid queries. It retained the intra-group grid. These are fingerprints of history, fights and the result, not exhaustive state comparisons.

| Options | Reviewed solver | Current | Current with scans | Ticks, reviewed → current |
|---|---:|---:|---:|---:|
| Neither | 1974257604 | 1974257604 | 1974257604 | 167 → 167 |
| Maximum frontage | 431045267 | 2717902003 | 2717902003 | 167 → 185 |
| Exposed flanks | 2121545722 | 2121545722 | 2121545722 | 167 → 167 |
| Both | 3796320779 | 3594968885 | 3594968885 | 167 → 185 |

The reviewed solver reproduced all four expected values. The current tree fails two, so the all-pass statement in FRONTAGE-RESULTS.md is historical. The matching scan results argue against a grid error in these cases. They do not establish which gameplay outcome is correct. The differences in soldiers.gd include flank eligibility and cost, contact steering, support centering, wing movement and capture. Compare the first divergent goals and contact assignments against the intended rules before changing either code or expectations. The extra 18 ticks alone add 10.8% more simulation steps.

Current runs took 2.77, 6.07, 3.72 and 6.93 seconds in table order. Both options cost 2.50 times the baseline here. This ratio includes changed movement and turn length. Offers refresh every fourth tick, while eligible wings can move every tick (soldiers.gd, steer). Timing only the reservation sort would miss that work.

## Open ground

I used the 80-unit, 4,800-soldier army in tests/perf_scale.gd with the review's order flags, six files for reform, rewind caching off and counters immediately after _rigid_groups. Each formation counts once per tick. The four fingerprints match the JSON. The army alternates red and blue units at wide spacing.

| Order | Seconds | Ticks | Rigid formation updates | Time per tick |
|---|---:|---:|---:|---:|
| Normal | 0.48 | 44 | 3,520 / 3,520 | 10.9 ms |
| Reform | 4.94 | 62 | 3,568 / 4,960 | 79.6 ms |
| Rush | 15.34 | 32 | 0 / 2,560 | 479.5 ms |
| Both | 17.53 | 50 | 1,301 / 4,000 | 350.6 ms |

Rush was about 32 times slower despite taking fewer ticks. Reform still used rigid movement for 72% of formation updates. An order flag alone cannot predict time spent in the full solver. Measure the actual eligibility decision. The JSON's phase counters accumulate across cases (the reform loop time exceeds the entire reform run). Subtract preceding totals and avoid adding nested timers to their parents. The review's loose-offset case remains a synthetic example that I did not rerun.

## Density and scale

The JSON's _bench_scale_front.gd uses six columns and row modulo two. With 24 units per side, units 12 indices apart on the same team have identical centers and facing. Each side has only 12 distinct starting positions. The 12-unit comparison also uses a different approach distance and layout. This is useful overlap stress data, but it cannot establish a general growth rate.

I repeated tests/perf_contact.gd's battle in separate 1,400-pixel-high bands, increasing map height and translating starting points and destinations together. Frontage options were off. All runs lasted 167 ticks.

| Units | Soldiers | Seconds |
|---:|---:|---:|
| 12 | 576 | 2.97 |
| 24 | 1,152 | 6.12 |
| 48 | 2,304 | 11.94 |

Four times the soldiers took 4.02 times the time at roughly constant local density. A single crowded encounter can behave differently. Keep separate benchmarks for army size, density and initial overlap. The older profile predates the grid change and cannot establish the current percentage spent rebuilding neighbors.

## Remaining risks and diagnostic priorities

1. **Grid memory.** In soldiers.gd, neighbors limits the intra-group flat grid to 2,048 cells before switching methods. The cross-group grid at lines 582–623 allocates columns times rows for every included group before checking pair overlap. Two distant outliers can enlarge both dimensions even with few soldiers. For example, a 1,000 by 1,000 cell extent requires about 4 MB just for integer heads. This is a code risk, not an observed crash. Test dispersed formations with mixed radii and exact cell boundaries, compare ordered neighbor lists against scans, and measure allocation before selecting a fallback.
2. **Long turns.** turn_resolution.gd checks cancellation and exits when nothing progresses and settling is inactive. A mover merely remaining unfinished is insufficient to explain a stall. Dressing consumes setting ticks or movement budget. The existing separation grace period is bounded. The 240-second simulated limit is roughly 7,200 ticks, with no elapsed-time deadline in that loop. No measured run here approached the limit. Log the last progressing mover, remaining budget, settling reason and tick count before diagnosing a stall.
3. **Terrain and orders.** The stock scale test took 0.51 seconds on open ground and 2.33 seconds with 400 buildings. That comparison does not isolate pathfinding from lost rigid eligibility or terrain checks. Charge refresh, missile checks and splinter work need dedicated cases. The melee tests give no reliable upper bound for those systems.
4. **Player-visible delay.** MoveJob.run times worker setup, checkpoint and simulation. The board copy, worker scheduling, publication and client receipt have separate costs. Local playback bypasses network encoding. Remote playback is prepared before the phase commit in server.gd. Compare resolve request, worker start and end, publication and first playback frame on the same turn. A fast rewind in one fixture cannot rule out large histories or network costs elsewhere.

## Verification scope

Single-run headless measurements on this machine, with some concurrent test activity. Use repeated sequential runs for optimization decisions. No actual delayed player turn or multiplayer session was timed. No gameplay source or test expectations were edited in the working project.

test_sim passed 427 checks. soldier_rules, maxfrontcheck, cohesioncheck, envelopcheck, edgecheck and perf_scale exited successfully. perf_frontage failed as detailed above. Godot logged a root certificate store error and test_sim warned of four leaked objects on exit. Neither was investigated as a movement cause.

Local evidence under E:/bugfix includes Review-49300 (current tests and tests/tiles.gd), Review-49300-modes (instrumented tests/perf_scale.gd), Review-49300-scan and Review-49300-reviewed. Each comparison directory contains result.txt.

## First optimization pass after the audit

The behavior reference for this pass is the working project immediately before editing, preserved in E:/bugfix/solver-before-18904. The comparison copy is E:/bugfix/solver-after-18904. Both use the newer frontage rules.

- Build a cross-group grid only when a pair passes the existing bounding-box test. Each queried formation uses a cell width of at least five times the global maximum radius and at least its longest coordinate span divided by 32. That limits the grid to about 39 by 39 cells including padding. The same nine-cell search still covers every possible neighbor. Exact distance tests and sorted soldier indices decide membership and order.
- Fetch the packed slot array once per assignment. The cost calculation, tie ordering and assignment algorithm remain unchanged.
- Delay route hull construction until the first intersecting obstacle bounding box. Runners already had zero pivot samples. They now skip the unused pivot search after all obstacle checks.

### Measured times in seconds

Godot 4.7.2 headless, tests/perf_orders.gd, 80 formations and 4,800 soldiers. The first pair ran before then after. The repeat reversed that order. Some other tests ran concurrently during the repeat. These are individual observations, with no timing threshold in the tests.

| Order | Before | After | Before repeat | After repeat | Ticks in all runs |
|---|---:|---:|---:|---:|---:|
| Normal | 0.439 | 0.439 | 0.480 | 0.461 | 44 |
| Reform | 4.52 | 3.82 | 4.90 | 3.80 | 62 |
| Rush | 14.32 | 12.42 | 15.49 | 12.80 | 32 |
| Both | 16.41 | 14.41 | 17.36 | 15.95 | 50 |

### Behavior checks

Run tests/perf_orders.gd with --headless --path . -s tests/perf_orders.gd. In separate comparison copies, append -- --snapshot to save the four orders-*.bin files. Each matched the pre-edit copy byte for byte for history, fights, result, final positions, local slots, radii and shove. tests/neighborcheck.gd compares ordered cross-group lists and touching flags to a full scan for 60 seeded layouts with dead and skipped groups, exact distance ties, mixed radii and distant outliers.

The comparison copies also contain tests/trace.gd. After each act it recorded positions, local slots, radii, shove, settling and split events. All four traces including final history, fights and results matched byte for byte across 704 ticks. The existing perf_frontage spread and both assertions still fail against the older version. No reference values were replaced.

The 427 simulation checks, contact replay and cancellation, frontage, cohesion, envelopment, edge, pressure, yielding, charge timing, interception, building, reform, fragment, splinter and playback checks passed. The loopback ENet split and reunion test passed for GM, Blue and Red outside the sandbox after sandboxed UDP timed out.

The solo rank demo (--solo --rank-demo --rankcheck) failed before and after. Both runs reported no pushback, encounter and turn progression errors, damage and position failures, then an invalid index at tests/rankcheck.gd line 172. This test cannot certify the rest of that turn. The actual delayed player scenario remains unmeasured.
