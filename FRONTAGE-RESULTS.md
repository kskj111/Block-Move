# BlockMove movement comparison

Godot 4.7.2, Windows, supplied working tree captured before changes versus the revised working tree. The latter includes the spatial grid edits found when work resumed. The backup predates those edits. Results are specific to these fixtures.

## Reproducing the comparison

Run this from the project directory. The optional prefix after the second double dash records four arrays of per-tick positions for the replay. Omit that suffix to run only the checks. Use the supplied playtest.bmsave unchanged.

```powershell
.\Godot_v4.7.2-stable_win64_console.exe --headless --script res://tests/edgecheck.gd -- E:/bugfix/edge-run/replay
```

The march scenario is reconstructed from the plotting frame at 00:50 in the supplied MOV. The save contains the 28-soldier wedge and 40-soldier blue screen. The additional 40-soldier red screen is a copy of the blue type at (510, 160), facing 0.055 radians, ordered to (846, 231). The save's two opposing march orders stay in effect. The comparison runs the solver through the turn without interactive adjudication. Live GM pauses and rulings can lead to different outcomes.

The last five rows use both options. Wide charges a stationary 24-soldier line. Pair adds the wedge as a second charger. Moving sends the target diagonally toward (540, 400) with a final turn. Wall blocks its upper flank. Reform starts with eight soldiers detached past the normal grace period. No combat outcome is asserted.

## Red line only

Each cell reads before → after. Unique counts soldiers ever in sustained direct contact. Peak counts simultaneous direct fighters. Contact sums their depth-one ticks at 30 Hz. Idle is a sampled opportunity estimate, described below. Runtime is wall time for one uninstrumented step_move call per version, excluding setup, validation and recording. The number of ticks can change, and background load affects timings.

| Scenario | Unique | Peak | Contact ticks | Idle | Goal jumps | Sim ticks | Runtime ms |
|---|---:|---:|---:|---:|---:|---:|---:|
| Off | 12 → 12 | 9 → 9 | 4659 → 4659 | 1.8 → 1.8 | 0 → 0 | 807 → 807 | 2193 → 1839 |
| Flanks | 19 → 19 | 11 → 9 | 5433 → 5734 | 2.53 → 2.78 | 1 → 1 | 807 → 807 | 3179 → 2408 |
| Maximum | 24 → 28 | 11 → 16 | 4164 → 8722 | 8.0 → 4.68 | 337 → 55 | 807 → 807 | 1675 → 2308 |
| Both | 26 → 28 | 14 → 19 | 5467 → 8010 | 8.33 → 5.62 | 994 → 33 | 806 → 807 | 2756 → 2945 |
| Wide | 12 → 18 | 10 → 17 | 5050 → 5398 | 3.8 → 3.77 | 166 → 29 | 806 → 806 | 1077 → 1157 |
| Pair | 13 → 17 | 11 → 16 | 2897 → 3876 | 4.64 → 0.96 | 786 → 12 | 606 → 606 | 1081 → 1099 |
| Moving | 13 → 19 | 9 → 10 | 1136 → 1698 | 5.0 → 4.83 | 690 → 42 | 390 → 436 | 548 → 741 |
| Wall | 0 → 11 | 0 → 11 | 0 → 4176 | 0.0 → 2.86 | 0 → 6 | 276 → 806 | 203 → 1646 |
| Reform | 0 → 0 | 0 → 0 | 0 → 0 | 0.0 → 0.0 | 0 → 0 | 202 → 202 | 125 → 173 |

Every 12 ticks with line contact, the independent probe counts red line soldiers outside depth one who have a clear straight route of at most seven radii to a vacant cardinal position by a blue soldier. It checks discs and sampled terrain. It includes soldiers already approaching and can count multiple soldiers for the same vacancy. It misses longer paths, and does not model all eligibility restrictions. A zero without any contact means no sample.

