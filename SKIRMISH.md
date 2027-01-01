# Skirmish

Select one or more missile blocks. Choose **Fire at will** (V), **Target** (T), **Overwatch** (O) or **Hold fire** (H), then tick **Skirmish**. Give the block an initial route if you want it to deploy first. The standing order takes effect on delivery and stays active until unticked. Skirmish leaves the fire order alone, so a block on Hold fire will evade without seeking shots.

In Target mode a plain click replaces the list. Shift-click enemies to add or remove them and press Esc to finish. Removing the last target selects Hold fire. The original single-target field remains readable by older scenarios. The board draws only targets present in the player's view.

Every missile shot now requires the firing side to see the target at the time the shot is sampled. An ally can spot, but the shooter still needs a legal line of fire. A spotting distance of zero disables fog. This applies to all missile orders, including opening and roof shots. Every missile unit splits one volley across all eligible targets encountered during movement. Each target uses its own closest legal opportunity, even when that falls in the middle of the route. The preferred range setting guides movement. It never forces an earlier shot. The GM reviews these shots together after movement. Ammo, damage, movement restrictions and GM confirmation use the normal shooting system.

## Settings

| Setting | Options and defaults |
| --- | --- |
| Preferred firing range | **Automatic** weighs base organisation and morale damage against useful distance. Short, Medium and Long prefer that enabled band or the nearest enabled alternative. |
| Operating radius | Hold vicinity 2 MU, **Local 8 MU**, Wide 18 MU, Unrestricted. Danger can take a block outside. It tries to return within the radius once safe. |
| Aggression | Cautious, **Balanced**, Aggressive, Reckless use base warning times of 3.8, 2.8, 1.9 and 1.1 seconds. Slow retreat, fatigue and empty ammunition increase caution. Cohesion is unchanged. |

The anchor is the centre when autonomous movement begins. A manual route takes precedence and relocates the anchor when finished. A manual order that consumes all remaining movement leaves no further allowance for Skirmish. Charge, chase, attachment, routing, squares, welded formations, garrisons, bracing, regrouping and established contact take precedence. The planner never issues pursuit orders.

Inspect a selected block for its last decision. Hover over the checkbox to estimate the primary selection's first step from the current view. The hint skips pending orders and manual routes. It cannot predict how other units will move, individual soldier displacement or new sightings. The server chooses the actual route.

## Simulation and limits

* `scripts/simulation/threat_map.gd` builds one observation per side per planning pass, with recent visible motion, speed, terrain, facing, momentum and projected soldier extents. It estimates contact time against every visible enemy that could reach the candidate region. It never uses enemy waypoints or private movement balances. Lost observations are discarded. The component is independent of missile orders.
* `scripts/simulation/skirmish.gd` compares waiting, paid pivots and two distances on 16 bearings, plus return and committed destinations. It checks the swept formation, intermediate danger, exit clearance, friendly positions, terrain time, ammunition, target legality and distance. A lateral move can include a paid final pivot. The normal route planner and soldier solver execute the selected step.
* The planner checks every six ticks (0.2 seconds), on delivery and when becoming eligible. It favours staying or continuing a route. Rising danger or a changed visible set can interrupt a commitment. Decisions use ordered candidates without random sampling. Movement stops under the normal phase rules. A waiting block does not hold the phase open.
* The search is local. Deep concave obstacles, moving crowds and tight turns can defeat it. It may hold when it cannot find a safe swept path. A vacant target area is represented by its centre. Firing opportunities use the normal shot evaluator against known units. The real volley can still be obstructed. Preview and position scoring are estimates, especially around garrisons. The automatic range score uses base band damage and does not predict the GM's ruling.
* The warning times, radius presets and automatic band weights are tuning choices for playtesting. No Harassment order was added.

## Files

| Responsibility | Files under scripts |
| --- | --- |
| Player controls, hints and target lines | main.gd, board.gd, ui/play_orders.gd |
| Authoritative edits, scenario validation and target pruning | server.gd, server/scenario_manager.gd |
| Threat estimates, decisions and swept pivots | simulation/threat_map.gd, simulation/skirmish.gd, simulation/route_planner.gd |
| Temporary routes, courier delivery, rewind and split units | simulation/sim_types.gd, simulation/turn_resolution.gd, simulation/splinters.gd |
| Side spotting and split fire | simulation/visibility.gd, simulation/shooting.gd |

