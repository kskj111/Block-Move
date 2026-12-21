# BlockMove

A simple 2D virtual tabletop for block wargames, built in Godot 4.7.

The download carries the **whole Godot project** in a `source` folder next to the executables — `project.godot`, `main.tscn`, `export_presets.cfg` and every script — so any build can be kept and branched from on its own. Open `source\project.godot` in Godot 4.7, or run `source\run.bat` to launch it from source.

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

During a pause with movement available, right-click your unit and choose **Alter orders**. This spends one adjustment immediately and cancels its future route and fire order. Plot the replacement normally. Edits to that unit are free until the GM resumes. Spent movement, stamina and shots stay spent. Routing units cannot receive orders. After movement ends there is no route to change.

## Loading a multiplayer playtest

Run the same build on the dedicated server and every client. Join as Game Master and use **Map > Load scenario** to choose a local `.bmsave` file (up to 64 MiB). The banner shows how much the server has received. Wait for **Scenario loaded** on the Map tab. Players receive the embedded map automatically and see their own download progress. Let everyone finish downloading before starting the turn.

## Multiplayer updates and reconnects

Update the dedicated server and all clients together. This version changes the network protocol. Existing scenario files use the same format.

The server filters the battlefield for each peer before sending a snapshot or a revision update. Unit edits send changed fields, unchanged terrain stays cached, and movement playback uses lossless compression. Edits to unit and terrain fields made in the same frame are sent together, in order.

After an unexpected disconnect the client tries three times to rejoin. The server retains the player's pause allowance and active editing assignment for up to 60 seconds. Normal role and GM password checks still apply. A successful reconnect gets a fresh battlefield snapshot and reuses the map in memory if the image matches. Deliberately leaving clears the local cache and cancels retries. Check any unconfirmed orders after rejoining. Interrupted uploads must be restarted.

### Network diagnostics

Add `--net-stats` after the Godot argument separator `--` on the server and clients to log ENet traffic per second. Server logs include per-peer revision, filtering and sync times in microseconds, payload sizes and timeline compression. Client logs include order acknowledgement times in milliseconds. Payload sizes exclude RPC headers and transport overhead.

Run `godot --headless --path . -s res://tests/netbench.gd` for a reproducible 200-unit benchmark and round-trip checks. A one-unit move took 454,496 bytes as a full serialized state and 148 bytes as a revision payload. The synthetic 120-sample timeline took 387,280 bytes before compression and 28,552 bytes after. These are sample payloads, not an estimate of internet latency.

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
3. **Movement**: every block moves at once. Enemy blocks that touch stop dead, deadlocked. Blocks with no morale ignore their orders and rout.
4. **Missile fire**: the turn pauses and counts the units that need to shoot. Choose **Resolve all shooting**, or click a gold shooter, Shift-click to add or remove shooters, or drag a box around them. Selected shooters turn cyan. **Resolve selected** opens every shot for those units, including all targets of split fire. Adjust damage and choose **Confirm shooting**, or **Back** to change the selection. Repeat until no shooters remain. All damage lands together and each shooter spends 1 ammo, regardless of target count.
5. **Melee**: movement pauses as soon as a fight starts. Select a red marker to resolve that fight. All simultaneous contacts must be decided before movement resumes. With automatic pauses enabled, press Resume after each decision. A pair fights only once per turn. Shooting at the same instant is resolved first. A moving wedge gets its breakthrough ruling before its melee.
6. **Pursuit**: broken blocks flee, and blocks held up by something now gone finish their moves. New contacts pause pursuit for the same melee decisions.
7. **Recovery**: blocks that took no part in the turn's fighting get a chance to recover. The GM reviews and applies it.
8. A new turn begins: blocks within a supply block's radius refill their ammo, and a supply block refills its own surplus beside a wagon.

## Controls

