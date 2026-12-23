# BlockMove with soldier movement

Open **run.bat** for the BlockMove lobby. Soldier movement is built into both local and multiplayer turns. For the local soldier demo, open a terminal in this folder and run `.\run.bat -- --solo --rank-demo`.

## Multiplayer

1. Run **run-server.bat** on the host. To start with four demo formations, open a terminal in this folder and run **.\run-server.bat --rank-demo**. A blank server accepts scenario uploads from the GM through **Map → Load scenario**.
2. Everyone including the GM opens **run.bat** from this same version. Use the server address and port 24555. The host can join locally at **127.0.0.1**. Choose Game Master, a team, or Spectator.
3. Plot orders and lock in. The server resolves all sides simultaneously. The GM can pause, resume, review shots, resolve fights and roll back a turn.

The server sends soldier playback, facing counts and surviving positions. Clients joining mid-movement start at the current playback time. Team views follow spotting rules. Spectators and the GM see the full board. Extremely long timelines may sample fewer visual frames to fit the transfer limit. Simulation and GM results still use every tick.

Use **Ctrl+G** for group orders. Old saves release welded units on load. New saves preserve individual positions between turns. A change to the formation layout can reset the positions.

## Commanders

In **Units**, add a unit and choose **Role → Commander**. The gold star represents one soldier with 20 MU of movement, zero base damage and 1 each of morale, stamina and organization. Select the star to see its command radius.

In **Play**, select a commander and right-click a unit on the same side. Choose **Attach**. The commander follows the unit using normal movement costs until reaching its center. The order continues next turn if needed. Backspace cancels it before arrival. Each unit can have one commander.

Once attached, the commander moves with the unit. The unit gains the commander's current and maximum morale, stamina and organization once. Select the host to see the radius or edit the command stats in **Units**. If the host is annihilated, the commander reappears at its last position.

| Setting | Default | Effect |
| --- | ---: | --- |
| Command radius | 4 MU | Measured center to center from the commander or host |
| Rally | 1 | Morale recovered each turn |
| Coordination | 1 | Organization recovered each turn |
| Soothe | 1 | Stamina recovered each turn |
| Shock, org and morale | 0 each | Extra damage dealt by the host |
| Hold | 0 | Flat reduction to both damage types received by the host |

At turn end, friendly and allied units in range recover even if they fought. Each stat uses the strongest available bonus and stops at its maximum. Routing commanders and routing hosts stop projecting benefits until they rally. Other commanders can rally them.

Shock and Hold apply to suggested melee and missile damage. Split fire shares Shock across targets. Each target applies its own Hold, down to zero. The GM can override the result. Nearby routs still cause their normal morale loss.

Right-click the host during plotting and choose **Detach commander**. The same menu lets you cancel. At the start of movement the commander steps out behind the host or into a free space beside it. If all adjacent positions are blocked, the commander stays attached. The host follows its plotted orders. The commander can receive separate orders next turn.

Each current stat splits according to the original maximums. For example, a unit with 3 maximum morale and a commander with 1 have 4 together. If they detach with 2 morale left, the unit keeps 1.5 and the commander takes 0.5.

## Stamina and movement

At the start of each movement phase, a unit receives half its base movement plus the other half scaled by its remaining stamina. This affects forward and backward distances and speeds. A unit with 12 MU and a speed of 4 MU/s gets 9 MU at 3 MU/s with half stamina, or 6 MU at 2 MU/s when exhausted.

Terrain stamina costs affect the next movement phase. Pausing and resuming keeps the same pace. Recovery restores movement automatically. The Units editor shows base values and the Play panel shows effective values. Turning and formation changes still cost the same number of MU.

## Charging together

Select melee units, right-click an enemy and choose **Charge enemy unit**. Units on the same side charging that enemy share its frontage. A wide line can take several attackers side by side. Against a narrow line, the wings try to turn in from the flanks. Preview paths show their separate approaches.

Attackers follow the visible target as it moves or turns. During movement they check the frontage every 0.2 seconds and when movement resumes after a ruling. If an ally moves away, routs or is annihilated, an unengaged charger can take its place. A charger without an opening waits. Turning and movement already spent still count. A long flanking route can take more movement than a unit has this turn.

