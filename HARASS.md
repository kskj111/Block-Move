# Harass

Select melee cavalry or infantry in Orders mode and right-click a visible enemy. **Harass** uses the saved preference. **Harass â€” Automatic**, **Light strike â€” Ride By**, **Medium strike â€” Flank or rear** and **Heavy strike â€” Breakthrough** issue the order with that preference immediately. A new attack order replaces earlier waypoints and the designated list. Actual movement begins during resolution after command delivery. Later manual waypoints take priority.

**Add to Harassment Targets** and **Remove from Harassment Targets** edit the list. Right-click the friendly unit to change strike preference without replacing targets, or choose **Cancel Harassment**. Infantry use the same menu without Shift.

The **Harass** button in movement orders shows the current strike setting and a check mark when active. Open it to adjust direction, aggression and repeat attacks. **Harass at Will** replaces the list with automatic target selection. Switching it off cancels that mode.

While selected, the unit automatically shows an estimated route. Gold leads to intended contact, orange marks contact and green shows the withdrawal. A gold arrow alone means repositioning. If the unit cannot plan a route, the map shows its status. The preview uses local unit data, available rank positions and shared friendly lane checks. Pending courier orders and manual paths suppress the attack estimate. Moving enemies and obstacles can change the outcome.

- **Automatic** balances risk against useful contact. Ride By clips the edge, Flank or Rear Strike reaches more outer files, and Breakthrough aims through a weak band. Choosing a specific pattern limits the search to it.
- **Any**, **Flank and rear only** and **Rear only** constrain the approach bearing before commitment. A turning target or moving files can change the eventual combat classification.
- **Balanced** is the default. Cautious reserves more space and accepts fewer threats. Aggressive and Reckless accept progressively smaller margins. Cohesion remains a separate soldier setting.
- **Repeat attacks** defaults to enabled. At most one committed pass per movement phase. Disabled consumes the order after a committed attempt, including a miss. Waiting and staging do not consume it.

Manual waypoints take priority. Charge, Chase, Engage and attachment replace harassment. Routing, garrisons, squares, welded groups and incompatible formation work suspend it. A held formation can wait for the next turn. The selected unit report shows the order status.

## Implementation

The server validates new designated enemies, delivers orders through the normal courier path and carries settings and target IDs between turns. The local preview and server planner use the shared Skirmish threat map. The planner considers up to eight nearest visible candidates and projects soldier positions onto possible paths. It samples edge tangents, deeper strikes, internal gaps and alternative approach positions. It estimates terrain travel, wheel costs, observed motion, contact resistance, support and withdrawal clearance. The same-side reservation check compares intended lanes and endpoints in deterministic mover order. It is a local check and can miss moving obstructions.

The planner reviews approaches every nine ticks, holds a committed heading and can attempt one diversion. It supplies ordinary forward waypoints. Checkpoints capture the temporary plan and observations. Carry and pursuit exclude temporary waypoints. The avoidance planner permits approaching the intended enemy. Physical collisions remain active. Voluntary flank wrapping and frontage seeking are suppressed for a committed pass. Harass never sets a Charge target or calls the contact chase.

No damage, retaliation, penetration, integrity recovery or movement credit comes from the planner. Ride By has no separate event. Legacy block handling remains in place. The soldier engine determines participation, initial direction, breakthrough, resistance and melee reports. The GM retains adjudication.

## Countercharge response

Harassment reassesses visible closing movement every three simulation ticks (0.1 seconds), including while turning, staging and approaching a designated target. The previous staging score excluded the target itself from interception risk. A clear exit beyond a stationary opponent could become unsafe before the cavalry reached it. The planner now compares the space between formations with their closing speed. Cautious units react earlier and Reckless units accept a shorter warning.

A threatened unit can abort before reaching contact, or spend remaining movement to get clear if an enemy closes again after a pass. The planner compares lateral breaks, forward turns and backing away. It checks terrain and friendly lanes, accounts for the time spent turning and samples projected separation. A break normally ends the attempt for infantry. Cavalry can turn back once if a flank opens. The persistent order remains for the next phase. An abandoned approach does not consume a non-repeating attack. During actual contact on a committed pass the existing exit remains the priority. A subsequent phase starting in overlap can attempt withdrawal if the unit is able to move.

The planning overlay cannot anticipate an undisclosed countercharge. Visible enemy motion during resolution can supersede that estimate. No cavalry profile, charge rule, speed, turning allowance, stamina, collision or combat calculation changed.

### Turning back after evasion

Cavalry can break diagonally past slower, lightly braced infantry when projected clearance and movement permit. After moving over 1.5 MU from the break point, riders reassess visible targets every three ticks. They need an intact, mobile formation clear of contact. They reject enemies still closing or facing them head-on, briefly project visible motion and price the wheel, approach, resistance and entire exit again. The normal strike preference applies. Even Any requires a flank or rear on the return. Rear only remains stricter. During the wheel the status shows **Swinging back**. If the window closes they can stop or evade again. A second break or a completed pass ends the opportunity.

