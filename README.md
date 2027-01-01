# BlockMove

This copy uses soldier collisions in solo and multiplayer. See [the soldier guide](SOLDIER%20MODE.md) for setup, formation controls and tests.

Start the dedicated server with **run-server.bat** and open **run.bat** on each client. Use matching copies of this project.

## Skirmish

Select missile blocks, choose a fire order and tick **Skirmish** in Orders. Hover over the checkbox to preview the first move. Use **Settings** beside it to adjust range, radius and aggression. See [Skirmish](SKIRMISH.md) for targeting, behaviour, tests and limitations.

## Late medieval pike and shot

Open **Pike_and_Shot.bmsave** for Swiss Cantons versus Burgundy, or choose Town Militias, Swiss Cantons or Burgundy in the GM unit picker. See [the playtest guide](PIKE_AND_SHOT.md) for openings, unit roles, measured matchups and scenario generation.

## Salt League vs Thorn March

As GM, choose a faction and unit, then use Add for either side. For a first match, give each side eight blocks (240 soldiers).

| Salt League | Thorn March |
| --- | --- |
| 3 Quay Spears | 2 Hedge Spears |
| 1 Lock Guard | 2 Briar Blades |
| 2 Pavise Crossbows | 2 Ridge Bows |
| 1 Dock Axes | 1 Ford Riders |
| 1 Toll Knights | 1 Thorn Lances |

Give the League a clear lane for its crossbows. Hold the centre with the spears and keep the axes behind a gap for a counterattack. The March can fire on the move. Use its bows to draw the line out, then send the riders wide and the low-cohesion Blades into an exposed end.

Try a central crossing with room to pass on either flank. Give the win to the sole holder at the end of turn eight and call a contested crossing a draw. Swap sides and repeat to test whether the League can consistently deny both flanks. The GM adjudicates the objective.

Use **Manage → Restore playtest armies** to recover missing presets while keeping edited sheets.

## Starting it

Double-click `run.bat`. If Godot is somewhere other than `E:\Cpmods\...`, edit the path at the top of that file.

A game has one **dedicated server** and any number of clients. Everyone — the Game Master included — joins the server with the ordinary game.

- **The server**: on Windows, double-click `BlockMoveServer.console.exe` — the server with its own console window — or run it from a terminal with options: `BlockMoveServer.console.exe --port=24555 --gm-password=secret`. On Linux, run `./BlockMoveServer` the same way. It prints what it is doing and stops with Ctrl+C. It needs **UDP** port 24555 opened if friends are to reach it from outside; on a home router that means a port forward or a mesh VPN. The game itself never touches any router.
- **The Game Master**: join the server from the lobby as *Game Master* and give the password the server was started with.
- **Players**: join the same address, then pick one of the four sides — Red, Blue, Purple or Green — or Spectator.

Press *Start a local game as Game Master* instead and a server runs inside the window, for a game on one PC: the GM can plot for any side and nothing is opened to the network.

## Pausing and adjusting orders

Anyone can press **Pause** during movement or pursuit. The server stops the board at its playback position. Only the GM can **Resume**. By default the game also waits after each combat or recovery decision. The GM can turn off **Pause after each resolution** on the Play tab.

In Play, the GM selects a connected player under **Number of Adjustments**, enters a limit, and presses **Set per turn**. Players start at zero on joining. Each turn refills their allowance. The GM has unlimited adjustments on all sides.

During a pause with movement available, right-click your unit and choose **Alter orders**. This spends one adjustment immediately and plots a cancellation of its future route and fire order. The previous instructions stay active until the cancellation or replacement arrives. Plot the replacement normally. Edits to that unit are free until the GM resumes. Spent movement, stamina and shots stay spent. Routing units cannot receive orders. After movement ends there is no route to change.

## Loading a multiplayer playtest

Run the same build on the dedicated server and every client. Join as Game Master and use **Map > Load scenario** to choose a local `.bmsave` file (up to 64 MiB). The banner shows how much the server has received. Wait for **Scenario loaded** on the Map tab. Players receive the embedded map automatically and see their own download progress. Let everyone finish downloading before starting the turn.

## Multiplayer updates and reconnects

Update the dedicated server and all clients together. This version changes the network protocol. Existing scenario files use the same format.

The server filters the battlefield for each peer before sending a snapshot or a revision update. Unit edits send changed fields, unchanged terrain stays cached, and movement playback uses lossless compression. Edits to unit and terrain fields made in the same frame are sent together, in order.

After an unexpected disconnect the client tries three times to rejoin. The server retains the player's pause allowance and active editing assignment for up to 60 seconds. Normal role and GM password checks still apply. A successful reconnect gets a fresh battlefield snapshot and reuses the map in memory if the image matches. Deliberately leaving clears the local cache and cancels retries. Check any unconfirmed orders after rejoining. Interrupted uploads must be restarted.

### Network diagnostics

Add `--net-stats` after the Godot argument separator `--` on the server and clients to log ENet traffic per second. Server logs include per-peer revision, filtering and sync times in microseconds, payload sizes and timeline compression. Client logs include order acknowledgement times in milliseconds. Payload sizes exclude RPC headers and transport overhead.

