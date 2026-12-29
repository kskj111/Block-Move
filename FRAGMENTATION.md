# Dot Move physical fragmentation

Built against Block-Move commit 0dc3844 on Godot 4.7.2. Use the same source revision on server and clients.

## Play

Select one field unit. The play panel shows Physical Cohesion, fragment count including the main body, main strength, disconnected headcount and Reform status. A thin gold halo marks detached soldiers. Select **Show fragment links** as GM to see the selected unit's connected trees, bounds and destination markers. The overlay computes links locally from visible figures.

Choose **Reform** to replace the route, keep the facing and bring the formation together around the main body. **Cancel Reform** clears it. Plotting a new route also replaces it. Use the normal pause and edit rules to change an order during resolution. Reform uses the remaining movement allowance. A blocked or exhausted unit can end the move incomplete. Issue Reform again next turn if necessary. Normal regrouping runs during simulation time, including when another unit is moving. Garrison and roof-entry placement stay under the existing building rules. Commanders have no independent reform command.

## Splintering

Load playtest.bmsave in Solo and choose **Resolve turn**. The red wedge cuts the blue screen. Around 9.1 simulation seconds the server pauses with Blue Screen A and Blue Screen B. Each keeps its remaining route and movement budget. Choose **Resume** to watch them continue, or right-click a group and choose **Alter orders** first. Changing one order leaves the other alone. Normal player adjustment limits apply.

The server checks disconnected groups every half second during ordered movement. Both bodies must have at least five soldiers and at least 15% of the surviving family. Their centres must remain at least three formation spacings apart for three simulation seconds. The largest body retains the current ID. Up to four independent units can share an origin, including the original. Smaller fragments stay under the ordinary regrouping rules. Commanders, routing units, welded units, garrisons and building entry are excluded. Tune these settings in scripts/simulation/splinters.gd.

Choose **Reform** on one sibling to rally all eligible siblings there. For a partial reunion, select the participants with the rally point last. During a pause, enable **Alter orders** for each participant first. **Cancel Reform** clears the selected reunion orders. Replacing a route also removes that unit's participation. A routing sibling must rally before it can rejoin.

Reunion is checked at the end of ordered movement. A returning soldier must be within 1.4 pitches of a soldier in the rallying unit with no impassable boundary between them. The solver keeps both rosters in their actual positions. Ranks dress during subsequent movement. A blocked group or a group involved in outstanding combat stays independent. Issue Reform again on another turn if needed.

Soldier totals and casualty markers add together. Organisation, morale, stamina, momentum and ammunition per soldier use survivor-weighted averages. The game measures ammunition in volleys per formation. Supply surplus is divided on split and added on reunion. A detached commander is never duplicated. A GM copy has no family membership.

Run the additional Godot checks from the project root.

```
--headless -s tests/splintercheck.gd
--headless -- --solo --splinterui
```

## Mechanics and tuning

The constants at the top of `scripts/simulation/fragments.gd` control the defaults.

| Constant | Default | Meaning |
| --- | ---: | --- |
| SEPARATION | 1.85 | Maximum connected distance in formation spacings |
| RECONNECT | 1.40 | Distance to rejoin across a confirmed split |
| INTERVAL | 0.5 | Simulation seconds between connectivity checks |
| GRACE | 3.0 | Seconds of persistent separation after first observation |
| SEPARATED | 0.25 | Fraction of all survivors required for a separated group |
| ISOLATED | 0.10 | Minimum fraction for an isolated group |
| TOLERANCE | 0.20 | Maximum slot error in pitches for Reform completion |

The solver hashes actual positions by distance and joins neighboring figures. Verified rigid motion preserves connectivity without a rescan. The largest component takes precedence, with overlap used to retain identities and break ties. The selected unit reports 100 times main survivors divided by total survivors once a split is confirmed. Separated groups retain local offsets, isolated groups hold in contact, and stragglers target the nearest confirmed fragment center. Physical movement uses the existing terrain planner and swept discs. A narrow or blocked route can stall. Connectivity itself measures distance, so very thin walls need not break a link. Temporary fragments have no separate orders. Only confirmed splinters become independent units.

## Changed source

- `scripts/simulation/fragments.gd` handles connectivity, identity, timing, classification and destinations.
- `scripts/simulation/soldiers.gd` handles movement, anchoring, Reform, casualties, recording and recovery of physical state.
- `scripts/simulation/formation.gd` keeps the stationary order available in square.
- `scripts/server.gd`, `scripts/server/scenario_manager.gd` and `scripts/server/rank_sync.gd` integrate order validation, casualty edits and optional save data. Saves without physical metadata rebuild from available offsets.
- `scripts/main.gd` and `scripts/board.gd` add controls, status, selected-soldier halos and GM diagnostics.
- `tests/fragmentcheck.gd` and `tests/fragmentui.gd` cover simulation and solo controls.

## Original fragmentation verification

Run Godot 4.7.2 from the project root with each argument list.

```
--headless -s tests/fragmentcheck.gd
--headless -- --solo --fragmentui
--headless -s tests/test_sim.gd
--headless -s tests/perf_scale.gd
```

All 19 fragmentation and 9 UI checks passed, including a wedge splitting a screen and a rush dividing around impassable terrain from intact starting positions. Additional controlled fixtures cover grace, threshold hysteresis, multiple groups, a casualty removing a bridge, blocked returns, routing, completion, save/load and filtered playback. The 80-unit fixture used 1,600 soldiers and took 1.24 s for setup and 105 simulation ticks. The original simulation suite passed 427 checks.

Other passing runs included soldier_rules, reformcheck, rankcheck, casualtycheck, ordercheck, playbackcheck, yieldcheck, charge_timing, librarycheck, volleycheck, commandercheck, buildings, contactslow, depthcheck, momentumloss, pressurecheck, maxfrontcheck, interceptcheck and inputcheck.

| perf_scale case | Original ms | Modified ms |
| --- | ---: | ---: |
| Contact | 1638 | 1847 |
| Rewind | 43 | 36 |
| Large | 325 | 335 |
| Terrain | 1387 | 1562 |

Single runs on the same machine, rounded to milliseconds. All four hashes matched. These are indicative timings, not frame rates.

Known failures on both builds were two frontagecheck assertions, massprogression and 39 flowcheck assertions at fixed 30 FPS. Matching failure counts do not imply identical combat details. Both live loopback attempts timed out joining the dedicated server. The solo server, permission refusal, save round trip and visibility-filtered serialization passed. Connected multiplayer and visual appearance still need in-game verification.

## Multiplayer splinter test

From the project directory in PowerShell, run `.\tests\run-splinternet.ps1`. The default test starts a loopback-only ENet server on UDP 39927, loads playtest.bmsave and joins GM, Red and Blue clients. Use `-Port 39928` to choose a different port. The temporary log directory is printed at startup. The dedicated server shuts down on its own timer.

The clients check the 27/13 split, remaining movement, private orders, Blue's independent replot, melee, cancellation, Reform and identical final soldier offsets. The GM skips damage to make the 40-soldier comparison deterministic.

If local UDP is unavailable, `.\tests\run-splinternet.ps1 -LocalPackets` runs the same processes in a temporary project copy with a file-backed MultiplayerPeerExtension. This exercises the Godot RPC and game logic only. A pass in that mode does not demonstrate ENet connectivity. The game itself always uses ENet.
