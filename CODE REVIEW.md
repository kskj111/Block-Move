# Dot Move Clean review

Use this entire source folder on the host and every client. The map upload RPC and playback format changed. Run the lobby with run.bat and the dedicated server with run-server.bat. The local demo command is in SOLDIER MODE.md. The separate FormationLab, its launcher, the demo wrapper, nested archives, repair files and editor caches remain outside this copy.

## Findings and fixes

| Priority | Finding | Resolution |
| --- | --- | --- |
| High | The server checked movement_paused for sheet edits. A 30-figure group could receive an edit for 120 before a casualty. | Unit edits, additions, duplication, deletion, placement, demo placement and map scale changes require plotting. The live group supplies the casualty count. Reductions cannot gain soldiers or write outside the group's remaining slots. Paid order adjustments still work. |
| High | Replacing a map reset world dimensions to the decoded texture size. This also changed movement scale. | First import on a blank board uses the original image dimensions up to 8192 per side, even if the network texture is reduced. The GM sees a confirmation before replacing artwork on an existing board. Coordinates, terrain, routes and MU scale stay fixed. Images with a different aspect ratio stretch. Start a blank game for a different board. |
| Medium | The old block solver asked permission before a wedge penetrated. | The soldier rules already specify a physical breach and a GM melee report. Removed the unused permission popup and server decision path. Kept block simulation helpers for historical tests. |
| Rules | More flank contact can result in the same suggested damage. | Intentional under the supplied soldier guide. Opening direction determines the combat classification. Per-facing totals inform the GM. No new damage multiplier or balance change. |
| Medium | On resume, the server re-encoded old frames for each peer. | Cut paths and soldier history at the playback offset, retaining an interpolation key and any shots still visible. Reuse encoded packets within the same broadcast and visibility group. Reconnect uses the current offset. Full simulation history remains on the server for rewind. |
| Medium | Older square units could lack square_pitch when editing dimensions. Unit creation also accepted positions outside the board. | Recover spacing from the layout on edit. Reject nonfinite positions and clamp new unit centers to the board. |

## Measurement

Godot 4.7.2 on Windows, one headless server and three loopback clients. In the soldiernet pause fixture the original resumed timelines totaled 287,535 compressed bytes across Red, Blue and GM. A patched run sent 260,577 bytes, about 9.4% less. Pause timing varies. This is one comparison and excludes unrelated state updates.

With --net-stats the resumed simulation step took 1,174,783 microseconds in that run. Filtering and encoding took 5,293 to 11,211 microseconds per audience. Enqueue took 259 to 602 microseconds per peer. Acknowledgment took 56 to 110 ms, including queueing, client processing and the return trip. Simulation dominated this fixture. The 450-unit check exercised file transfer and edits only.

## Verification and limitations

- Core suite passed 427 checks. Soldier rules, frontage, yielding, commander, stamina, ranks, reform, volley, order, momentum, casualty, input and rule checks passed. The wagon fixture now creates the wagon in plotting before testing resupply.
- Run Godot with --headless --path . -- --solo --reviewcheck to check active edits, casualty bounds, rollback, replacement and cancellation, both bundled saves, legacy square editing and source dimensions.
- Multiplayer checks covered authoritative edit rejection, image resizing, filtered playback, pause, replot, reconnect, revision recovery, visibility, casualties, save reload and a 450-unit scenario upload. Red and GM position hashes matched before and after the pause.
- Tests ran headlessly. No WAN, graphical play session, Linux or exported binary verification. The historical flowcheck and general netcheck GM scripts assume the retired block rules and were excluded. The sandbox reported a Windows certificate-store warning and the core simulation test reported four ObjectDB instances at exit on both baseline and patched runs.

## Windows playtest follow-up

The second pass preserves square spacing and prior rank depth across commander role changes. Scenario import now checks board, roster, route, terrain and group structures and decodes embedded artwork before resetting the session. Missing legacy order fields receive defaults. Export builds skip developer test switches. The dedicated server uses its own peer list with engine peer relay disabled. A simultaneous departure packet error seen in the earlier run did not recur in the final test.

The Windows x64 client and matching dedicated server were exported with Godot 4.7.2. The graphical lobby and demo launched on OpenGL. The server console wrapper started and exited successfully. Exported GM and Red clients joined and received state. GM, Red and Blue test clients completed the soldier regression against the exported server, including reconnect, casualties, upload and rollback. The 427 core checks and focused source tests passed. These were local automated checks. Internet play and extended manual play remain untested.