| Action | How |
| --- | --- |
| Select a block | Left-click it |
| Select several | Drag a box over them, or Shift-click or Ctrl-click to add or remove one. *Select all* picks a whole side |
| Group / ungroup the selection | Ctrl+G. A grouped block is ordered with the rest of its formation, which keeps its shape and stops short together |
| Weld / unweld the selection | Ctrl+L. The blocks must all be touching; the cluster then moves and turns as one body |
| Plot a move | Drag from the block, or from its last ghost. A selected group moves together |
| Move backwards | Hold Shift while dragging |
| Set facing at the last checkpoint | Right-drag (Ctrl snaps to 15 degrees). A group all faces the same way. In a Ctrl+G group, the block you turn is the pivot and the rest swing round it |
| Charge an enemy | Select melee blocks, right-click a visible enemy and choose **Charge enemy unit**. Backspace or Delete cancels the charge. |
| Undo last step / clear move | Backspace / Delete (applies to the whole selection) |
| Target a unit / fire at will / overwatch an area / hold fire | T / V / O / H (every selected missile block) |
| Pick several terrain areas / combine them | In the Terrain tab: Ctrl-click each area, or drag a box over them; Ctrl+M combines them into one (they must all touch) |
| Zoom, pan | Mouse wheel; middle-drag, WASD or arrow keys |
| Fit the map / deselect | F / Esc |

## Game Master tabs

- **Play**: plot orders for either side.
- **Units**: add, duplicate, delete and edit blocks. Shift-click to toggle blocks or drag a box to select several. Drag any selected block to move them together, or right-drag to rotate them as a group. Click a selected block without moving to select it alone. The form edits the active block. A block's *Role* can be Melee, Missile or Supply wagon; a missile block carries ammo, and any block can be ticked as carrying supplies, which gives it a supply radius and a surplus.
- **Terrain**: mark rough, impassable, height, slope and horrible engagement areas as rectangles or freehand shapes, then edit their numbers. Click an area to edit it; **Ctrl-click or drag a box** to pick several, and *Combine areas* (Ctrl+M) merges them into the union of their outlines, keeping the numbers of the one picked first. They must all touch: an area here is a single piece with no holes, so a gap enclosed by the union is filled in, and areas that do not meet cannot be joined. Every area can also block line of sight — from both sides, or from outside, where a block inside it shoots out freely but is seen once it fires — and you can tick either or both. *Erase box* and *Erase freehand* pare existing areas back: a shape that cuts a corner off trims it, and one that cuts right across an area splits it in two, both keeping the area's numbers. An erase dropped entirely inside an area cannot cut a hole in it, so it does nothing — erase from the edge instead. Or press *Load terrain markers* and choose a copy of the map painted in the marker colours — yellow impassable, green rough, blue slope, red horrible, white or magenta height — and the areas are traced out for you, scaled to the map. Any shade of those colours works, and a painted, textured or dithered marker is fine; a transparent background stays empty, and there is no limit on how many areas it makes, so a finely painted marker comes back with its fine shapes. A picture that is not a marker drawing at all (a map, say) will still be read as whatever its colours match, so look at what it found and delete what you do not want — a whole selection of areas can be removed at once with Ctrl-click or a box drag and Delete.
- **Map**: load the map image, set how many movement units (MU) wide it is, how far blocks can see each other, and which sides are **allies** of which; save and load scenarios. The map tab also has **Import terrain (advanced)**, which takes a standard Block Move map — the painted kind, like "map 1" — and reads the terrain out of the art itself: woods and orchards (green canopy) become rough, a wood as one area and a lone tree as a small patch of its own; buildings (roofs, together with their stone walls) become rough; ploughed fields, heath and bare earth (pale warm washes) become rough; rivers and standing water (pale blue) impassable; and loose rock and boulders impassable. Roads, cobbles and open ground are left alone, and it tells a pale cobbled path from a pale field by their shapes, a field being a broad patch and a path a thin thread. It takes about ten seconds on a full-size map, and it is a reading of a painting rather than a survey, so look at what it found and correct what it got wrong: it is best at the big shapes — woodland and water — and worst at telling a small boulder from a speck of bare earth. Either importer sends its areas up to the server in batches, so a map's worth of terrain arrives in one go however many hundreds of areas it makes.

## How the rules are applied

**Movement.** A block has a forward allowance and a backward allowance per turn. Turning spends forward allowance at the block's *turn cost per 90 degrees*. Speeds decide how fast the block covers ground during the movement phase, which decides who gets where first.

**Group moves.** Every selected block is moved by the same offset from where its own route ends, so a formation keeps its shape. If any block cannot make the whole distance (its allowance runs out or terrain slows it), the entire group stops short together. Ctrl+G makes a selection into a standing group: from then on, ordering any one of its blocks orders the whole formation, so a move always keeps the shape it was set up in. Ctrl+G again breaks the group up. The blocks of a formation are bracketed on the map in pale blue. Groups are kept with the game, so they survive saving and loading.