Run `godot --headless --path . -s res://tests/netbench.gd` for a reproducible 200-unit benchmark and round-trip checks. With the four route settings, a one-unit move took 479,296 bytes as a full serialized state and 148 bytes as a revision payload. The synthetic 120-sample timeline took 387,280 bytes before compression and 28,552 bytes after. Actual internet latency depends on the connection.

For the two-client network tests below, use `--netcheck=sync` on both clients for field batching, spotting, revision recovery and reconnects. Use `--netcheck=pause` on both for the mid-turn reconnect test. Start each test on a fresh server.

## Running a server

The server is the whole authority: it holds the game state, applies every rule, and sends each player only what they may see. It has no game window and needs no map or scenario files — the Game Master loads those from their own machine and they are sent to the server.

Command line options:

| Option | What it does |
| --- | --- |
| `--server` | run as the dedicated server (a build exported as *Windows Server* or *Linux Server* does this by itself) |
| `--port=24555` | the port to listen on |
| `--gm-password=secret` | what a client needs to claim the Game Master role; without it, the first client to ask gets it |
| `--auto-resolve=false` | do not resolve the turn as soon as every side in play locks; the GM presses *Resolve turn* instead |
| `--scenario=C:\maps\battle.bmsave` | load a scenario at startup |
| `--quit-after=60` | shut down after a while (handy for tests) |

A player whose connection gets no answer is told so after about twelve seconds, rather than being left waiting. If the Game Master drops out, the game waits where it is and the GM can rejoin the server (with the password) to carry on.

The GM can plot orders for any side, so a whole game can also be run from one PC.

## Turn sequence

1. **Plot**: each side plots moves and fire orders. A player only sees their own side's orders.
2. **Lock in**: when every side in play is locked the turn resolves (or the GM presses *Resolve turn*).
3. **Movement** resolves all soldiers simultaneously. Contact can push units back or break through.
4. **Missile fire** pauses the turn after movement. The review shows the distance and time of each selected shot. Choose **Resolve all shooting**, or click a gold shooter, Shift-click to add or remove shooters, or drag a box around them. Selected shooters turn cyan. **Resolve selected** opens every shot for those units, including all targets of split fire. Adjust damage and choose **Confirm shooting**, or **Back** to change the selection. Repeat until no shooters remain. All damage lands together and each shooter spends 1 ammo, regardless of target count.
5. **Melee** follows movement. Select a red marker to review peak engagement counts and resolve the fight.
6. **Pursuit**: blocks held up by something now gone finish their moves. Newly broken units wait for the next movement phase. New contacts pause pursuit for the same melee decisions.
7. **Recovery**: blocks that took no part in the turn's fighting get a chance to recover. The GM reviews and applies it.
8. A new turn begins: blocks within a supply block's radius refill their ammo, and a supply block refills its own surplus beside a wagon.

## Controls

The Play panel sits at the lower left. Click a card to select a unit or Shift-click to add or remove it. Cards show remaining soldiers over the starting strength for the current magnitude. Hover a card for the unit name. Scroll for additional units. **Hide** folds the panel down to its top rail.

For a group, the panel averages organization, morale, stamina and each penalty separately. Movement shows the lowest remaining MU and that unit's allowance. The movement penalty comes from stamina and the damage penalty comes from lost magnitude.

Hover the small open diamond and click a formation. The larger diamond opens **Target**, **Overwatch**, **Fire at will**, **Hold fire**, **Reform** and **Inspect units**. Unavailable actions appear dimmed. Undo step, Clear move, Select all and Group sit below the two penalties.

Right-click one of your units and choose **Inspect**, or choose **Inspect units** from the orders menu. Physical cohesion is the total number in the selected main bodies divided by their combined remaining strength. The table shows front, left, right and rear contact counts and momentum. Expand **Unit details** for the full report. Use **×** to dismiss the panel without losing the selection.

With multiple eligible splinters from the same unit selected, right-click the one they should gather around and choose **Reform**. Right-click again to **Cancel Reform**.

Players can open and close the instructions with **Glossary** at the top right. The GM can toggle **Glossary** inside **Play**. Instructions start hidden.

A half-filled checkbox means the selected units have different settings. **Maintain Formation** starts on for each unit and affects newly plotted moves. Players can adjust their own avoidance settings and cohesion while plotting. Drag a slider or type a value and press Enter. Density starts at 0 and cohesion at 1 on their respective scales. The lowest organization cap in the selection limits a group edit.