Run `Godot_v4.7.2-stable_win64_console.exe --headless -s res://tests/harass_return.gd`. The [matched experiment](tests/harass_return.tsv) contains 141 phases per planner. Single-run averages were 46.4 ms before and 50.3 ms after per headless movement phase, including soldiers and excluding reports. Extra contacts also cost simulation time.

| Coustilliers scenario | Trials | Evasive responses | Committed returns | All melee reports before / after | Ended touching before / after |
| --- | ---: | ---: | ---: | ---: | ---: |
| Uninterrupted Charge by Levy Footmen, Levy Spearmen, Guild Pikemen or Light Cavalry | 70 | 62 | 0 | 13 / 13 | 3 / 3 |
| Charge replaced after 0.45 s by a straight move via command delivery | 24 | 20 | 4 | 4 / 8 | 0 / 0 |
| Levy Footmen moving straight through the approach | 24 | 24 | 13 | 0 / 12 | 0 / 0 |
| Reduced movement and rear-only controls | 2 | 2 | 0 | 0 / 0 | 0 / 0 |

An uninterrupted pursuer generally kept facing the riders. No return committed in those trials. Two footmen cases and one cavalry case still caught the riders. Against enemies that continued past, the 17 returns yielded six flank and three rear attacks credited to the riders, six frontal exchanges, one enemy flank attack and one miss. All ended clear of contact without a physical split. The returns totalled 2.513 suggested organisation damage inflicted and 2.278 received. A favourable approach does not guarantee a favourable report. The ordinary engine decides who struck and the GM rules on damage.

Stock shielded Levy Footmen represented levy swordsmen unchanged. Against stationary Levy Spearmen, seven of 18 phases produced reports, all at 2.5 or 3.5 MU and none against a directly facing spear line. Six were mutual front exchanges and one credited the spearmen with a flank hit. The footmen avoided contact in all three spear countercharges. Across these 21 phases they ended clear but traded poorly, with 0.375 suggested organisation damage inflicted and 0.656 received. The same simulation orders already worked in the backup. The change for infantry is direct access to the controls, verified in harasssolo.

In the TSV, report_a is 1 for the harasser, 2 for the enemy and 0 without a report. Contact integrity defaults to zero without a report. Damage uses the suggested ruling. Angles are radians. The planner uses no information from future commands.

### Reproduction and limits

The supplied recording shows Light Cavalry plotting a flank move at 0:00, the Levy Footmen closing while cavalry wheel at about 0:02 and contact around 0:03. The report around 0:09 shows 35 riders and 48 footmen. These tests approximate the engagement using the stock profiles. The stock cavalry have 12 MU versus 14 visible in the recording. The exact save, starting momentum and prior soldier offsets were unavailable.

Run `Godot_v4.7.2-stable_win64_console.exe --headless -s res://tests/harass_counter.gd`. [Matched results](tests/harass_counter.tsv) record 34 movement phases per planner. The first 16 countercharges use generic Light Cavalry and Coustilliers at four distances and two headings. The other 12 use the recorded troop counts at six distances and two headings. Four very close phases track two successive turns at an initial 1.5 MU. Two stationary controls check that the cavalry still attacks.

| Scenario | Ended touching before | Ended touching after |
|---|---:|---:|
| 16 ordinary approaches | 10 | 0 |
| 12 approaches with recorded counts | 4 | 0 |
| 4 very close phases | 3 | 2 |

In the 28 regular approaches the revised cavalry avoided combat altogether. That sacrifices the attack for safety. The two stationary controls both produced melee and withdrew. At 1.5 MU the Coustilliers remained pinned on both turns. None of the results guarantee evasion against faster enemies, blocked terrain or an enemy already in contact. The 28 runs took 3.85 s before and 0.67 s after, including combat and physics. The lower cost largely reflects fewer fights. Tests also cover fog, identical initial plans for unseen orders, one-shot persistence and rewind.

## Coustillier follow-up

The latest tuning changes only the planner in `scripts/simulation/harass.gd`. The earlier test results below remain as a baseline. [Current original-suite results](tests/harass_tuned.tsv) and [matched lane trials](tests/harass_lanes.tsv) record the new measurements. No cavalry profiles, soldier rules, damage, contact timing, collision checks, fragmentation thresholds or movement allowances changed.

The old medium route put 62% of the attacking half-width inside the outermost enemy soldier centre line. That made the outer files fight while the rest of the formation kept advancing. Medium strikes now put 15% inside. Ride By still aims outside that line. Automatic prefers the lower exposure unless the target is pinned or weakened. The planner checks clearance along both friendly routes using the closest points on the segments. It allows tight starts to fan out if the planned centre lines never get closer and the endpoints have room. It can still wait if every route conflicts.