**Pivoting.** Right-dragging a standing group turns it as one piece rather than turning each block on the spot. The block the drag starts on is the pivot: it stays where it is and turns towards the pointer, and every other block swings round it by the same angle and turns with it, so the shape and the spacing are kept. A block the swing carries backwards travels in reverse rather than turning about first, which would cost it most of a turn. If a block cannot make the swing, the whole pivot stops short together, exactly as a group move does, and the pivot block turns only part of the way. A plain multi-selection (no Ctrl+G group) still just turns every block to face the same way.

**Welds.** Ctrl+L welds the selected blocks into a single body, and Ctrl+L again breaks the weld up. The blocks must all be touching when you weld them, so only a connected cluster can be welded; if they are not all touching, nothing happens and the log says why. From then on the weld holds: it is one body until you break it up, however the blocks are later spread about by movement. Dragging *any* one of the blocks takes the whole cluster: a move carries every block by the same offset, keeping the shape, and a right-drag turns the cluster as one rigid body about its own centre, each block swinging to its rotated place and turning with the cluster. Both are limited by movement exactly as a pivot or a group move is, stopping short together. This holds in the Units tab as well, so a weld is one block for editing and for orders alike. A block of the weld that is routing cannot be ordered, so it runs on its own and the rest of the cluster moves without it; the block's details in the side panel say so. Welded blocks are ringed and barred together in violet. A weld and a Ctrl+G group can be used on the same blocks; the group decides how a move is clamped, the weld makes the body rigid.

**Terrain.** A movement penalty of 40% means the block covers 40% less ground for the same allowance, and moves 40% slower. Overlapping areas add up (capped at 90%). A negative penalty works as a bonus, which is handy for roads. Stamina cost is charged per MU moved inside the area, and a height area can charge a one-off climbing cost. Cavalry uses the cavalry columns for movement and damage, and its heavy or light column for stamina.

**Defaults for a new area.** Every one of these is a starting point, set on the Terrain tab and changeable per area. **Rough terrain** (difficult ground) blocks line of sight from outside — it hides what is inside it until that shoots, and a block inside shoots out freely — slows light blocks by 30% and heavy blocks and cavalry by 50%, and gives 1 damage back when defending against blocks still outside it. **Impassable terrain** blocks line of sight from both sides. A **Height** costs 2 stamina to climb onto and gives 2 extra damage when defending against blocks outside it. A **Slope** costs half a stamina per MU moved inside it. **Horrible engagement terrain** takes 1 point off the damage dealt from inside it, and another point when defending against blocks outside it.

**Height, slope and advantage.** A *Height* area is a level of high ground. A *Slope* area is the climb up to a height: it sits half a level below the level you give it, so a block on the slope has the edge over one on low ground, and loses it to one on the height. Both carry a climbing stamina cost — a one-off charge for a Height, a charge per MU moved for a Slope — and both can penalise a block attacking up into them. Missile blocks also shoot further from high ground: **2 MU of extra reach for every level of height they stand on**, so a block on a slope below level 2 reaches 3 MU further. *Advantage when defending* is a bonus on any area: a block standing inside an area with this bonus deals that many extra points of damage, melee or missile, against an enemy standing outside it.

**Turning as a block.** Friendly blocks that are locked together (less than 0.75 MU apart) can swing through one another while they turn on the spot, so a packed line or column can turn as one. Blocks that turned through their neighbours and ended up overlapping are eased apart at the end of the movement phase, and you see them slide into place. Blocks that are not close to a friend still cannot turn through it, and overlaps you placed yourself are left alone.

**Collisions.** Enemy blocks that touch both stop for the rest of the turn. A block that runs into a friend waits behind it and carries on if the way clears, but only while that friend might still move: once the friend in front has finished, or the two are wedged on each other, the block stops rather than grinding against it for the rest of the phase. Nothing moves through impassable terrain or off the map. Allies are allowed a little overlap, a quarter of a MU, while they move, so a tight formation or a turn against a neighbour does not jam; they can never work further in than that, so no block ever passes through another.