## Yield to allied units

Select the unit that should make way and check **Yield to allied units** in **Play**. This works for a single unit or a group. It starts off and stays as set until you change it, including across turns and saved games.

When an ally approaches, the yielding soldiers step aside to open a path, then close ranks. If both units opt in, the slower one makes way. The setting also allows allies with friendly avoidance enabled to plan through the unit. Enemies still block movement. Charging units can push through routed allies even if they never opted in.

Both formations count as out of ranks during passage. Until they reform they have a quarter of their usual pushing power, lose rank support for pushing and take an extra 1 suggested organization damage if caught in melee. Terrain, other soldiers or a fight can prevent them from making enough room.

## First turn

Click **Resolve turn** in the top right. Both sides already have orders. Watch the wedge meet the screen at the top and the guards press together below. The Play panel counts gold rings for direct fighters and cyan rings for supporting fighters on each facing. Hover over a soldier for its number, facing and fighting rank.

When movement ends, click a red numbered fight. Its GM sheet reports the highest combined number of soldiers engaged between those two units in one tick and the time it happened. The Play panel shows the current positions, so units that have passed through each other can now show zero. Rule on damage or skip each fight. BlockMove returns to plotting after the remaining phases.

To try again, load **Soldier encounters.bmsave** through the Map tab while in soldier mode. To change orders, select a formation in Play, clear its move with Delete, then drag from it. Pause and replot, or roll back the turn, using the ordinary GM controls.

## Plot formation and density

Select one unit in **Play**. Choose Line, Wedge or Square to add a switch at the end of its route. Each switch costs **1 MU**, including leaving square. For example, switching to wedge, moving 9 MU in a straight line and forming square costs 11 MU. Plot an exit from square before adding another march. **Density** changes spacing at the selected point in the route for free. The panel shows the planned sequence and movement left.

Press **Backspace** to undo the last order or **Delete** to clear a preloaded route. Clear charges before plotting these settings. The **Units** tab still changes scenario setup immediately.

Organization limits both density and cohesion. Read down the table and use the first matching row.

| Organization remaining | Maximum for each stat |
| --- | --- |
| Zero | 5 |
| Up to ¼ | 6 |
| Up to ½ | 7 |
| Up to ⅔ | 8 |
| Up to ⅚ | 9 |
| Above ⅚ | 10 |

Lower settings stay unchanged. Damage can lower the effective values during movement. Recovery restores the chosen values as the limit rises.

## Draw a front rank

In Play, select one movable unit. Hold **Ctrl** and drag with the **right mouse button** from one end of the desired front rank to the other. The white dots show where each soldier is aiming. A longer drag puts more soldiers across and makes fewer ranks. The last rank centers any remaining soldiers. Drag left to right to face up, or reverse the drag to face down. The arrow shows the facing at any angle.

Release to plot. Press **Escape** while dragging to cancel or **Backspace** afterward to remove the order. A new order follows earlier waypoints if movement remains. If the route already spends the turn, the new order replaces the exhausted end of the route. Amber marks a limited move. Ordinary right-drag still sets facing.

Choose how to get there before drawing the order. Each waypoint remembers your choice.

- **Reform on arrival** is the default. The unit marches in its existing ranks, turns to the facing you drew at the destination and then deploys into the new slots. A unit that stops short keeps its previous formation. White dots show the new line.
- Check **Break ranks and reform** in Play to send soldiers independently toward the cyan slots. Their base running speed is 1.5 times their marching speed, with individual variation. The movement allowance stays the same. The unit skips the initial wheel and gets no support from rear ranks while dispersed. It has a quarter of its usual pushing power and cannot seek flanks until it reforms.
- During playback, **Broken ranks** marks the vulnerable period. Sustained melee contact during that time adds 1 to suggested organization damage against the exposed unit. The GM can override the damage. An enemy arriving after the soldiers have formed up gets no bonus.