### Matched tests

All attackers used the unmodified Coustillier profile. The 40 single-unit strikes varied target, angle and distance against Ordonnance Archers, Guild Crossbowmen, Ducal Handgunners and Goedendag Militia. The first 24 cases compared offsets. The other 16 checked opposite flanks, oblique approaches and intermediate distances. The 14 paired battles each had two attackers, with automatic or medium orders. Each paired battle contributes two rows.

| Measure | Before | Revised |
|---|---:|---:|
| Solo strikes producing melee | 39/40 | 40/40 |
| Solo strikes clear after melee | 1/40 | 38/40 |
| Solo strikes with a physical split at phase end | 33/40 | 9/40 |
| Mean integrity at peak contact, reported fights | 70.8% | 89.2% |
| Paired formations producing melee | 21/28 | 27/28 |
| Paired formations clear after melee | 5/28 | 26/28 |
| Paired formations with a physical split at phase end | 11/28 | 2/28 |
| Total solo medium simulation time | 4.28 s | 2.67 s |
| Total paired simulation time | 2.31 s | 1.97 s |

The closest friendly soldier gap fell below 0.1 MU in four of twelve initially clear paired battles before tuning and one afterward. The median minimum gap rose from 0.39 to 0.78 MU. Two extra stress cases start with soldier radii already overlapping by 0.162 MU at a two MU spacing. Those cases count toward the withdrawal totals but are excluded from the clearance comparison. There was no new overlap in initially clear cases. No physical separation was forced.

A physical split can be temporary. No short lane trial reached a confirmed split. A distant courier held a second set of phases open for at least six seconds to test the existing three-second confirmation rule. Two of eight solo medium strikes had confirmed splits before tuning and none afterward. Neither version produced a confirmed split in the sixteen paired formations in the extended test.

**Cost of safer passes.** Mean peak riders in direct contact fell from 5.13 to 1.83 per reported solo strike. In the first 24 matched cases the revised medium strike averaged 1.63 direct riders versus 1.33 for Ride By. On the original flank strike against archers, suggested organisation damage fell from 0.409 to 0.106 while integrity rose from 87% to 93% and the riders withdrew. The engaged pike strike now scored a flank contact and escaped, with a temporary split. The existing 48-case suite went from 30 to 34 clean withdrawals, with 37 reports from 38 commitments. The moving target, a low-density shallow pike line and the deliberate failed breakthrough still trapped riders. A shallower Ride By against pikes caused too many misses in exploratory runs and was discarded.

### Reproduction

Run `Godot_v4.7.2-stable_win64_console.exe --headless -s res://tests/harass_lanes.gd` and repeat with `-- settle` appended. The new checks cover contact, withdrawal, splitting, friendly clearances and bounded movement. The reference runs used the same test script against the pre-tuning source. Both new sets passed on the revised planner. The original harasscheck, harasssolo and harassnet passed, along with test_sim, fragmentcheck, cavalrycheck, breakthroughcheck, integritycheck, flankcharge, frontagecheck, skirmishcheck, playbackcheck, chasecheck, engagecheck, deliverycheck and popupcheck.

In the lane TSV, preference 0 is automatic, 1 is Ride By and 2 is medium. The split flag records any physical separation. The confirmed flag requires more than one confirmed component. Peak direct riders counts only attackers at fighting depth one. Peak both counts both sides at peak participation. Initial and minimum edge gaps subtract the soldiers' radii. Paired rows share timing and clearance measurements. This is a deterministic sample on flat ground, with no GM damage applied. Timings include the ordinary simulation and vary with phase duration. The planner uses geometric reservations without predicting future shoves.

## Original implementation evidence

Godot 4.7.2 on Windows. [Per-case measurements](tests/harass_results.tsv) cover 48 Harass cases and eight matched ordinary orders. These are selected deterministic trials, not estimated battlefield probabilities. Each row tracks the first rider. Pattern 0 means no selected pass or a comparison order. Patterns 1, 2 and 3 follow the menu order. Abandoned counts a change away from an approach before commitment. Escaped means a committed attack produced a report and ended without direct soldier contact. It does not certify every rider reached safety. Split indicates a physical fragment at the end. Integrity is measured at peak contact. Contact time counts frames with direct contact. Final contact time measures the uninterrupted ending stretch, a proxy for time pinned. Exit error uses the final planned waypoint.

Damage columns are ordinary GM suggestions for organisation and morale in each direction, using frozen participation and the normal melee calculator. No GM decision is assumed. Stamina and momentum are measured at movement end before combat fatigue. The four-turn repeat test carries positions, rank offsets, momentum and orders without applying GM damage. The scattered case lowers density. The engaged pike case uses a simultaneous friendly charge. The reserves and blocked cases put moving threats near the exit. These are controlled approximations.