Settings, anchor and status travel in the existing private order stream. Temporary steps and observation history stay in the server movement context and checkpoints. Playback uses recorded positions. Use matching client and server versions. Documentation changes are in README.md and this file.

## Verification on Windows with Godot 4.7.2

Run from the project root with the Godot executable on PATH. The network test needs a fresh empty server. Use separate terminals for the last two commands.

```text
godot --headless -s tests/closestvolley.gd
godot --headless -s tests/skirmishcheck.gd
godot --headless -- --solo --skirmishsolo
godot --headless -s tests/perf_scale.gd
godot --headless -- --server --loopback-only --port=39825 --auto-resolve=false
godot --headless -- --join=127.0.0.1 --port=39825 --name=GM --side=gm --skirmishnet
```

The three new tests passed. The solo UI test selects two blocks, sets all three options, targets multiple enemies, previews movement, advances three turns and disables one block. The network test reconnects as Red and checks both settings and target lists. The simulation test also checks save decoding and role-specific snapshots, courier replacement, delayed edits, hiding, allied spotting, routing, GM interruption, rewind and deterministic replay.

### Battlefield observations

The simulation experiment counts eligible shooter-target report rows, not damage or extra attacks. Contact is the soldier group's final contact flag. Formation error is mean distance from assigned slots in map pixels for the first unit.

| Encounter | Shot rows | Contact | Travel MU | Stamina spent | Mean error px |
| --- | ---: | --- | ---: | ---: | ---: |
| Advancing infantry, stationary control | 1 | Yes | 0 | 0 | 4.35 |
| Same infantry, Skirmish | 1 | No | 4.00 | 0 | <0.01 |
| Fast cavalry charge | 1 | Yes | 0.90 | 0 | 11.50 |
| Crossbow holding a good shot | 1 | No | 0 | 0 | 0 |
| Mounted shooter following retreat | 1 | No | 6.45 | 0 | <0.01 |
| Direct retreat blocked | 1 | No | 4.85 | 0 | 0.51 |
| Building blocking first shot | 1 | No | 4.50 | 0 | <0.01 |
| Rough ground with stamina cost | 1 | No | 2.60 | 1.30 | 0 |
| Empty ammunition | 0 | No | 4.00 | 0 | <0.01 |
| Empty ammunition and low stamina | 0 | No | 2.00 | 0 | 0 |

These are individual deterministic examples. The suite also exercises opposite approaches, a non-designated flank threat, a friendly gap, shared space, corners, map bounds, woods, impassable ground, and a river represented by named rough terrain. BlockMove has no separate river type.

### Performance

Median wall time in milliseconds over three alternating runs of the pre-change backup and final source. All four output hashes matched on every run.

| perf_scale case | Before | After | Hash |
| --- | ---: | ---: | ---: |
| Contact | 3791 | 3835 | 420311191 |
| Rewind | 91.9 | 95.4 | 1486311707 |
| Large | 482 | 506 | 1390337163 |
| Terrain | 2073 | 2187 | 2552240645 |

In a separate 80-unit run, 40 manual retreats took 967 ms over 87 ticks. Skirmish took 1862 ms over 88 ticks with 40 shot rows and the same first-unit travel. A stationary control took 203 ms over six ticks. These times include soldier resolution. The first planner iteration took 5227 ms. Bounding the threat region and committing to improving escapes reduced the work. Timings vary with machine load.

### Regression results

Passed test_sim (432 checks), soldier_rules, playbackcheck, interceptcheck, charge_timing, charge_sweep (204 contacts in 210 cases within the test criteria), cohesioncheck, integritycheck, cavalrycheck, edgecheck, frontagecheck, splintercheck, buildingcheck, engagecheck, deliverycheck, chasecheck, commandercheck, staminacheck, momentumcheck, rulecheck, inputcheck, hudcheck and reviewcheck. Volleycheck, rankcheck, reformcheck, casualtycheck and ordercheck passed with the soldier fixture enabled via `--solo --rank-demo`. The dedicated server sync and pause suites passed on loopback UDP, including reconnecting during a paid mid-movement edit.

Two failures reproduced on the untouched backup. The complete flowcheck run failed two cavalry follow-through assertions, with zero repeat engagements and final position (1089.302, 499.0055). The three-client run-splinternet.ps1 test failed its expected split roster for GM, Blue and Red. Existing assertions were left intact. No Linux runtime or exported builds were tested.