| Action | How |
| --- | --- |
| Select a block | Left-click it |
| Select several | Drag a box over them, or Shift-click or Ctrl-click to add or remove one. *Select all* picks a whole side |
| Group / ungroup the selection | Ctrl+G. A grouped block is ordered with the rest of its formation, which shares waypoint offsets |
| Draw a new front rank | Select one unit and Ctrl + right-drag |
| Plot a move | Drag from the block, or from its last ghost. A selected group moves together |
| Move backwards | Hold Shift while dragging |
| Set facing at the last checkpoint | Right-drag (Ctrl snaps to 15 degrees). A group all faces the same way. In a Ctrl+G group, the block you turn is the pivot and the rest swing round it |
| Charge an enemy | Select melee blocks, right-click a visible enemy and choose **Charge enemy unit**. Backspace or Delete cancels the charge. |
| Undo last step / clear move | Backspace / Delete (applies to the whole selection) |
| Target a unit / fire at will / overwatch an area / hold fire | T / V / O / H (every selected missile block) |
| Add or remove individual targets | T, then Shift-click enemies. Esc finishes the selection. |
| Pick several terrain areas / combine them | In the Terrain tab: Ctrl-click each area, or drag a box over them; Ctrl+M combines them into one (they must all touch) |
| Zoom, pan | Mouse wheel; middle-drag, WASD or arrow keys |
| Fit the map / deselect | F / Esc |

Right-click an eligible enemy or building to open the painted order menu. Click an action or use the arrow keys and Enter. Escape, right-click, or clicking outside closes the menu. The three **Placeholdertext** entries under **Charge enemy unit** have no effect. Building entry choices show what happens to the remaining soldiers on a second line.

## Game Master tabs

- **Play** lets you plot orders for either side, change game options and open the **Glossary**.
- **Units**: add, duplicate, delete and edit blocks. Shift-click to toggle blocks or drag a box to select several. Drag any selected block to move them together, or right-drag to rotate them as a group. Click a selected block without moving to select it alone. The form edits the active block. A block's *Role* can be Melee, Missile or Supply wagon; a missile block carries ammo, and any block can be ticked as carrying supplies, which gives it a supply radius and a surplus.
- **Terrain**: mark rough, impassable, height, slope and horrible engagement areas as rectangles or freehand shapes, then edit their numbers. Click an area to edit it; **Ctrl-click or drag a box** to pick several, and *Combine areas* (Ctrl+M) merges them into the union of their outlines, keeping the numbers of the one picked first. They must all touch: an area here is a single piece with no holes, so a gap enclosed by the union is filled in, and areas that do not meet cannot be joined. Every area can also block line of sight — from both sides, or from outside, where a block inside it shoots out freely but is seen once it fires — and you can tick either or both. *Erase box* and *Erase freehand* pare existing areas back: a shape that cuts a corner off trims it, and one that cuts right across an area splits it in two, both keeping the area's numbers. An erase dropped entirely inside an area cannot cut a hole in it, so it does nothing — erase from the edge instead. Or press *Load terrain markers* and choose a copy of the map painted in the marker colours — yellow impassable, green rough, blue slope, red horrible, white or magenta height — and the areas are traced out for you, scaled to the map. Any shade of those colours works, and a painted, textured or dithered marker is fine; a transparent background stays empty, and there is no limit on how many areas it makes, so a finely painted marker comes back with its fine shapes. A picture that is not a marker drawing at all (a map, say) will still be read as whatever its colours match, so look at what it found and delete what you do not want — a whole selection of areas can be removed at once with Ctrl-click or a box drag and Delete.
- **Map** lets the GM load artwork, set the board width in MU, configure spotting and alliances, and save or load scenarios. **Import buildings only** detects editable Building polygons from a painted BlockMove map or a matching isolated buildings layer. **Import terrain (advanced)** runs the same detector and also reads woods, fields, water and rocks. Both work in the background and send zones in batches. Use an original-resolution image with the same crop as the board. Check touching roofs and unusual artwork before playing.

## How the rules are applied

**Standing orders.** Drag beyond this turn’s allowance to plot a longer march. Drag again from the block, ghost or final marker to add another waypoint. The ghost previews one turn of the plotted route and dashes show the rest. The preview assumes immediate receipt and excludes contact. Up to 40 steps can include reverse movement, facing, bracing, density and formation changes. Ctrl+Alt+right-drag appends a new front rank beyond this turn’s reach. Ordinary Ctrl+right-drag can replace an over-budget endpoint. Completed steps drop off automatically. Fire and chase orders persist. A single charge still expires after its turn.

**Command delay.** A new order, edit or cancellation travels from the nearest friendly or allied aura edge to the unit’s centre. Attached commanders use their host’s position. Inside an aura or without an eligible commander, orders arrive immediately. Outside, the gold label shows delivery time. Each message travels 2 MU per simulated second with its own allowance equal to the issuing officer’s Move each turn. For example, with 20 Move and a gap of 26 MU, a message travels 20 MU this turn and arrives 3 seconds into the next. Moving the officer later does not change that trip. An officer with zero Move cannot deliver outside the aura.

The unit follows its received orders until the latest replacement arrives. Editing a pending plan replaces the message in transit. Steps already completed on a shared route are skipped. Delivery preserves spent movement, stamina and shots. Automatic movement, targeting reactions and routing require no message.

**Movement.** A block has a forward allowance and a backward allowance per turn. Turning spends forward allowance at the block's *turn cost per 90 degrees*. Speeds decide how fast the block covers ground during the movement phase, which decides who gets where first.