Both orders resolve during the turn. The movement estimate covers the route and turns. Soldiers spend remaining movement time finishing their ranks. Contact, terrain or running out of movement can leave some soldiers out of position. A wedge keeps its shape. The drag sets the approximate width of its base, and the arrow points toward its tip. A square resizes and turns in place. Its center stays put and it cannot rush.

## Try variations

Select a formation on the Units tab. Density 0–10 changes the spacing, collision radius and drive within the chosen footprint. Mass (1–10) and current momentum affect the ability to displace opponents. Actual close ranks behind each soldier also contribute. Try reducing Red point's mass and increasing Blue screen's density.

Use **Soldiers** for 1–120 figures per block. **Ranks** sets the depth of a line or wedge. Zero chooses the depth from proportions. The wedge fills from its narrow tip toward its broad base.

**Square** keeps the existing soldier size and forms two outward-facing ranks on each edge. Units with fewer than eight soldiers spread the available men among the four sides. While in square, Ranks sets the side length in soldier spacings. Zero chooses the smallest square that fits. Editing width or depth resizes both edges together. Ctrl + right-drag plots the same change for turn resolution. Switch back to Line or Wedge to move again.

### Acceleration and momentum

Set **Acceleration / MU** from 0 to 10 on the Units tab. New units default to 1 and start with zero momentum. The **Mom.** column in Play shows momentum during playback. Each MU of actual movement adds the acceleration setting, up to 10 momentum. Partial distances count. An acceleration of 2 over 2.5 MU builds 5 momentum. Rotation, changing shape in place and being pushed do not earn momentum.

Momentum carries over on moving turns. Each complete turn without movement halves it, including turns spent reforming in place. Values under 0.05 after decay reset to zero. A pause or a missile interruption does not count as a stationary turn. Old saves convert the previous fixed momentum rating to acceleration by dividing by 10 and start at rest. New saves preserve both values.

**Fighting ranks** sets how many ranks can participate, from 1 to 120. The default is 2. Rank 1 is in sustained contact with an enemy. Rank 2 touches a rank 1 ally, rank 3 touches a rank 2 ally, and so on. A gap breaks the chain. Each soldier counts once at the shortest qualifying distance. The allowance belongs to the supporting soldier’s unit, so another allied formation can support a fight without creating a separate GM ruling. The count changes the facing totals and peak report. Damage and push strength still use their existing rules.

Both sides can **Seek exposed flanks**. Lower cohesion lets more soldiers leave formation and reach farther once a fight starts. Cohesion 10 prevents voluntary pursuit. The setting does not prevent physical displacement.

## Casualties and magnitude

When damage breaks a unit, every friendly or allied unit within 4 MU, measured center to center, loses 25% of the routing unit’s maximum morale. An 8-morale unit deals 2 morale damage. If that breaks a 2-morale unit, it spreads another 0.5 from its own position. Losses stack. A unit already routing must rally before it can spread another rout.

Losing all organization, losing all morale and being forced to fight while routing still give casualty markers. A marker now removes a share of the soldiers. At magnitude 2 a 40-man unit loses 5 per marker. At magnitude 6 a 120-man unit also loses 5 per marker.

Each marker costs 25% divided by the current magnitude, based on the headcount when that magnitude began. The game rounds the cumulative loss to the nearest whole soldier. A small unit can take a marker without losing a whole soldier yet. A surviving unit keeps at least one man. When the marker count reaches the magnitude, the count rolls over and magnitude drops by one. There is no second size cut. At zero magnitude the unit is annihilated.

Each magnitude lost reduces outgoing organization and morale damage by 25 percentage points. Remaining damage goes from 100% to 75%, 50%, 25% and finally 0%. The reduction multiplies the shooting percentage and applies to the suggested melee damage. The GM can still override the final numbers. The Play panel shows headcount, markers, magnitude lost and remaining damage.

To experiment in the Units tab during plotting, set **Soldiers** and **Magnitude**, then increase **Casualty markers**. Crossing a threshold applies the loss immediately, including annihilation on the last magnitude. Reducing the marker count corrects losses within the current magnitude. Changing magnitude starts a new baseline with the current survivors and clears the penalty and marker count.

## Missile troops