Goal jumps count consecutive overridden goals moving by more than 2.1 soldier radii. This proxy includes transitions between waypoints and holding contact. Old code had no reservation IDs. The last column below separately counts changes of defender soldier or direction on consecutive ticks for a continuously assigned red line soldier. A release followed by a new assignment later is excluded.

## Blue direct contact by facing

Values are soldier-ticks in front / left / right / rear order, counting depth one only. These include contact with either attacker. Contact time can shift away from the rear even when more soldiers fight.

| Scenario | Before | After | New reservation changes |
|---|---|---|---:|
| Off | 2713 / 939 / 2483 / 276 | 2713 / 939 / 2483 / 276 | 0 |
| Flanks | 3014 / 954 / 1288 / 1357 | 5263 / 1407 / 1836 / 1215 | 0 |
| Maximum | 2318 / 1322 / 1831 / 552 | 4670 / 1569 / 3581 / 134 | 12 |
| Both | 1899 / 1371 / 1780 / 1211 | 4475 / 1388 / 3789 / 398 | 5 |
| Wide | 3114 / 6 / 1438 / 0 | 1460 / 2886 / 321 / 475 | 1 |
| Pair | 2401 / 32 / 440 / 0 | 2229 / 126 / 623 / 371 | 2 |
| Moving | 423 / 41 / 839 / 65 | 465 / 23 / 1018 / 233 | 18 |
| Wall | 0 / 0 / 0 / 0 | 2143 / 474 / 1540 / 2 | 0 |
| Reform | 0 / 0 / 0 / 0 | 0 / 0 / 0 / 0 | 0 |

## Interpretation and limits

Both enabled raised peak contact from 14 to 19 and line contact from 5,467 to 8,010 soldier-ticks. Maximum alone had the highest total in this run. Flanks alone improved total contact slightly but reduced peak from 11 to 9 and left more short openings. The disabled march produced identical recorded frames. The blocked charge reached combat only in the revised run, so its higher total runtime includes 530 extra simulation ticks.

The movement probe checked all recorded discs each tick for overlap and impassable terrain, and bounded every non-rigid sweep step by the existing stride, returning speed, shove and substep cap. No overlap or impassable occupancy was observed. The largest excess over the step calculation was below 0.00005 map pixels, within the 0.002 tolerance. Rigid movement still uses the existing formation checks. Repeating each case with and without instrumentation gave identical histories. These checks cover the recorded cases, not every possible map.

The opening search samples four directions per live enemy soldier and tests direct or single-turn approaches. It may miss a complex detour. Initial unit lanes use formation footprints. Only the in-melee allocation uses live discs. The approach is deterministic and greedy. It cannot guarantee an optimal allocation or a flank. Existing separation, collision, movement expenditure, combat and GM decisions still apply.

## Regressions

- Passed frontagecheck, maxfrontcheck, charge_timing, interceptcheck, contactslow, depthcheck, yieldcheck, pressurecheck, momentumloss, soldier_rules, test_sim (427 checks), playbackcheck, fragmentcheck, splintercheck, perf_contact and perf_frontage. Both original flank failures in frontagecheck now pass. All four expected performance fingerprints matched.
- Passed solo Reform, fragment and splinter UI, orders, momentum, review, stamina, commander, casualties, volley and library checks. Real loopback UDP passed synchronization, pause and replot, garrison filtering, and the GM / Blue / Red split and reunion test. The initial sandboxed UDP attempt timed out. The loopback rerun outside the sandbox succeeded.
- Existing failures reproduced on the backup. Cavalrycheck had 10 failures, massprogression failed, rankcheck reported pushback and GM sequencing errors and an invalid index, rulecheck had 4 failures and flowcheck had 39. Standard multiplayer GM had six failures around breakthrough and fight selection, while its client passed. Soldiernet reported momentum errors and timed out waiting for melee during a pause on both builds. These tests remain unresolved. No assertions were weakened.
- No rule changes were made to reconcile those expectations. In particular, whether a breakup pause should precede the melee expected by the older tests, and what mass should guarantee passage, require gameplay guidance before changing those rules.
