# BlockMove review verification

The three reviews covered overlapping changes in the working tree. The checks below used Godot 4.7.2 on Windows.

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