**Group moves.** Every selected block is moved by the same offset from where its own route ends, so a formation keeps its shape. Each block advances at its own pace and carries its remaining waypoints forward. Different delivery times, terrain and movement allowances can spread the group out. Ctrl+G makes a selection into a standing group: from then on, ordering any one of its blocks orders the whole formation, so their destinations retain the original spacing. Ctrl+G again breaks the group up. The blocks of a formation are bracketed on the map in pale blue. Groups are kept with the game, so they survive saving and loading.

**Pivoting.** Right-dragging a standing group turns it as one piece rather than turning each block on the spot. The block the drag starts on is the pivot: it stays where it is and turns towards the pointer, and every other block swings round it by the same angle and turns with it, so the shape and the spacing are kept. A block the swing carries backwards travels in reverse rather than turning about first, which would cost it most of a turn. If a block cannot make the swing, the whole pivot stops short together, exactly as a group move does, and the pivot block turns only part of the way. A plain multi-selection (no Ctrl+G group) still just turns every block to face the same way.

**Formation orders.** Each switch costs 1 MU. Density changes are free. Lower density spreads soldiers farther apart in both directions while keeping their size fixed. Density 10 uses the listed dimensions. Density 1 triples the spacing and density 0 quadruples it. Changes execute in route order.

**Terrain.** A movement penalty of 40% means the block covers 40% less ground for the same allowance, and moves 40% slower. Overlapping areas add up (capped at 90%). A negative penalty works as a bonus, which is handy for roads. Stamina cost is charged per MU moved inside the area, and a height area can charge a one-off climbing cost. Cavalry uses the cavalry columns for movement and damage, and its heavy or light column for stamina.

**Defaults for a new area.** Every one of these is a starting point, set on the Terrain tab and changeable per area. **Rough terrain** (difficult ground) blocks line of sight from outside — it hides what is inside it until that shoots, and a block inside shoots out freely — slows light blocks by 30% and heavy blocks and cavalry by 50%, and gives 1 damage back when defending against blocks still outside it. **Impassable terrain** blocks line of sight from both sides. A **Height** costs 2 stamina to climb onto and gives 2 extra damage when defending against blocks outside it. A **Slope** costs half a stamina per MU moved inside it. **Horrible engagement terrain** takes 1 point off the damage dealt from inside it, and another point when defending against blocks outside it.

**Height, slope and advantage.** A *Height* area is a level of high ground. A *Slope* area is the climb up to a height: it sits half a level below the level you give it, so a block on the slope has the edge over one on low ground, and loses it to one on the height. Both carry a climbing stamina cost — a one-off charge for a Height, a charge per MU moved for a Slope — and both can penalise a block attacking up into them. Missile blocks also shoot further from high ground: **2 MU of extra reach for every level of height they stand on**, so a block on a slope below level 2 reaches 3 MU further. *Advantage when defending* is a bonus on any area: a block standing inside an area with this bonus deals that many extra points of damage, melee or missile, against an enemy standing outside it.

**Turning as a block.** Friendly blocks that are locked together (less than 0.75 MU apart) can swing through one another while they turn on the spot, so a packed line or column can turn as one. Blocks that turned through their neighbours and ended up overlapping are eased apart at the end of the movement phase, and you see them slide into place. Blocks that are not close to a friend still cannot turn through it, and overlaps you placed yourself are left alone.

**Collisions.** Moving blocks can skim up to 0.5 MU along a friendly or enemy edge. Direct contact with an enemy still stops both blocks. A block that runs into a friend waits while the friend can still move. Nothing moves through impassable terrain or off the map. Forced routs keep their 0.25 MU friendly allowance.

**Ride by.** Cavalry moves 40% slower and covers 40% less ground per movement point while overlapping another block, including friends and routed enemies. The penalty applies once even when multiple blocks overlap. The GM can edit the percentage on each unit. When cavalry clears an enemy edge without fighting that enemy, the defender loses organization equal to **Ride by** (default 1). A pass across the defender's front also costs the rider organization equal to the defender's **Ride by Retaliation** (default 1). Squares face every direction. Each rider can hit each defender once per movement phase. Neither hit spills into morale. Riding down a routed enemy uses the existing overrun rules.

**The plotted route** is drawn as a band the width of the block rather than a line, so you can see where the block will actually sit at each stage and what it will have to get past. A backward leg is drawn hollow with a dashed centre.

**Armour.** Add the signed armour modifier for the current range band against heavy blocks from any direction, shielded blocks within 45 degrees of their front, and shielded squares from any direction. Apply it once even if the target is both heavy and shielded. Existing saved numbers now count as modifiers. For example, 2 base damage with a −1 modifier deals 1.

