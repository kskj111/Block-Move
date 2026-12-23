# Soldier movement and multiplayer review

Reviewed the Dot Move Godot project with Godot 4.7.2 on Windows. The separate Block-Move project was outside this change.

## Findings addressed

| Risk | Change and verification |
| --- | --- |
| Remote turns could resolve with different movement and casualty rules from solo. | Both use the same authoritative solver. A dedicated server, GM, Red and Blue completed a turn. Red's recorded positions matched the GM's before and after pause. |
| Remote menus previously depended on local server memory. | The client composes formation, density and reform orders through the existing order queue. The server checks ownership, locks and adjustment permissions, then resolves movement costs. Tested several edits before an acknowledgement. |
| A weld could disable soldier movement for everyone. | Removed the controls and server commands. Scenario upgrades release existing welds and preserve groups. Tested the supplied original scenario and a synthetic grouped save. |
| A new or reconnecting client could lack individual positions. | Filtered playback carries figures, facing, contact depth and counts. Blue joined during movement. A second test reconnected during paused editing and preserved the spent allowance. |
| Supporting formations could appear in reports despite fog. | Filtered the supporting rows and notes and tagged the fight log with every participant. Verified the GM report remains intact. Saved games now keep log visibility tags. Untagged old entries are withheld from team views under fog. |
| Saving and reloading could reset individual positions. | Save files now include offsets. The loader checks the array sizes and finite coordinates. The multiplayer round trip preserved the complete positions record. |
| Large movement histories could exceed the network decoder limit. | The server budgets the soldier animation against the existing timeline size and reduces visual sampling for oversized turns. Movement, contact and damage still resolve at the normal tick rate. |

## Verification

- The dedicated-server test covered formation orders, density limits, rushing, contact counts, pause and resume, joining mid-turn, GM adjudication, casualties, carryover, save and upload, missile damage scaling, and rollback.
- The separate multiplayer pause test covered player adjustments, reconnect, revised movement and allowance refill.
- The core simulation suite passed 427 checks. Soldier rules, input, recovery and routing, formation orders, reforming, contact, casualties and volley checks passed.
- The original flowcheck and general netcheck GM scripts still contain assumptions about the retired block collision and wedge permission rules. The dedicated soldier tests exercise the replacement behavior. The older scripts were not used as sign-off for this ruleset.

## Remaining limits

The multiplayer runs used separate headless processes on one PC over loopback. Internet latency, sustained large armies, Linux and packaged builds remain untested. The server retains full-resolution simulation history for rewind. Large or long battles can still consume substantial memory and delay playback. Spotting follows the game's movement-segment visibility model. It is not recalculated per soldier on every animation frame.

Use matching Dot Move versions for server and clients. See [the play guide](SOLDIER%20MODE.md) for launch and test commands.