**The plotted route** is drawn as a band the width of the block rather than a line, so you can see where the block will actually sit at each stage and what it will have to get past. A backward leg is drawn hollow with a dashed centre.

**Armour.** Missile blocks have a second damage profile for each range band, "vs armour". It is used instead of the normal one against a heavy block from any direction, and against a shielded block when the shot comes from its front (within 45 degrees either side of the way it faces). Shielded is a tick box on any block and is drawn as a pale bar along its front edge. Shots from the side or rear of a shielded light block use the normal profile.

**Starting values.** A new block is 3 x 2 MU with 3 organization, 3 morale and 3 stamina. Infantry moves 7 MU at speed 3 and cavalry 14 MU at speed 6 (changing a block's type switches between them unless you have already changed its movement). Missile ranges are 6, 12 and 18 MU. A missile block also carries 5 ammo, good for five turns of fire, and a supply block starts with a supply radius of 6 MU and 6 surplus.

Melee damage (Org / Morale) starts at 3/1 overwhelming, 2/0 winning, 1/0 neutral, 0.5/0 losing and 0/0 negligible. Missile damage starts at 2/1 short, 2/0 medium and 1/0 long range, and the "vs armour" profile at 1/0.5, 1/0 and 0.5/0. These only apply to newly created blocks.

**Missiles.** Range is measured centre to centre. Short covers 0 up to the short range, medium from there to the medium range, long from there to the long range; a band that is switched off cannot be fired into. Movement pauses at the first legal shot. Each shooter fires once per turn, using its range band and all eligible targets at that instant. Resolve all shooters at that pause before continuing movement. Destroyed blocks disappear and newly routed blocks stop their planned moves. Each band has three damage profiles: the normal one, "vs armour" (heavy blocks from any side, shielded blocks hit from the front) and "vs cavalry" (mounted blocks). Against a mounted block the "vs cavalry" numbers for that band are added to whichever of the other two is used, and can be negative. A front-arc block fires within 45 degrees either side of its facing. Every block blocks line of sight, unless the shooter or the target stands higher than it. Any area can also block line of sight, whatever kind of terrain it is, in either of two ways — or both at once, in which case the stricter one applies: *from both sides*, a solid wall to sight; or *from outside*, where nothing outside can see in or through the area and a block inside it shoots out freely, but a block inside is seen once it is given a fire order. All of this gives way if the shooter or the target stands higher than the area. A missile block reaches 2 MU further for every level of height it stands on. **Shooting up** at a target on higher ground works the other way: the shooter loses 2 MU of reach for every level the target stands above it, so a hill is harder to shoot at than it looks. A block that cannot shoot while moving finishes its move first and then fires at whatever is in range and in sight from where it ended. Overwatch divides the damage evenly between the targets it hit. Fire at will does the same for every target in range and in sight. Fire orders carry over from turn to turn until changed.

**Ammunition and supply.** Every missile block carries **ammo**: it spends 1 point on any turn in which it fires, however many targets it shot at, and at 0 it cannot shoot at all — its fire order stands, so it starts again by itself the moment it is resupplied. The missile review shows each shooter's ammo. A **supply wagon** (its own Role on the Units tab) and any block ticked as *carrying supplies* have a **supply radius** and a **surplus**. At the start of every turn, a block within a supply radius of one of them refills its ammo to full, and a supply block beside a wagon refills its own surplus; every block refilled costs that supplier 1 surplus, whatever it received, and a supplier whose surplus is gone gives nothing more. A selected supply block shows its radius as a green ring on the map, and every refill is written into the log.

**Melee.** A block whose front edge touches an enemy fights it. If both fronts are involved the fight is mutual; front into flank or rear is one-sided. The pop-up reports heavy against light, uneven elevation, and rough or horrible terrain, and shows both blocks' organization, morale and stamina, with how far into the fight each one is. The damage boxes start from the block's own numbers for the chosen result, with terrain damage penalties and bonuses applied to organization only: areas a block stands in count against it, and a height area counts against a block attacking up into it. A block can also carry its own bonus or penalty for each kind of terrain, which adds to whatever the terrain itself does. Every number can be overridden. **Every block in a fight loses 1 stamina on every second turn of fighting**, counting the turns it has fought running: the first turn is free, the second costs a point, the third is free again, and a turn without fighting resets the count. So a long melee wears blocks down.

**Initiative.** Every block carries an initiative figure, set on the Units tab and shown in the side panel and on the resolution sheet. Pending fights glow red. Click a numbered marker or a fighting block to open its sheet. The GM can resolve fights in any order. **Back to fights** keeps the fight pending. **Skip** counts as fighting without dealing damage. Numbers suggest initiative order, quickest first. A fight is ranked by the initiative of the quicker of the two blocks in it, so a quick opponent drags a slow block's fight forward with it. Fights that settle at the same initiative keep the old order, by block number. Initiative changes nothing inside a fight: a mutual fight is still struck both ways at once.

**Damage bleed.** Organization damage beyond what a block has left carries over into its morale, point for point. A block with no organization takes all organization damage as morale damage.

**Breakthroughs.** A wedge does not fight its way through a block; it *breaks through* it, and whether it manages it is the Game Master's call. Each block has a **density** (Units tab), and a block's *weight* is its density — **doubled when it is heavy and the other side is light** — plus what is left of its stamina, organization and morale. A fresh block weighs 12; a fresh heavy block against a light one weighs 15.

When a wedge drives into an enemy block, **the movement stops dead there** and the players see it stop. The map shows the movement exactly as far as it got, so every block sits where it actually is on each screen — which matters when several blocks are moving at once — and the animation carries on from that spot when the ruling comes back rather than starting the move over. The Game Master gets a screen showing both blocks, their weights, and what the breakthrough will cost, and rules:

- **what each side takes** for it, in organization and morale — the same casualty markers apply as anywhere else, and
- **whether the wedge gets through.** Ruled through, it drives clean through the block and out the far side, and the movement resumes, having paid **1 MU for every point the enemy weighed over it** — so a dense, fresh block can bog a wedge right down, and a wedge that runs out of movement partway through is left inside the block and fights it there. Ruled against, the wedge **stays where it stands, inside the block's reach, and fights it that turn**. A wedge **broken** by what it takes on that screen holds the ground it reached — it is not sent back to where it started the move — and is left locked with the block, running for the rear in the pursuit step.

Because the ruling is made mid-movement, a wedge can be stopped at one block, waved through the next, and run out of movement before the third.

**Continuous movement.** Every block keeps a tally of how far it has moved **in one unbroken run**, in MU. It builds up turn after turn and starts again from nothing the turn the block stands still. It is shown in the side panel and on the resolution sheet as *"Moved N MU without stopping"* — the figure you want when a block finally charges home, or when a wedge has been rolling for several turns before it hits something.

**Casualties and magnitude.** A block collects a **casualty marker** each time its organization is broken (reaches 0), each time its morale is broken, and every time it is made to fight while routing. The tally is shown under the block as a row of small slots, and in the side panel. Each block also has a **magnitude**: the number of markers it can take before it is **cut down in size by a quarter** (its width and depth are multiplied by 0.75), after which the tally starts again from nothing and the magnitude falls by one, so the next reduction needs a marker fewer. A block reduced to magnitude 0 is **annihilated** on the spot, as if the Game Master had ticked the unit-annihilated box. The default magnitude is 3, and both figures are editable on the Units tab, so the Game Master can set them per block and put the tally up or down by hand as they judge. Every marker and every reduction is written into the log.

**Quality** is a rating of how good a block's troops are, kept alongside magnitude on the Units tab and shown in the side panel and on the resolution sheet. The default is 3. It is a figure for the Game Master to read and set: no rule reads it yet.

**Rout.** At 0 morale a block is routing. On the next movement phase it ignores its orders, turns, and runs in a straight line directly away from the enemy (nearer enemies count for more) for its full move allowance. It stops at the map edge, at impassable terrain, or against another block, and it does not shoot. The plotting screen shows the path it will take. A routing block cannot be given orders until it recovers some morale.

**Formations.** A block is in *line* by default. The *Formation* box in the Play panel changes the selected block, and the field on the Units tab sets it up beforehand.

- **Square**: the block holds its ground and cannot be given a move, and it fights, and is struck, on every side as a front. A shielded square is armoured all round, and any contact with it is a front-to-front fight. It is drawn as a square, and it takes up a square of ground: a 3 by 2 MU block formed square occupies 3 by 3.
- **Wedge**: the block drives into the block in front of it, the two overlapping, until its point reaches that block's back, and stops there. It fights that block as a normal front-to-front fight. It is drawn as a triangle, its point to the front, a little longer than the block and a little narrower at the back, so you can tell a wedge from a block of the line at a glance. That is its real footprint too: as long as the block is wide, so its point genuinely reaches further forward than a line block's front edge. **Where a wedge fights is settled by the face it drove in through, not by where its point ends up.** A wedge that punches into a block's front goes on fighting the front, front to front, however deep it has driven and even if its point comes out of the block's back; one that takes a block in the flank or the rear keeps that one-sided attack, and gets no free rear strike out of having driven through. A wedge that goes clean through a block and out of the far side — which is what happens when it takes one in the rear with movement to spare — **still fights it on the way past**, so driving through a rear is a one-sided rear attack and not a free pass. The fight appears on the resolution sheet as a breakthrough, the same as a cavalry ride-through.

Both formations take up the ground they are drawn on, so a square will not fit through a gap a line block would, and a wedge's point reaches as far as it looks.

**Rollback turn.** During resolution, the Game Master can restore the board to just before Resolve. The side locks are cleared but the plotted orders are kept for editing.

**Pursuit.** After the fighting, the game runs a movement step before recovery. Blocks that broke this turn (and so are routing) flee at once, and blocks whose orders were cut short, because something was in their way that has since gone, carry on with what they had left, using the movement they had not yet spent. Together this lets a victor pursue a routed enemy in the same turn. Blocks that were already routing when the turn began ran in the normal movement phase and do not run a second time, and a block that has fled once this turn does not flee again. Any new contact made during the pursuit, and any breakthrough by cavalry, is fought in a further melee that turn; pairs that already fought are not repeated. **If that melee leaves the pursuer with movement still to spend, another pursuit step follows it**, so a charge can ride down one block after another and engage again and again until its movement is gone.

**Cavalry breakthrough.** Cavalry rides through routed enemy blocks instead of stopping against them, and fights each one whose front it touches along the way, however far it gets. The fight is added to the resolution sheet as a breakthrough. If a cavalry block ends its move inside a routed block, the routed block is pushed aside if it has room. If it has none, because its friends or anything else are in the way, the cavalry draws back off it instead, unless the cavalry is itself held in contact with another enemy, in which case the two stay as they are. A routed block is never pushed into or through another block. Other blocks are stopped by routed enemies as usual, and nothing rides through friendly blocks.

**Friends in the way.** A routing block is stopped by friendly blocks like any other. It may swing through friends it is packed against while it turns to run, but they still stop it if they lie in its path. A block it cannot get past is shoved a little way as it runs, though, so a block that is only partly hemmed in works itself room to escape over several turns. If it is hemmed in it stays where it is, and anything that reaches it can fight it. Leave your own fleeing blocks room to escape, or use them as a screen.

**Forced to fight.** A block that starts the melee phase routing and is caught in a fight is flagged on the resolution sheet, with how many turns it has already been forced to fight since it broke (none yet, one, two...). The same line goes in the log. A block that rallies starts its tally over.

**Annihilation.** Each fighter on the resolution sheet has an "Unit annihilated?" tick box. If the GM ticks it before pressing Apply (or Skip), the block is removed from the game on the spot, as if ground into paste. Nothing is applied automatically, except that a block reduced to magnitude 0 by its casualties is annihilated of itself; everything else is entirely the GM's call.

**Fog of war.** The Map tab has a *Units can see each other out to* distance, in MU. Left at 0 there is no fog and every player sees the whole map. Set it and each player is shown only their own blocks plus the enemy blocks one of their own can spot: within that distance, and with any area that blocks line of sight hiding what is behind it. A block standing inside a blocking area sees past it. Each area also has a *Vision for blocks inside* figure, in MU: a hilltop adds to the distance its garrison can spot over, a wood takes away from it, and a block can never spot less than nothing. The Game Master always sees everything. Note that the fog hides blocks from the other player's view, but does not stop a block being *ordered* to fire at something it cannot see — police that between you, or leave the fog off.

**Allies.** The four sides need not all be against one another: the Map tab has a tick box for every pair of sides — *Red and Blue are allies*, and so on — and a pair that is ticked are friends. Allies pass and jostle by one another the way one side's blocks do, never shoot or fight each other, do not run from one another when routing, and each side always sees its allies' blocks, fog of war or no fog. Ticking a pair does not change who gives orders: each side still plots and locks its own, and only its own. Every pair left unticked are enemies as usual. Alliances can be changed at any moment — between turns, or in the middle of a game — so sides can band together against a third, or fall out again.

**Recovery.** After melee, every block that took no part in the turn's fighting is listed. A block that fought, was shot at, or fired its own missiles this turn does not recover. The list shows how much organization and morale each block regains (set per block in the Units tab; the default is 1 and 1). The GM can adjust any figure, or set it to 0, before applying. Blocks cannot pass their maximum. A routed block that rests gets its morale back above 0 and rallies.

## Building

Export presets ship for **Windows**, **Windows Server**, **Linux** and **Linux Server**. From the editor use *Project > Export*; from the command line:

```
Godot_v4.7.2-stable_win64_console.exe --headless --path E:\BlockMove --export-release "Windows"
Godot_v4.7.2-stable_win64_console.exe --headless --path E:\BlockMove --export-release "Linux"
```

The Linux builds need the Linux export templates (Godot > *Manage Export Templates*), and the `chmod +x` treatment once, after they are copied to Linux:

```
chmod +x BlockMove BlockMoveServer
```

The server builds carry the `dedicated_server` feature, so they always start headless and go straight into serving.

## Charging a moving enemy

A charge replaces the selected melee blocks' routes for this turn. Each block plots its own path. Squares, routing blocks, welded blocks and non-melee units cannot charge. Use a normal group move to keep a formation together.

The preview uses the enemy's current position. During movement the charger checks the target every 0.2 seconds of simulation time. If the enemy disappears from sight, the charger continues toward the last known position. Drawing a manual route replaces the charge.

The planner compares travel and turning time along routes around terrain corners, allowing for the block's footprint and terrain speed changes. If it finds no clear route when you issue the order, it keeps the previous orders. Other blocks can still stop the charge. Normal movement allowance, stamina, collision and GM combat rules apply.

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
| `scripts/simulation/charge.gd` | Melee target eligibility, route planning and visible target tracking |
| `scripts/simulation/turn_resolution.gd` | Movement and pursuit simulation, checkpoints, interruptions and results |
| `scripts/server/scenario_manager.gd` | Server scenario decoding and upgrades for older saves |
| `scripts/server/state_sync.gd` | Role-specific views, including fog of war and paused orders |
| `scripts/net_sync.gd` | Revision deltas, encoding and decoding |

The client and server check scenario versions separately. `server.gd` owns permissions, phase changes, GM rulings, RPCs and each peer's revision history. It filters views before computing deltas. Units and zones retain their dictionary formats for saves and multiplayer.

## Tests

The rules engine has a headless check of its own:

```
Godot_v4.7.2-stable_win64_console.exe --headless --path E:\BlockMove -s res://tests/test_sim.gd
```

The map importer has a view of its own, which draws what it made of a map — a colour-coded classification of every pixel, and the traced areas over the picture — so its reading can be checked without opening the game:

```
Godot_v4.7.2-stable_win64_console.exe --headless --path E:\BlockMove -s res://tests/devimport.gd -- "C:\maps\map 1.png" "C:\maps\views"
```

The game's development checks run against a server inside the window (`--solo`):

```
Godot_v4.7.2-stable_win64_console.exe --headless --path E:\BlockMove -- --solo --flowcheck
Godot_v4.7.2-stable_win64_console.exe --headless --path E:\BlockMove -- --solo --rulecheck
Godot_v4.7.2-stable_win64_console.exe --headless --path E:\BlockMove -- --solo --inputcheck
```

And the client/server link is checked with three processes — a server, a GM and a player:

```
Godot_v4.7.2-stable_win64_console.exe --headless --path E:\BlockMove -- --server --port=24567 --gm-password=secret --quit-after=120
Godot_v4.7.2-stable_win64_console.exe --headless --path E:\BlockMove -- --join=127.0.0.1 --port=24567 --name=GM --side=gm --gm-password=secret --netcheck=gm
Godot_v4.7.2-stable_win64_console.exe --headless --path E:\BlockMove -- --join=127.0.0.1 --port=24567 --name=Alice --side=red --netcheck=client
```