Choose **Missile** as the unit’s role. **Shooting ranks** defaults to 2 and is independent of melee fighting ranks. Count from the front of the current formation. **Half damage for back ranks** starts unchecked. Check it to let the next equal number of ranks fire at half strength. For example, with two shooting ranks, ranks 1 and 2 fire at full strength, ranks 3 and 4 at half strength, and rank 5 onward sit out.

The Play panel and shooting review show full, half and idle soldier counts. The damage percentage is (full shooters + half shooters × 0.5) divided by all surviving soldiers, multiplied by remaining damage after magnitude losses. Four equal ranks with two shooting ranks therefore deal 50% with the box off or 75% with it on. Partial ranks and wedges use their actual headcounts.

The percentage applies to both organization and morale damage after range, armor, cavalry and terrain adjustments. Split fire still divides the volley across its targets. The block’s firing arc, range, line of sight and ammo rules still apply. Confirming unchanged keeps the exact fraction even when the review rounds it for display.

## How to read results

- The normal order path, speed, terrain check and movement allowance provide the intended motion. The server moves individual discs, clips their steps against neighbors and impassable terrain, and derives each block's final position from its soldiers. Pressing against resistance spends movement. Forced displacement does not add to forward run distance.
- Contact requires six consecutive samples at 30 Hz within 1.16 times the sum of the two radii. A direct fighter counts against the nearest qualifying opponent. Support uses that same attack direction relative to the supporting unit’s facing. A soldier surrounded by several enemies has only one entry.
- The GM rules after the movement segment. First sustained contact determines mutual or one-sided combat. A front against a side or rear is one-sided unless the square rule applies. A breakthrough is recorded once centers cross by more than half the combined depths and at least half of each formation has crossed the other rear plane along the original contact axis. Pushback shows the largest retreat along that axis above 0.1 MU.
- The standard organization, morale, stamina, casualty markers, missile review and GM damage controls remain block-based. Markers reduce headcount without individual death rolls.

## Scope

Move soldiers by ordering formations, and place them clear of other units at setup. Existing overlap from manual placement is not automatically repaired. The ordered footprint can differ from the current cloud of soldiers. Older scenarios without soldier positions start from their formation slots.

Soldier turns replace the special wedge permission stop and cavalry ride-by processing with physical contact and a GM melee report. Block path planning still uses a formation footprint. A gap which is closed to the block route planner cannot be entered just because a soldier fits.

## Developer checks

From Dot Move, use Godot 4.7.2 with these arguments.

- `--headless --path . --script tests/soldier_rules.gd` checks four directions, allied units, contact duration, movement allowance and impassable terrain.
- `--headless --path . -- --solo --rank-demo --rankcheck` exercises the demo, replay, pause, rollback, GM damage, and next-turn carry. Add `--generate-example` to load and check the saved demo, creating it only if missing.
- `--headless --path . -- --solo --rank-demo --reformcheck` checks drawing, undo, rank changes, queued movement, rewind, arrival timing, rushing, interception and recovery.
- `--headless --path . -- --solo --rank-demo --volleycheck` checks missile rank allowances, split fire, modifiers and GM confirmation.
- `--headless --path . -- --solo --rank-demo --casualtycheck` checks marker losses, live movement, rollback, annihilation and outgoing damage.
- `--headless --path . -- --solo --rank-demo --ordercheck` checks formation costs, route order, density, rollback and organization limits during a volley.
- Run with --headless --path . -- --solo --rank-demo --momentumcheck to test gains, carryover, decay and rollback.
- For a blank soldier game use `--path . -- --solo`.
- `--headless --path . -- --solo --staminacheck` checks forward and backward allowances, movement speed, terrain timing, recovery and fixed MU costs.

For the multiplayer regression, set BLOCKMOVE_TEST_DIR to a writable folder and run the following commands in separate terminals with Godot on PATH. Start Red and Blue before the GM.

    godot --headless --path . -- --server --loopback-only --rank-demo --auto-resolve=false
    godot --headless --path . -- --join=127.0.0.1 --side=red --soldiernet
    godot --headless --path . -- --join=127.0.0.1 --side=blue --soldiernet
    godot --headless --path . -- --join=127.0.0.1 --side=gm --soldiernet