**Starting values.** A new block is 3 x 2 MU with 3 organization, 3 morale and 3 stamina. Infantry moves 7 MU at speed 3 and cavalry 14 MU at speed 6 (changing a block's type switches between them unless you have already changed its movement). Missile ranges are 6, 12 and 18 MU. A missile block also carries 5 ammo, good for five turns of fire, and a supply block starts with a supply radius of 6 MU and 6 surplus.

Melee damage (Org / Morale) starts at 3/1 overwhelming, 2/0 winning, 1/0 neutral, 0.5/0 losing and 0/0 negligible. Missile damage starts at 2/1 short, 2/0 medium and 1/0 long range, and the armour modifiers at −1/−0.5, −1/0 and −0.5/0. These only apply to newly created blocks.

**Missiles.** All shots require visibility to the firing side, including spotting by allies. When targeting several units, the shooter divides its volley between eligible targets. Range is measured centre to centre. Short covers 0 up to the short range, medium from there to the medium range, long from there to the long range; a band that is switched off cannot be fired into. Every missile block shares one volley across all distinct targets eligible during movement. The game checks the opening positions and each resolved movement tick. For each target it keeps the shortest legal centre-to-centre distance, using the earlier shot in an exact tie. Range band, armour, terrain, density and firing ranks come from that opportunity. A passing shooter can hit one enemy halfway along its route and another at the end. The GM reviews those shots together after movement and before melee. Damage applies simultaneously at confirmation. A shot cannot interrupt movement that has already played. Each band has base damage and two signed modifiers. Add both modifiers for armoured cavalry. Apply the zero floor to each damage channel after adding the applicable modifiers and ground advantage. A front-arc block fires within 45 degrees either side of its facing. Every block blocks line of sight, unless the shooter or the target stands higher than it. Any area can also block line of sight, whatever kind of terrain it is, in either of two ways — or both at once, in which case the stricter one applies: *from both sides*, a solid wall to sight; or *from outside*, where nothing outside can see in or through the area and a block inside it shoots out freely, but a block inside is seen once it is given a fire order. All of this gives way if the shooter or the target stands higher than the area. A missile block reaches 2 MU further for every level of height it stands on. **Shooting up** at a target on higher ground works the other way: the shooter loses 2 MU of reach for every level the target stands above it, so a hill is harder to shoot at than it looks. A block that cannot shoot while moving finishes its move first and then fires at whatever is in range and in sight from where it ended. Overwatch divides the damage evenly between the targets it hit. Fire at will does the same for every target in range and in sight. Fire orders carry over from turn to turn until changed.

**Ammunition and supply.** Every missile block carries **ammo**: it spends 1 point on any turn in which it fires, however many targets it shot at, and at 0 it cannot shoot at all — its fire order stands, so it starts again by itself the moment it is resupplied. The missile review shows each shooter's ammo. A **supply wagon** (its own Role on the Units tab) and any block ticked as *carrying supplies* have a **supply radius** and a **surplus**. At the start of every turn, a block within a supply radius of one of them refills its ammo to full, and a supply block beside a wagon refills its own surplus; every block refilled costs that supplier 1 surplus, whatever it received, and a supplier whose surplus is gone gives nothing more. A selected supply block shows its radius as a green ring on the map, and every refill is written into the log.

**Melee.** Gold rings show direct contact, cyan rings show supporting ranks. The GM resolves damage after movement.

**Initiative.** Every block carries an initiative figure, set on the Units tab and shown in the side panel and on the resolution sheet. Pending fights glow red. Click a numbered marker or a fighting block to open its sheet. The GM can resolve fights in any order. **Back to fights** keeps the fight pending. **Skip** counts as fighting without dealing damage. Numbers suggest initiative order, quickest first. A fight is ranked by the initiative of the quicker of the two blocks in it, so a quick opponent drags a slow block's fight forward with it. Fights that settle at the same initiative keep the old order, by block number. Initiative changes nothing inside a fight: a mutual fight is still struck both ways at once.

**Damage bleed.** Organization damage beyond what a block has left carries over into its morale, point for point. A block with no organization takes all organization damage as morale damage.

**Breakthroughs and pushbacks** follow soldier movement. The GM report shows the outcome and peak contact by facing.

**Continuous movement.** Every block keeps a tally of how far it has moved **in one unbroken run**, in MU. It builds up turn after turn and starts again from nothing the turn the block stands still. It is shown in the side panel and on the resolution sheet as *"Moved N MU without stopping"* — the figure you want when a block finally charges home, or when a wedge has been rolling for several turns before it hits something.

**Casualties and magnitude.** Each marker costs a share of 25% of the troops present at the start of the current magnitude. Each lost magnitude reduces outgoing damage by 25 percentage points.

**Quality** is a rating of how good a block's troops are, kept alongside magnitude on the Units tab and shown in the side panel and on the resolution sheet. The default is 3.

**Base engagement** on the Units tab sets how many fighters deliver full melee damage. Standard cavalry use 14 and infantry 16, irrespective of formation. Five riders therefore deliver 35.7% and two spearmen 12.5% before other modifiers. Use 0 to calculate from the original formation. Older battles with locked counts keep them until the GM changes this setting during plotting.

**Melee suggestions.** Each fighter starts at Neutral. Each point of current magnitude advantage raises its result one category and lowers its opponent’s result one category. Quality does the same for every complete two points of advantage. At equal stamina, quality 4 and magnitude 2 against quality 2 and magnitude 3 gives Neutral on both sides before the impact modifier.

**Brace** is an order in the Play panel. It costs half the unit's full movement allowance for this turn, including stamina adjustments. With 7 MU you can move 3.5 MU and brace, or brace first and spend the remaining 3.5 MU on movement and turns. If you have spent more than half, shorten the route first. For a group, every member must be able to pay its own cost. Backspace undoes the last plotted step.

Brace takes effect when the unit reaches the order. It lasts through the end of the turn. Marching or wheeling suspends the extra resistance. Stopping without an order gives ordinary 50% file support. The default Brace rating is 0.50. A stationary braced unit gets 100% of the nearest supporter's power, then 92.5% from the next. The extra support tapers with depth. Levy Spearmen start at 0.75, Levy Footmen at 0.50 and Levy Bowmen at 0.25. Explicit saved ratings are preserved. At first contact a supported, braced front also reduces the attacker's impact before the GM sees the suggested damage category. The Units tab includes an Anti-cavalry rating for extra protection against mounted charges.

The melee panel shows **Braced** when at least one stationary file used its rear support against this opponent’s frontal push, including a fight already underway. The percentage describes the closest connected supporter. **Brace ready** means the formation had eligible rear support while both sides held still at peak contact. The attacker's column lists the number of local files checked and any impact points cancelled by enemy Brace and Anti-cavalry. The nearest connected file on each side can help receive a frontal charge without adding fighters to the damage calculation. A later Brace can resist pushing without changing the earlier charge.

Stamina is Fresh at full or above, Winded at 75%, Tired at 50%, Exhausted at 25% and Spent at zero. Round partial stamina to the nearest of the three middle states, breaking ties toward the fresher state. A lead of two states gives the fresher fighter one category of advantage. A lead of three or four gives two. The more fatigued fighter receives no stamina penalty. Movement still uses the exact stamina fraction.

Add all shifts before limiting the result to Negligible through Overwhelming. Hover over a result in the melee panel to see the breakdown. The GM can change a result or edit the damage before clicking **Resolve fight**.

### Charge playtest

Load **Charge Playtest.bmsave** and resolve the pre-plotted turn. From top to bottom, compare shock infantry charging stationary heavy cavalry, both units charging, and both units standing in contact. Inspect the three fights before applying damage. The results are suggestions and the GM retains the final say.

**Formation integrity** measures displacement from assigned positions at peak contact. A whole formation can rotate or move backwards without losing integrity. Each soldier loses a quarter of their contribution per soldier diameter of displacement, down to zero. The formation score is the rounded average. Garrison positions and single figures are exempt. Deliberate manoeuvres that pull individuals out of position can also reduce the score.

The condition labels are descriptive. Ordered starts at 90%, Strained at 75%, Disordered at 50% and Disrupted at 25%. Below 25% the formation is Shattered.

**Relative integrity** compares the two scores at the same peak contact for each opponent. Each percentage point of advantage adds 0.5% to outgoing organization and morale damage. Each point of disadvantage subtracts 0.5%. Equal scores give both sides full damage, even if both are Shattered. Integrity leaves the suggested damage category unchanged.

The host multiplies damage after terrain, magnitude, commander and participation adjustments by `1 + (own integrity − enemy integrity) / 200`. At 62% against 75%, the multipliers are 93.5% and 106.5%. Set `integrity_modifier_cap` in the `[combat]` section of `project.godot` to limit the absolute adjustment. The default of 0.5 allows ±50%. Legacy melee retains the old condition penalties instead.

**Impact** uses momentum just before first contact plus the unit's **Charge bonus at impact** on the Units tab. A forward approach toward the enemy counts even with a normal move order. Stationary, retreating and already engaged troops get no impact from stored momentum. Compare both effective impact scores after charge reception. A lead of at least 5, 10 or 20 raises the leading side by 1, 2 or 3 categories respectively. The bonus changes the melee suggestion only. It does not increase physical push.

Generic heavy cavalry start with 5, levy shock infantry 3, light cavalry 2 and levy footmen 1. Other Generic units start with zero. Older sheets and scenarios without a bonus use those exact unit names as defaults. Explicit values, including zero, take precedence.

**Pressure received** counts front contacts once, flank contacts twice and rear contacts three times at peak contact. It is an unnormalized observation for comparing how the troops engaged. Neither pressure nor pushback awards another category shift.

**Rout.** At 0 morale a block is routing. On the next movement phase it ignores its orders, turns, and runs in a straight line directly away from the enemy (nearer enemies count for more) for its full move allowance. It stops at the map edge, at impassable terrain, or against another block, and it does not shoot. The plotting screen shows the path it will take. A routing block cannot be given orders until it recovers some morale.

**Formations.** Plot Line, Square or Wedge in Play. A square holds until it receives an order to leave square.

**Rollback turn.** During resolution, the Game Master can restore the board to just before Resolve. The side locks are cleared but the plotted orders are kept for editing.

**Pursuit.** After fighting, units whose paths have cleared can finish their orders using only their unspent movement. A unit that breaks stops its order immediately. If still routing next turn, it flees when everyone else starts moving. Any new contact made during the pursuit, and any breakthrough by cavalry, is fought in a further melee that turn; pairs that already fought are not repeated. **If that melee leaves the pursuer with movement still to spend, another pursuit step follows it**, so a charge can ride down one block after another and engage again and again until its movement is gone.

**Friends in the way.** A routing block is stopped by friendly blocks like any other. It may swing through friends it is packed against while it turns to run, but they still stop it if they lie in its path. A block it cannot get past is shoved a little way as it runs, though, so a block that is only partly hemmed in works itself room to escape over several turns. If it is hemmed in it stays where it is, and anything that reaches it can fight it. Leave your own fleeing blocks room to escape, or use them as a screen.

**Forced to fight.** A block that starts the melee phase routing and is caught in a fight is flagged on the resolution sheet, with how many turns it has already been forced to fight since it broke (none yet, one, two...). The same line goes in the log. A block that rallies starts its tally over.

**Annihilation.** Each fighter on the resolution sheet has an "Unit annihilated?" tick box. If the GM ticks it before pressing Apply (or Skip), the block is removed from the game on the spot, as if ground into paste. Nothing is applied automatically, except that a block reduced to magnitude 0 by its casualties is annihilated of itself; everything else is entirely the GM's call.

**Fog of war.** The Map tab has a *Units can see each other out to* distance, in MU. Left at 0 there is no fog and every player sees the whole map. Set it and each player is shown only their own blocks plus the enemy blocks one of their own can spot: within that distance, and with any area that blocks line of sight hiding what is behind it. A block standing inside a blocking area sees past it. Each area also has a *Vision for blocks inside* figure, in MU: a hilltop adds to the distance its garrison can spot over, a wood takes away from it, and a block can never spot less than nothing. The Game Master always sees everything. Note that the fog hides blocks from the other player's view, but does not stop a block being *ordered* to fire at something it cannot see — police that between you, or leave the fog off.

**Allies.** The four sides need not all be against one another: the Map tab has a tick box for every pair of sides — *Red and Blue are allies*, and so on — and a pair that is ticked are friends. Allies pass and jostle by one another the way one side's blocks do, never shoot or fight each other, do not run from one another when routing, and each side always sees its allies' blocks, fog of war or no fog. Ticking a pair does not change who gives orders: each side still plots and locks its own, and only its own. Every pair left unticked are enemies as usual. Alliances can be changed at any moment — between turns, or in the middle of a game — so sides can band together against a third, or fall out again.

**Recovery.** After melee, every block that took no part in the turn's fighting is listed. A block that fought, was shot at, or fired its own missiles this turn does not recover. The list shows how much organization and morale each block regains (set per block in the Units tab; the default is 1 and 1). The GM can adjust any figure, or set it to 0, before applying. Blocks cannot pass their maximum. A routed block that rests gets its morale back above 0 and rallies.

## Building

Export presets ship for **Windows**, **Windows Server**, **Linux** and **Linux Server**. From the editor use *Project > Export*; from the command line:

```
Godot_v4.7.2-stable_win64_console.exe --headless --path . --export-release "Windows"
Godot_v4.7.2-stable_win64_console.exe --headless --path . --export-release "Linux"
```

The Linux builds need the Linux export templates (Godot > *Manage Export Templates*), and the `chmod +x` treatment once, after they are copied to Linux:

```
chmod +x BlockMove BlockMoveServer
```

The server builds carry the `dedicated_server` feature, so they always start headless and go straight into serving.

## Route avoidance

In the **Units** tab, select a block and scroll to **Route avoidance**. The GM can set each block's preferences for both plotted moves and charges. New blocks and older scenarios start with only **Avoid Impassable Terrain** checked.

| Setting | What the planner steers around |
| --- | --- |
| Avoid friendly units | Other blocks on your side and allied sides. |
| Avoid Enemy units | Visible enemies except the selected charge target. |
| Avoid Impassable Terrain | Walls and other impassable areas. With this off, a block can plot straight toward a wall but still stops at it. |
| Avoid difficult terrain | Rough and horrible ground, plus areas that slow this block or cost it movement or climbing stamina. A block can leave ground it already occupies. |

You can drag across obstacles or release on a blocked spot. The block plots a detour around checked obstacles. If it cannot reach an intermediate checkpoint, it routes toward the next one. If the final destination is blocked, the board marks it **Blocked** and shows how far the block can safely approach. The order keeps your destination so the block can try again if the way opens during the turn.

Drag past a friendly block and release on the far side. With **Avoid friendly units** on, a unit too close to pivot can first back up if there is space and it can reverse. The ghost shows where this turn ends. A dashed continuation shows the remaining detour to your requested point without granting extra movement.

Automatic bends use normal movement, reverse, turning and stamina costs. Backward legs stay backward. Undo removes a plotted checkpoint together with its automatic bends. Sudden contact can still stop a block. Unchecked options leave normal collision, terrain and combat rules in effect.

## Charging a moving enemy

A charge replaces the selected melee blocks' routes for this turn. Each block plots its own path. Squares, routing blocks and non-melee units cannot charge. Use a normal group move to keep a formation together.

The preview uses the enemy's current position. During movement the charger checks visible motion every 0.2 seconds and aims ahead to intercept. It accounts for turning time, terrain, and remaining movement. If the enemy disappears from sight, the charger keeps its last approach until it can see the target again. After sustained melee contact, a charger can follow its moving target beyond its normal MU allowance until the target stops or leaves sight. Pursuit cannot extend the turn beyond the last unit moving on ordinary MU. Drawing a manual route replaces the charge. Manual attacks and charges can both slow the defender to 20% speed for two seconds on a flank hit or 40% for one second on a rear hit.

**Play options.** Select one unit or a group. Beside **Yield to allied units**, use **Seek exposed flanks** to send free soldiers toward vulnerable sides, or **Seek maximum frontage** to spread rear ranks along the enemy and around its ends. A longer fighting line can leave the front with less support. Both options can be used together and persist across turns.

The planner compares travel and turning time along routes around terrain corners, allowing for the block's footprint and terrain speed changes. If no route is open, the board shows **Charge blocked**. The unit keeps the charge order and waits for a route to open during the turn. Other blocks can still stop the charge. Normal movement allowance, stamina, collision and GM combat rules apply.

## Code organisation

Existing callers can keep using `Defs` and `Sim`. Edit the implementations in the following files and run `tests/test_sim.gd` to exercise the original entry points.

| File | Responsibility |
| --- | --- |
| `scripts/core/image_decoder.gd` | Map image decoding and extension fallback |
| `scripts/core/numbers.gd` | Display precision and finite number checks |
| `scripts/core/scenario_data.gd` | Scenario header checks shared by the client and server |
| `scripts/core/terrain_data.gd` | Zone defaults, labels, legacy sight modes, elevation and terrain columns |
| `scripts/core/unit_data.gd` | Team definitions, unit defaults, branch edits and editor fields |
| `scripts/simulation/geometry.gd` | Formation outlines, footprints, intersections and overlap tests |
| `scripts/simulation/contours.gd` | Polygon comparison, hole detection, merging and clipping |
| `scripts/simulation/sim_types.gd` | Runtime mover, world, movement context and cluster types |
| `scripts/simulation/terrain_effects.gd` | World construction, terrain queries, elevation, defence and impassable areas |
| `scripts/simulation/supply.gd` | Wagon and carrier distribution |
| `scripts/simulation/visibility.gd` | Spotting, concealment and sight blockers |
| `scripts/simulation/shooting.gd` | Range, armour, shot sampling and missile reports |
| `scripts/simulation/melee.gd` | Contact faces, engagement construction and initiative order |
| `scripts/simulation/movement.gd` | Route previews, step calculations, collision, routing, clusters and settling |
| `scripts/simulation/charge.gd` | Melee target eligibility, visible block tracking and charge updates |
| `scripts/simulation/route_planner.gd` | Route search and per-unit obstacle avoidance for manual moves and charges |
| `scripts/simulation/turn_resolution.gd` | Movement and pursuit simulation, checkpoints, interruptions and results |
| `scripts/server/scenario_manager.gd` | Server scenario decoding and upgrades for older saves |
| `scripts/server/state_sync.gd` | Role-specific views, including fog of war and paused orders |
| `scripts/net_sync.gd` | Revision deltas, encoding and decoding |

The client and server check scenario versions separately. `server.gd` owns permissions, phase changes, GM rulings, RPCs and each peer's revision history. It filters views before computing deltas. Units and zones retain their dictionary formats for saves and multiplayer.

## Tests

The rules engine has a headless check of its own:

```
Godot_v4.7.2-stable_win64_console.exe --headless --path . -s res://tests/test_sim.gd
```

The map importer has a view of its own, which draws what it made of a map — a colour-coded classification of every pixel, and the traced areas over the picture — so its reading can be checked without opening the game:

```
Godot_v4.7.2-stable_win64_console.exe --headless --path . -s res://tests/devimport.gd -- "C:\maps\map 1.png" "C:\maps\views"
```

The game's development checks run against a server inside the window (`--solo`):

```
Godot_v4.7.2-stable_win64_console.exe --headless --path . -- --solo --rulecheck
Godot_v4.7.2-stable_win64_console.exe --headless --path . -- --solo --staminacheck
Godot_v4.7.2-stable_win64_console.exe --headless --path . -- --solo --flowcheck
Godot_v4.7.2-stable_win64_console.exe --headless --path . -- --solo --inputcheck
```

Run these on an empty board. Set `BLOCKMOVE_TEST_DIR` to a writable scratch directory for the terrain image. Flow checks use the original block solver for legacy contact pauses, ride-bys and wedge permissions. Live wedges resolve through soldier contact and GM melee rulings.

Run `Godot_v4.7.2-stable_win64_console.exe --headless --path . -s res://tests/playbackcheck.gd` for playback and interrupted building entry. An immediate cancellation starts reforming on resume. If a courier is needed, the deployment continues until the cancellation arrives.

### GM unit templates

During plotting, choose a named unit to edit its template. Add uses the current draft for new blocks. Use Save as... to keep it in the library and confirm replacement if using an existing name. Changing templates or factions discards unsaved edits. Clicking a board unit switches the form to that unit. Select the template again to reload its saved stats.

Older Generic Levy Crossbowmen sheets with positive depth below 0.2 MU load at the minimum depth of 0.2 MU.
