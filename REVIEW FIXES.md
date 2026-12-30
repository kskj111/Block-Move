# BlockMove review verification

The three reviews covered overlapping changes in the working tree. The checks below used Godot 4.7.2 on Windows.

## Density and cavalry follow-up

- All 16 scenarios in `tests/cavalrycheck.gd` passed, including the five previously blocked mass 12 charges. The riders retain a mass advantage when momentum runs out. The test checks final clearance using deployed depth and checks the recorded crossing separately from that distance.
- The loopback test passed for GM, Red and Blue. Blue guard split after reconnect, so the GM test client resumed the additional pause. The test compares each side's final playback momentum with its first turn 2 state, before the GM edits Red. The game still waits for a human GM at a split.
- Scenario reload now rebuilds fragment spacing from formation geometry. The observed gap for Blue screen was 25.13 pixels before saving and 16.64 after reload with the old diameter calculation. The round-trip checks now agree.

### Cavalry wedge follow-up

The mounted impact now uses the normal of the wedge flank on the defender's side of the centerline. The game still checks each pair of soldiers for contact and clips movement against individual collision discs. All 16 cavalry scenarios passed. The 12 mass-progression runs showed no inward shoves on contacting spearmen.

The stricter progression test still fails. Against mass 5 spearmen, clearance fell by 0.0030 MU from mass 8.25 to 8.5 and by 0.0956 MU from mass 11 to 12. The previous 8 to 8.25 reversal disappeared. Both mass 8 and 9 still crossed. The trace below records the earlier behavior for comparison.

### Before the wedge change

Run `godot --headless --path . -s tests/massprogression.gd -- --trace` for per-tick strides and the indices of spearmen in contact who receive a shove toward the wedge centerline. Omit `-- --trace` for the summary. The diagnostic subclass observes the solver without changing its outputs.

Against mass 5 spearmen at density 5, the two formations start 10.5 MU apart. Final clearance equals rider advance minus defender retreat minus that initial separation. Each row below compares the heavier run with the lighter one.

| Rider mass change | Change in advance | Extra defender retreat | Change in clearance |
|---|---:|---:|---:|
| 8 to 8.25 | −0.1836 MU | 0.0659 MU | −0.2495 MU |
| 8.25 to 8.5 | −0.0556 MU | 0.0616 MU | −0.1172 MU |
| 11 to 12 | −0.3559 MU | 0.0700 MU | −0.4259 MU |

At tick 33, mass 12 pushes spear index 4 back toward the lane. The mass 11 run has no inward shoves on contacting spearmen. In `Soldiers._press_file`, the direction comes from an individual rider. An outer rider can drive a spearman back in front of the inner files. The solver retains the strongest impulse, then clips movement against other discs. Both runs attempt 14 MU and spend their allowance even when blocked. Contact starts drag at tick 31 and starts it again at tick 43 for mass 12.

Isolated experiments on copies of the project held the rest of the solver constant. Preventing the second slowdown after crossing changed mass 12 clearance from 1.812 to 1.813 MU. Reflecting inward impact directions outward instead raised it to 2.403 MU, above mass 11's 2.237 MU, but reduced mass 8.25 clearance from 1.976 to 1.712 MU. Neither experiment is in the live game. Small stride changes alone can also change which contacts occur. A stronger impulse by itself cannot guarantee a larger final gap.


## Confirmed and fixed

- All seven server terrain mutations and the corresponding GM controls require plotting. A running or paused movement job keeps the terrain it started with. Terrain import tasks are joined at shutdown.
- Building entry validates against the ordering side’s visible units. Hidden defenders and empty roofs produce the same acknowledgement. Actual occupancy is still enforced during movement. Each occupied roof gets its own spotting modifier and elevation.
- Fog playback stores historical roof positions, drops missing observations for that tick and lets later sightings return. The client labels an unnamed soldier’s formation “Enemy” without adding hidden stats to the network payload.
- Rewinds copy mutable mover, shot, hit and soldier data on capture and restore. A commander loses the joined state when its host dies. Cancelling a partial building deployment starts the normal bounded return to formation, even without a remaining route.
- Spectators cannot pause. Team players retain movement and pursuit pauses. Only the GM can interrupt missile and melee rulings or resume play.
- Scenario loading checks numeric and scalar field types, terrain vertices and both rank coordinate arrays. Invalid rank layouts are discarded. Loaded orders use the same waypoint and fire sanitization as network orders. Existing scenario files passed the load checks.
- Terrain import clips roof sampling to the image. It filters hole rings only in polygon clipping output, since uncut imported contours may have either winding.
- The order menu uses the controllable commander and the actual Alter orders item. Network GM field edits wait for the authoritative response, including square dimensions, casualty changes and clamping. This can add a round trip before the edit appears.
- Removed redundant commits when a background calculation takes over. Deleted zones no longer retain their draw caches. Corrected garbled HUD symbols. Windows launchers prefer the local engine. Export filters exclude tools and root executables and archives. Python caches are ignored.

## Rules and findings checked

Mass has a minimum of 1. Acceleration and current momentum have a minimum of 0. All three accept fractions and have no gameplay ceiling. Current momentum remains editable. Overlap calculations retain double precision for mass. Overflow protection keeps momentum representable and reserves floating-point headroom for derived contact forces. There is no mass-based array index.

Runtime reset already advances the generation. The map importer’s caller already awaits completion. Alliance no-op checks precede rewind. Brush ignores line-of-sight blocking and a terrain type transition already applies its defaults in edit order. The sparse enemy roster is pruned against the rank frame before drawing, so the hover name was the reachable missing field. The broader performance and architecture suggestions were not demonstrated correctness defects. No gameplay tuning, history rewrite or release export was performed.

## Verification

- The main simulation suite passed 427 of 427 checks before and after the changes.
- Playback, review, building entry, building import, vegetation, soldier rules, momentum, momentum loss, library, commander, order, casualty, volley, ranks, charge timing, contact slowdown and intercept checks passed. The order, casualty, volley and rank checks require the rank demo.
- Dedicated server tests with a GM and Red passed sync, pause and garrison modes. Use a fresh server for each mode and the same `--netcheck=sync`, `--netcheck=pause` or `--netcheck=garrison` option on both clients. Garrison mode also exercises hovering a sparse enemy during playback.
- The pre-fix backup and final code fail the same 39 flow assertions at 20 fixed FPS. All 12 mass-progression measurements match the backup. Against defense 5, breakthrough first appears at tested mass 11 while the test expects it by 9. See [the prior movement review](MOVEMENT%20REVIEW.md) for existing rule questions. No assertions were weakened.
- Headless sandbox runs reported a Windows root certificate store error. The loopback multiplayer runs outside the sandbox passed. Release packages and interactive visual appearance were not verified.
