# Movement and playback review

Work performed on the working tree at E:/Block-Move with Godot 4.7.2 stable on Windows. The starting tree included uncommitted work. Before editing, all 133 project files outside Git metadata and Godot caches were copied to E:/bugfix/Block-Move-backup-20261227-211131 and verified by file hash.

## How movement now works

- The server uses server/move_job.gd to start ordered movement. Background work owns a private board. Resumed movement and pursuits transfer their context to a worker and rebind live units only after the server joins the job. A generation check discards canceled results. The synchronous path remains available to development checks.
- An alliance change during calculation cancels the outdated job and retries from its starting point. During playback, the server first reconstructs the elapsed movement under the original alliances. It refreshes the relationships and calculates the remaining orders. Pending combat between newly allied units is excluded when building melee reports.
- The soldier tick explicitly orders intent, rigid formations, individual goals, pressure, swept movement, center resolution and capture. The same tick rate, subdivisions, displacement limits, tie order and momentum calculations remain in use. The solver rejects distant groups and cells, caches nearby terrain for different footprint sizes and reuses obstacle offsets across trial directions. Close distance comparisons retain the original double-precision calculation.
- The server caches intermediate checkpoints every nine ticks and thins the cache at 48 entries. Intermediate checkpoints store append-only path lengths. A manual pause restores the nearest earlier checkpoint and simulates the remainder. Very long turns can still have a longer pause.
- server/playback.gd filters tracks, soldier rows and firing events by sight at each simulation sample. A private copy holds poses for sight checks. The client draws and picks using the current visible frame. Run matching client and server versions.
- The network encoder measures actual serialized bytes before compression. It reduces visual sample frequency as needed, retaining the full server history. If necessary it also thins visual paths while retaining endpoints. A payload too large with just endpoints, one soldier frame and all events is logged and skipped.

## Headless performance

Representative wall times in seconds. Hardware load varies. The before column is the median of three runs of the original source using the same scenarios. The after column is a final run with checkpoints enabled. Hashes cover full soldier history, fights and results, or the prefix history for rewind.

| Scenario | Before | After | Matching hash |
| --- | ---: | ---: | ---: |
| 576 soldiers in contact, 167 ticks | 2.341 | 2.193 | 1974257604 |
| Rewind to 4.9 seconds | 2.079 | 0.048 | 1397207375 |
| 4,800 soldiers, open map | 0.512 | 0.365 | 3263965890 |
| 4,800 soldiers, 400 buildings | 3.068 | 1.658 | 3051810469 |

Contact remains the main CPU constraint. The 1.25-second target was not met. Splitting the global subdivision count by formation would affect collision order and needs a separate equivalence study. These numbers exclude rendering, real internet latency and multiplayer sight filtering.

The 48-unit, 30-figure, 2,100-frame repeated-pose replay previously produced 69,770,568 bytes and failed decoding. The revised replay used stride two, occupied 34,885,368 bytes before compression and decoded successfully.

## Reproduction

Run these from the project folder with the bundled console executable.

~~~powershell
$godot = ".\Godot_v4.7.2-stable_win64_console.exe"
foreach ($test in "test_sim","playbackcheck","perf_start","perf_contact","perf_scale","street") {
    & $godot --headless --path . -s "tests/$test.gd"
}
& $godot --headless --path . -- --solo --rank-demo --rankcheck
& $godot --headless --path . --fixed-fps 20 -- --solo --flowcheck
~~~

The playback check exercises real background dispatch, alliance changes, fog in both directions, reconnect cuts, visible shots, size limits, rewind, continuation and rollback. See SOLDIER MODE.md for the three-client soldier test and README.md for dedicated sync and pause tests. Use a writable temporary BLOCKMOVE_TEST_DIR for generated test assets. Inspect output for script errors as well as process exit codes.

## Existing failures and decisions

Five checks failed on the starting project. Their assertions remain enabled. The flow harness now handles an empty engagement list in the initiative check so later tests run.

- flowcheck reported 39 failed assertions on both versions with the same guarded harness. Several cases expect retired wedge permission prompts, immediate formation changes, or block contact before movement finishes. It also reports casualty, stamina, pursuit and routing expectations that need individual review.
- rulecheck reported four failures from a routing unit escaping a friendly blocker and subsequent forced-fight counts.
- frontagecheck expected two flank classifications in two scenarios. It still observed three sustained contacts in the first scenario.
- cavalrycheck reported ten failed expectations about breakthroughs under particular mass, acceleration and alignment combinations.
- massprogression expected breakthrough at mass 9 against defense 5. The existing simulation first reported it at mass 11 among the tested values.

These failures are not a basis for changing damage, pursuit, formation costs, charge behavior or combat thresholds without a rules decision. No game parameters were retuned to satisfy the old tests.

## Follow-up: contact neighbourhood and frontage reservation cost

The per-soldier neighbour search and the frontage edge reservations were allocating and repeating full-list scans during contact. `scripts/simulation/soldiers.gd` now builds small per-formation grids for the cross-formation broadphase and scans only the local obstacle and opening buckets during edge reservation. Neighbour list contents and order, floating-point distance checks, tie-breaking and every steering decision are unchanged, so simulation hashes remain identical.

Headless timings on the same machine, medians of three runs. The before copy is the source tree before this change.

| Benchmark | Before | After | Hash |
| --- | ---: | ---: | --- |
| `tests/perf_frontage.gd` spread | 4.368 s | 3.885 s | 431045267 |
| `tests/perf_frontage.gd` snap | 3.054 s | 3.128 s | 2121545722 |
| `tests/perf_frontage.gd` both | 4.862 s | 4.370 s | 3796320779 |
| 48 formations, 2,304 soldiers, no options | 17.681 s | 15.612 s | 1232636240 |
| 48 formations, 2,304 soldiers, both options | 19.391 s | 17.391 s | 3051237114 |

`tests/perf_frontage.gd` checks the recorded contact hashes for all four option combinations. `test_sim`, `soldier_rules`, `frontagecheck`, `maxfrontcheck`, `contactslow`, `splintercheck`, `fragmentcheck`, `pressurecheck`, `charge_timing`, `perf_start`, `perf_scale` and `playbackcheck` pass. `street` and the scripted `rankcheck` solo flow fail identically on the unmodified source (reserved planning lane and the demo's lost-position check). The very large contact case remains CPU-bound; this change removes repeated full-list work but does not change the physics or add approximate movement.