| Pattern | Committed | Reports | Clear after contact | Still touching | Misses |
|---|---:|---:|---:|---:|---:|
| Ride By | 31 | 30 | 28 | 2 | 1 |
| Flank or Rear Strike | 5 | 4 | 1 | 3 | 1 |
| Breakthrough | 2 | 2 | 1 | 1 | 0 |

Ten cases did not commit. One approach was abandoned when the enemy turned. Twenty formations ended with physical fragments, including sixteen glancing passes. The four-turn movement test produced one contact per turn. The missed glancing pass caused no damage. A failed light cavalry breakthrough remained in contact for the final 1.23 seconds. A frontal Ducal Lances pass was reported as frontal. A Coustillier flank strike was scored as flank.

| Target | Charge and Chase suggested org out / in | Automatic Harass org out / in | Harass result |
|---|---:|---:|---|
| Ordonnance Archers | 0.875 / 0 | 0.156 / 0 | Clear |
| Guild Crossbowmen | 0.672 / 0 | 0.051 / 0.105 | Clear with split |
| Ducal Handgunners | 1.767 / 0 | 0.214 / 0 | Clear |
| Deep Gewalthut Pikes, generic light cavalry | 3.017 / 2.091 | 0 / 0 | Waited |

Charge and Chase matched on the first turn against stationary targets. Against archers the Coustilliers spent 0.067 seconds touching under Harass versus 0.267 seconds under either comparison order. Integrity was 93% versus 73%. The first automatic planner favoured a central penetration and trapped riders. The final scoring gives light formations less incentive to drive through intact files. No cavalry statistics changed. Poorer results against crossbows, moving targets and pikes show that grazing contact can still trigger frontal retaliation. The medium strike and shared lanes need more tuning. A rider ending clear can still leave stragglers. Use Harass for brief pressure and displacement, especially against isolated shooters, and expect considerably less immediate damage.

Median Harass movement time was 61.55 ms across the 48 cases. The matched archer run took 62.46 ms versus 64.10 ms Charge and 65.39 ms Chase. Twelve simultaneous at-will cavalry against twelve archers took 787 ms over 36 ticks with twelve fights. Idle took 11 ms over six ticks. These timings include physics and exclude setup and GM review. The existing 80-unit Skirmish case took 1.942 s before and 1.947 s after, with identical ticks and shots. Single runs are sensitive to machine load.

## Tests

Run the Godot console executable with `--headless --path . -s res://tests/harasscheck.gd` for simulation, save, fog, preview, delivery, rewind, manual priority, repeated movement, comparisons and benchmark. Run `--headless --path . -- --solo --harasssolo` for group controls. For reconnect use a fresh local dedicated server and join with `--join=127.0.0.1 --port=PORT --side=gm --harassnet` and matching GM credentials. The client disconnects and rejoins as red.

Existing checks run included test_sim (432 passed), pikecheck (365 trials passed), anglecheck, bracecheck, breakthroughcheck, cavalrycheck, charge_sweep (204 contacts in 210 cases), charge_timing, chasecheck, cohesioncheck, commandercheck, cutcheck, deliverycheck, densitypush, depthcheck, engagecheck, engagewedge, envelopcheck, flankcharge, fragmentcheck, frontagecheck, hudcheck, impactcheck, inputcheck, integritycheck, interceptcheck, maxfrontcheck, momentumcheck, momentumloss, ordercheck, pinnedflank, playbackcheck, popupcheck, rankcheck, receptioncheck, reformcheck, reviewcheck, rulecheck, skirmishcheck, skirmishsolo, skirmishnet, soldier_rules, staminacheck and wedgeflank. Use rank-demo for the order, rank and reform fixtures. The infantry popup check now expects eight options and verifies Charge and Chase still lead the menu.

Two suites remain red. The pre-change backup reproduced both flowcheck rider follow-through failures and all five netcheck GM wedge ruling failures with matching positions. The network client passed. The sandbox also blocked the flowcheck marker PNG and emitted certificate-store warnings. Dedicated reconnect checks ran on loopback outside that sandbox. Windows and Linux exports were not built.

## Files

- scripts/simulation/harass.gd, threat_map.gd, skirmish.gd, turn_resolution.gd, charge.gd and soldiers.gd implement planning, shared observations and movement integration.
- scripts/server.gd and scripts/server/scenario_manager.gd handle validation, delivery and persistence.
- scripts/board.gd, scripts/main.gd and scripts/ui/play_orders.gd provide controls, hints, status and test entry points.
- tests/harasscheck.gd, tests/harasssolo.gd, tests/harassnet.gd and tests/harass_results.tsv provide checks and the recorded run.
