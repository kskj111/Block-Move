# BlockMove with soldier movement

Open **run.bat** for the BlockMove lobby. Soldier movement is built into both local and multiplayer turns. For the local soldier demo, open a terminal in this folder and run `.\run.bat -- --solo --rank-demo`.

## Multiplayer

1. Run **run-server.bat** on the host. To start with four demo formations, open a terminal in this folder and run **.\run-server.bat --rank-demo**. A blank server accepts scenario uploads from the GM through **Map â†’ Load scenario**.
2. Everyone including the GM opens **run.bat** from this same version. Use the server address and port 24555. The host can join locally at **127.0.0.1**. Choose Game Master, a team, or Spectator.
3. Plot orders and lock in. The server resolves all sides simultaneously. The GM can pause, resume, review shots, resolve fights and roll back a turn.

The server sends soldier playback, facing counts and surviving positions. Clients joining mid-movement start at the current playback time. Team views follow spotting rules. Spectators and the GM see the full board. Extremely long timelines may sample fewer visual frames to fit the transfer limit. Simulation and GM results still use every tick.

Use **Ctrl+G** for group orders. Old saves release welded units on load. New saves preserve individual positions between turns. A change to the formation layout can reset the positions.

## Commanders

In **Units**, add a unit and choose **Role â†’ Commander**. The gold star represents one soldier with 20 MU of movement, zero base damage and 1 each of morale, stamina and organization. Select the star to see its command radius.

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

Choose **Chase unit** from the same menu to repeat the charge on subsequent turns. Right-click the pursuing unit and choose **Cancel chase**, press Backspace with it selected, or replace its movement order. A chase waits when its target starts a turn out of sight. It clears when the target is removed, the sides become allies, or the pursuer can no longer charge.

A unit that breaks stops its order and waits until the next movement phase to flee alongside everyone else. Each turn uses the normal charge allowance and contact rules. A routing target takes the usual casualty marker when forced to fight. A fast unit at cohesion 1 with Break formation enabled can pursue scattered soldiers aggressively. The target can still outrun it, rally or escape sight.

The preview uses the enemyâ€™s current position because future orders are private. A lone charger facing a substantial turn can briefly watch the enemyâ€™s opening wheel before committing. This takes up to 0.8 seconds of simulation time and costs no movement.

The charger leads the enemy using visible motion. It holds a straight run when the two formations are on course to meet, keeping its front facing into contact. A change of course can still let the enemy escape. Manual waypoints follow the plotted route without automatic timing adjustments.

Once a charger makes sustained melee contact with its ordered target, it can keep moving and turning without an MU limit while that enemy continues moving. It follows the moving opening at normal speed, subject to terrain and collisions. The extra movement for this turn ends when the enemy stops or disappears from sight. All chases end as soon as the last unit moving on its ordinary allowance stops. Pursuers cannot keep a turn going by following one another. Extra movement cannot be saved or spent on another order. Manual moves can slow a defender but never grant a chase.

During movement attackers check the frontage every 0.2 seconds and when movement resumes after a ruling. If an ally moves away, routs or is annihilated, an unengaged charger can take its place. A charger without an opening waits. Turning and movement already spent still count. A long flanking route can take more movement than a unit has this turn.

In **Play**, toggle **Show terrain outlines** to hide or restore terrain fills, labels and outlines on your own screen. Selected terrain and active orders stay highlighted.

## Woods and Brush

During plotting, the GM can use **Map â†’ Import trees and forests** on the original map or a matching vegetation layer. The importer adds only vegetation and skips identical outlines on repeat imports. Advanced terrain import also detects these types. Review forest edges and clearings in Terrain, where you can also draw Woods and Brush manually.

Dark tree canopies and orchard trees become Woods, with the usual rough terrain concealment. Smaller olive shrubs become Brush, even in dense groups. Both use the default rough movement penalties and defensive advantage. Brush leaves spotting and shooting clear. Existing rough zones stay unchanged.

## Buildings

In **Terrain**, draw a separate **Building** polygon around each roof. Set **Frontage** in ranks (default 2) and **Height** in levels (default 1). To detect footprints automatically, open **Map â†’ Import buildings only** during plotting. Choose the original BlockMove map or the corresponding buildings-only image with the same crop. The isolated layer usually separates close roofs better. Closed roof outlines are filled, including internal courtyards and roof details. The importer keeps board artwork and existing zones, and skips identical Building polygons on repeat imports. It does not replace rough zones from older scenarios.

**Import terrain (advanced)** also runs the building detector. Use one importer per map to avoid overlapping results from different source layers. The model runs locally. It was trained on the default buildings in the supplied 4096 Ã— 4096 reference and a matching painted map. Close roofs can merge, decorative structures may be picked up and enclosed courtyards are treated as part of the footprint. Review results in Terrain before issuing orders.

In **Orders**, select one unit and right-click a building. For several buildings, Shift-click each roof to toggle it, then right-click one of the marked roofs. Escape clears the selection. A right-click on an unmarked roof adds it to the selection.

- **Enter building** fills the footprint, including interior reserves.
- **Garrison building to max frontage** fills only the fighting ranks measured inward from the walls.
- **Remaining men take cover** keeps the overflow in the same unit on the approach side of the entry building.
- **Remaining men split off** creates a separate unit when movement concludes. Both parts retain the unit profile. Magnitude is divided by headcount, rounded to whole points with a minimum of one per unit. A magnitude-one unit therefore produces two magnitude-one units. An attached commander stays with the garrison.

Gold preview dots mark fighting positions. Grey dots mark reserves or overflow. Spacing comes from the unit's formation. The unit marches to the nearest chosen roof, then deploys across unoccupied roofs within its remaining movement radius. Secondary roofs use straight-line distance for eligibility. After reaching the entry roof, soldiers walk to their individual positions. A blocked deployment can fail if the formation cannot reach its slots. The preview estimates capacity before other units move. Movement orders leave the garrison.

Buildings block ordinary movement. Use an entry or garrison order to move inside. Select a melee unit eligible to charge and right-click an enemy-held building to choose **Assault building**. The attackers close with the defenders for melee. Occupation still requires a separate entry order.

Missile units can return fire during the same turn at any roof from which a garrison fired, even when its main position is beyond range. The usual fire order, ammunition, facing, range, elevation and intervening obstacles still apply.

Only the building's frontage ranks can fight or shoot out. New buildings screen sight and shots across their footprint while allowing fire into and out of the building. Each occupied roof uses its own elevation for spotting and outgoing fire. A volley uses one ammunition cost and the best available range band among roofs that can fire at that target.

## Player movement choices

In **Play**, select one or more units to change their movement choices. Each checkbox is independent and stays set across turns and saves. Clearing a plotted move keeps these choices.

- **Seek exposed flanks** works on plotted marches and charges. Once the centre engages, free soldiers can leave their files and turn inward around the enemy. At cohesion 10, the ranks stay together and curl around the nearest corners. At 5, the wings can follow the sides. At 1, even supporting soldiers can exploit gaps and move behind the rear rank. The wider spread risks separation. The same movement and collision rules apply at every setting.
- **Coordinated charges.** When a teammate has a reachable charge lane on the same enemy's side, free files near that corner hold back from wrapping across the approach. They can resume once the charger makes contact or stops. Riders still need to reach the enemy and make physical contact. The normal flank ruling applies.
- **Seek maximum frontage** uses available files, including idle soldiers in the first rank, to fill gaps and round the ends of the fighting edge. Unassigned files can move up in support of an offset contact. The unit keeps its saved formation.

When both options are on, eligible soldiers compete for the same openings. The simulation checks positions around individual opponents every four ticks, favors short paths and keeps a reservation unless another opening is substantially better or the position becomes invalid. Soldiers in contact generally stay there. The solver still charges movement and checks collisions. Detached groups follow the existing regroup and Reform rules. Wedges maintain their penetrating drive.

With **Seek exposed flanks** on, contact in the middle third of the line starts the turn. Free soldiers at the exposed tips turn inward first, then the neighbouring files follow. On crossing paths, engaged soldiers follow the opponent's sideways movement while pressing inward. Aim the centre of a wider line at the point where the enemy will cross its path. A fast crossing or a strong push can still break contact.

A charge can keep an offset when it gives useful contact without a costly turn. Friendly chargers share available lanes. If a visible moving target turns away from a lone wide attacker's opening, the attacker can resume interception.
- You can enable both options together. Squares hold their shape instead of spreading. Broken ranks must reform before either maneuver.

### Engage

Select a melee line or wedge already in contact, right-click a soldier in the enemy unit you want to reinforce against, and choose **Engage**. This replaces the selected unit’s movement route. Right-click another enemy in contact and choose **Add to Engage** to reinforce both fights. Choose **Remove from Engage** on an existing target to drop just that enemy. Backspace cancels the entire order. When several units are selected, only those touching that enemy receive the order.

Idle soldiers share one remaining movement allowance and seek reachable openings around all selected enemies. Distance and available space determine the allocation. Each soldier can take only one position. Direct fighters and their supporting ranks in every fight hold position, though normal enemy pressure can still push them. A reserve stops when it joins a fight or a support chain. Blocked routes can leave soldiers idle. The unit gains no charge or automatic damage bonus.

Engage persists across turns until cancelled or replaced. Right-click the issuing unit and select **Cancel Engage**, or press Backspace. If a target moves away, the unit waits for contact to resume and keeps reinforcing any other selected fights. Removed units and new allies drop off the list.

**Engage All** in the movement options keeps a plotted march intact. Once the march ends, idle soldiers spend remaining MU reinforcing every visible enemy in contact, including new arrivals. It stays checked across turns until you uncheck it or choose specific Engage targets. Turning it on replaces a targeted Engage order. Neither mode pursues retreating enemies or runs during pursuit.

### Yield to allied units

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
| Up to Â¼ | 6 |
| Up to Â½ | 7 |
| Up to â…” | 8 |
| Up to â…š | 9 |
| Above â…š | 10 |

Lower settings stay unchanged. Damage can lower the effective values during movement. Recovery restores the chosen values as the limit rises.

## Draw a front rank

In Play, select one movable unit. Hold **Ctrl** and drag with the **right mouse button** from one end of the desired front rank to the other. The white dots show where each soldier is aiming. A longer drag puts more soldiers across and makes fewer ranks. The last rank centers any remaining soldiers. Drag left to right to face up, or reverse the drag to face down. The arrow shows the facing at any angle.

Release to plot. Press **Escape** while dragging to cancel or **Backspace** afterward to remove the order. A new order follows earlier waypoints if movement remains. If the route already spends the turn, the new order replaces the exhausted end of the route. Amber marks a limited move. Ordinary right-drag still sets facing.

Choose how to get there before drawing the order. Each waypoint remembers your choice.

- **Reform on arrival** is the default. The unit marches in its existing ranks, turns to the facing you drew at the destination and then deploys into the new slots. A unit that stops short keeps its previous formation. White dots show the new line.
- Clear **Maintain Formation** in Play to send soldiers independently toward the cyan slots on new moves. Each unit remembers this choice. Their base running speed is 1.5 times their marching speed, with individual variation. The movement allowance stays the same. The unit skips the initial wheel and gets no support from rear ranks while dispersed. It has a quarter of its usual pushing power and cannot seek flanks until it reforms.
- During playback, **Broken ranks** marks the vulnerable period. Sustained melee contact during that time adds 1 to suggested organization damage against the exposed unit. The GM can override the damage. An enemy arriving after the soldiers have formed up gets no bonus.

Both orders resolve during the turn. The movement estimate covers the route and turns. Soldiers spend remaining movement time finishing their ranks. Contact, terrain or running out of movement can leave some soldiers out of position. A wedge keeps its shape. The drag sets the approximate width of its base, and the arrow points toward its tip. A square resizes and turns in place. Its center stays put and it cannot rush.

## Try variations

Select a formation on the Units tab. Density changes spacing and drive. Soldier size and collision radius stay fixed. The listed width and depth apply at density 10. At 5, the formation is 1.25 times as wide and deep. At 1, both dimensions triple. At 0, both quadruple. Building slots keep their own spacing. Mass starts at 1 or higher and has no upper limit. Mass and current momentum affect the ability to displace opponents.

Each point of effective density adds 10% of full push resistance. Density 0 gives no resistance, density 5 gives 50%, and density 10 gives 100%. This scales the whole defending file, including support from behind. When two files push head-on, each uses its own density. Mass, momentum, spacing and the room to move aside still affect how far soldiers travel. Even at density 0, soldiers cannot pass through each other or solid obstacles.

**Brace** spends half the full stamina-adjusted turn allowance once, at its place in the order sequence. You can brace before moving, after moving or while already in melee. A unit with 8 MU that has already spent 3 pays 4 and has 1 left. The order limits travel without changing marching speed. The simulation checks the remaining allowance again when the unit reaches that step. If an earlier leg or detour uses too much, the unpaid step waits with the remaining route. A paid Brace expires at turn end. Reissue it to hold next turn.

Use the Brace button in Play for field units with positive movement and a positive Brace stat. Commanders, garrisons and routing units cannot order it. Clear a charge, chase, building entry or stationary reform order first. A group can brace together when every member qualifies.

In a frontal clash, each soldier gets support from the file directly behind them. Each connected soldier contributes 50% of their own power. While stationary after paying, add the front unit's **Brace** stat multiplied by the weight of each successive supporter. From the closest back, the weights are 100%, 85%, 70%, 55%, 40%, then 30% for every remaining link. A rating of 0.50 gives 100%, 92.5%, 85%, 77.5%, 70% and then 65% total support. Set Brace in the Units tab. A closely aligned allied unit can extend the file. Gaps, loose formations and missing soldiers can interrupt support. Support applies to contact within 60 degrees of the forward direction. Side-on and rear hits bypass it. Physical depth works independently of the Fighting ranks setting. Try reducing Red point's mass and increasing Blue screen's density.

New ratings are 0.20 for Mudpeasants, 0.25 for Levy Bowmen and Crossbowmen, 0.35 for Levy Shock Infantry, 0.50 for Levy Footmen and unspecified units, 0.75 for Levy Spearmen and 1.00 for Lock Guard. The named ratings for Professional Defensive Infantry and Elite Pikemen are 1.00 and 1.25. They do not add new roster entries. Playtest variants inherit their parent rating unless overridden. Explicit ratings in saves and templates take priority, including zero.

### Receiving a charge

At first touch the server checks whether the defender has paid for Brace and is stationary. The attacker's drive must be within 45 degrees of head-on. A wedge glancing between files still meets the front if its approach is frontal and the nearest touching rider is ahead of the defender. For each such contact the server checks the struck file and the nearest connected file of that unit on each side. Shared files count once. The search stops after one lateral link. Each file uses its own rear support chain. One connected supporter gives 50%, two give 80%, three or more give 100%. Unsupported files count as zero in the average. Adjacent files help absorb the charge without automatically joining the melee.

Multiply this average by density divided by ten, formation integrity at first touch as a fraction, and the cosine of the approach angle. At full effectiveness, each point of Brace cancels 5 incoming impact points. Against cavalry, add the defender’s Anti-cavalry rating before scaling. Levy Spearmen, Quay Spears and Hedge Spears have 6 extra points. Elite Pikemen have 9 when using that named profile. Other units default to zero. Set custom values in Units. Explicit saved values take priority.

Effective impact cannot go below zero. Compare the two effective scores using the ordinary 5, 10 and 20 thresholds. The melee panel shows the raw impact, points cancelled and effective impact on the attacker. The first-touch reduction stays fixed even if the file later breaks or reforms. At first touch, an advancing wedge within 45 degrees of head-on whose path crosses the defending front counts as a frontal approach even without Brace. If the point slips between files and the first sustained contacts are lateral, both sides can still fight with their actual participants. A frontal reply alone grants no impact reduction. A later Brace order cannot change the opening direction. Integrity shown for the ordinary damage modifier is measured separately at peak contact.

For example, 12.31 impact against a fully supported, ordered, head-on line at density 5 with Brace 1 and Anti-cavalry 6 loses 2.5 points to Brace and 3 to Anti-cavalry. The resulting 6.81 grants one category against a stationary enemy. Physical momentum, wedge participation, push and the GM's final say are unchanged by charge reception.

### Sustained pressure

For a stationary file with connected support facing a drive from within 45 degrees, sustained shove builds smoothly from zero at a force difference of 2 to full strength at 18. At 10 it is half strength. Both paid and unpaid files use this rule. The minimum force for clearing gaps still applies. Infantry wedges steer displaced stationary troops farther sideways in open formations, in proportion to the wedge slope and the gaps. Impact impulses and opposed marches keep their own rules.

New Generic heavy and light cavalry presets use 2.00 acceleration per MU. Existing saved profiles keep their own values. In a fast frontal collision, cavalry loses speed as it presses through the opposing ranks. Deeper lines and greater overlap increase resistance. Riders heavier than the defenders retain a mass advantage even when momentum runs out. The mounted slowdown is multiplied by the fourth power of defender mass divided by rider mass, capped at 1. Density still scales resistance by 10% per point. Resistance eases as the rear files clear the line.

Mounted units lose forward travel when they hit a line head-on. For rank density fraction `f` and `n` ranks, the estimated fraction of the line that resists is `1 - (1 - f)^n`. This makes a gap through a deep formation less likely. Frontal overlap and momentum also affect the slowdown. Riders over 1.5 times the defender's mass receive an additional reduction in drag. This calculation uses no random rolls and leaves the momentum cost per MU unchanged.

Fast, heavy formations apply pressure at each point of contact. Pressure increases gradually with the mass advantage, momentum and speed, while supporting ranks add resistance. Cavalry wedges push defenders toward the nearer flank, using the wedge's direction, centerline and slope. Individual soldiers still collide, and only nearby soldiers in the path of the push receive a weaker impulse. The attacker needs room and movement left to clear the line. For a pass through the enemy, plot a destination beyond it. A Charge order still aims for melee contact.

Use **Soldiers** for 1â€“120 figures per block. **Ranks** sets the depth of a line or wedge. Zero chooses the depth from proportions. The wedge fills from its narrow tip toward its broad base.

**Square** keeps the existing soldier size and forms two outward-facing ranks on each edge. Units with fewer than eight soldiers spread the available men among the four sides. While in square, Ranks sets the side length in soldier spacings. Zero chooses the smallest square that fits. Editing width or depth resizes both edges together. Ctrl + right-drag plots the same change for turn resolution. Switch back to Line or Wedge to move again.

### Acceleration and momentum

On the Units tab the GM can adjust **Mass**, **Current momentum** and **Acceleration / MU** in steps of 0.01. Mass has a minimum of 1.00. Momentum and acceleration start at 0.00 or above. All three can exceed 10.00. Existing values retain their strength. Current momentum belongs to the deployed unit and is excluded from library templates. New units default to 1 and start with zero momentum. The **Mom.** column in Play shows momentum during playback. Each MU in the clear adds the acceleration setting with no momentum cap. While formation outlines overlap, each MU traveled costs half the other unit's mass and earns no momentum. This includes allies. Simultaneous overlaps use the heaviest mass once. Momentum cannot drop below zero. Cavalry pressing through a line feels more resistance as its momentum falls. Partial distances count. An acceleration of 2 over 2.5 MU builds 5 momentum. Rotation, changing shape in place and being pushed do not earn momentum.

Momentum carries over on moving turns. Each complete turn without movement halves it, including turns spent reforming in place. Values under 0.05 after decay reset to zero. A pause or a missile interruption does not count as a stationary turn. Old saves convert the previous fixed momentum rating to acceleration by dividing by 10 and start at rest. New saves preserve both values.

**Fighting ranks** sets how many ranks can participate, from 1 to 120. The default is 2. Rank 1 is in sustained contact with an enemy. Rank 2 touches a rank 1 ally, rank 3 touches a rank 2 ally, and so on. A gap breaks the chain. Each soldier counts once at the shortest qualifying distance. The allowance belongs to the supporting soldierâ€™s unit, so another allied formation can support a fight without creating a separate GM ruling. These counts determine the facing totals and peak report. Physical push retains its own rules.

### Splitting a formation in melee

A unit can splinter into two independently controlled units when enemies hold a gap between two wings for one simulated second. The check runs every half second during movement. Nearby soldiers cannot link through an enemy body. Each wing needs at least a quarter of the unit and at least five soldiers. Together they must contain at least 85% of the unit, with their centers at least three formation spacings apart.

At least three soldiers from one enemy unit must occupy the central gap and span two soldier diameters along the line between the wings. The smaller wing detaches. The parent keeps the remaining soldiers, including stragglers. A brief penetration, a narrow file or an empty gap still uses the normal three-second separation rule. The faster timer starts fresh each movement phase.

### Effective Fighting Strength

Ordinary melee uses one simultaneous peak of eligible fighters per attacking unit. The server chooses the frame with the most participating survivors before the GM resolves the first fight. Ties favor more opponents, then the earlier frame. A soldier can fight one opponent at that peak. A target contacted only at a different time can receive zero damage. Separate opponents can reach their own peaks at different times.

A direct fighter needs sustained contact. Each supporting link must be in the same unit, within the allowed fighting depth and within 60 degrees of the direction back from the local enemy contact. Garrison limits and zones still apply. A separate allied block can appear in the contact report without adding its soldiers to the attacker's damage. The existing per-pair peak still determines the contact and facing report.

Set **Base engagement** in Units to the number of fighters needed for 100% melee damage. Standard cavalry start at 14 and infantry at 16. A line and a wedge use the same configured number. Fighting ranks still determine which soldiers can join. A positive value is capped at the original full headcount. Setting 0 uses the original formation's fighting ranks, including incomplete rows.

The host locks the effective count before resolving movement. Reforms, casualties, splinters and reloading retain that count. The GM can explicitly change Base engagement in plotting to replace the lock on the next resolution. Older saves without the field keep any locked count and otherwise take the branch default. If original headcount is unavailable, casualty reconstruction can introduce rounding. The GM melee panel shows the number allocated here, total engaged, effective base and outgoing damage share.

An 8-file line with two fighting ranks expects 16 fighters. Eight give 50% damage, 16 give 100%, 24 give 125%, and 40 or more give 175%. Up to baseline the multiplier is fighters divided by baseline. Above baseline only half the excess contributes. The server multiplies this factor by the fraction of fighters assigned to each target. For example, 16 and 8 fighters out of 24 give factors of 83.33% and 41.67% against their respective targets.

Both organization and morale use the factor after the existing magnitude, terrain and commander adjustments. At half participation and one magnitude lost, the combined factor before commander adjustments is 37.5%. Relative integrity then adjusts each side’s damage by 0.5% per point of integrity difference, up to ±50% by default. For example, at 62% against 75%, the first unit deals 6.5% less and the second deals 6.5% more. Condition labels no longer change the damage category. GM custom numbers remain final. Pursuit rounds, separate overruns, ride-by, missile and physical impact calculations keep their prior rules.

In the `[combat]` section of `project.godot`, set `effective_strength=false` for legacy damage and the old condition penalties, or use `true` to enable it. Tune `excess_return` (0.5) and `strength_cap` (1.75). Restart the host after editing. For a single legacy session use `.\run.bat -- --solo --legacy-melee` or `.\run-server.bat --legacy-melee`.

With `strength_debug=true` on the host, the GM can select a fight and hover over the damage level for the baseline, counts, allocation by unit ID, multipliers and before/after damage. The selected units show gold rings for direct fighters, cyan for support and dark rings for idle soldiers at their current positions. Debugging defaults to off.

Cohesion governs **Seek exposed flanks** in the Play tab. It does not prevent physical displacement.

## Casualties and magnitude

When damage breaks a unit, every friendly or allied unit within 4 MU, measured center to center, loses 25% of the routing unitâ€™s maximum morale. An 8-morale unit deals 2 morale damage. If that breaks a 2-morale unit, it spreads another 0.5 from its own position. Losses stack. A unit already routing must rally before it can spread another rout.

Losing all organization, losing all morale and being forced to fight while routing still give casualty markers. A marker now removes a share of the soldiers. At magnitude 2 a 40-man unit loses 5 per marker. At magnitude 6 a 120-man unit also loses 5 per marker.

Each marker costs 25% divided by the current magnitude, based on the headcount when that magnitude began. The game rounds the cumulative loss to the nearest whole soldier. A small unit can take a marker without losing a whole soldier yet. A surviving unit keeps at least one man. When the marker count reaches the magnitude, the count rolls over and magnitude drops by one. There is no second size cut. At zero magnitude the unit is annihilated.

Each magnitude lost reduces outgoing organization and morale damage by 25 percentage points. Remaining damage goes from 100% to 75%, 50%, 25% and finally 0%. The reduction multiplies the shooting percentage and applies to the suggested melee damage. The GM can still override the final numbers. The Play panel shows headcount, markers, magnitude lost and remaining damage.

To experiment in the Units tab during plotting, set **Soldiers** and **Magnitude**, then increase **Casualty markers**. Crossing a threshold applies the loss immediately, including annihilation on the last magnitude. Reducing the marker count corrects losses within the current magnitude. Changing magnitude starts a new baseline with the current survivors and clears the penalty and marker count.

## Missile troops

Loose formations reduce incoming missile damage to both organization and morale. Density 4 reduces damage by 10%, density 3 by 20%, density 2 by 30%, density 1 by 40% and density 0 by 50%. Density 5 and above gives no reduction. Each target uses its density at the time of the selected shot. The reduction applies after other modifiers, including commander Shock and Hold. The GM can edit the resulting damage during review.

Choose **Missile** as the unitâ€™s role. **Shooting ranks** defaults to 2 and is independent of melee fighting ranks. Count from the front of the current formation. **Half damage for back ranks** starts unchecked. Check it to let the next equal number of ranks fire at half strength. For example, with two shooting ranks, ranks 1 and 2 fire at full strength, ranks 3 and 4 at half strength, and rank 5 onward sit out.

The Play panel and shooting review show full, half and idle soldier counts. The damage percentage is (full shooters + half shooters Ã— 0.5) divided by all surviving soldiers, multiplied by remaining damage after magnitude losses. Four equal ranks with two shooting ranks therefore deal 50% with the box off or 75% with it on. Partial ranks and wedges use their actual headcounts.

The percentage applies to both organization and morale damage after range, armor, cavalry and terrain adjustments. Split fire still divides the volley across its targets. The blockâ€™s firing arc, range, line of sight and ammo rules still apply. Confirming unchanged keeps the exact fraction even when the review rounds it for display.

## How to read results

- The normal order path, speed, terrain check and movement allowance provide the intended motion. The server moves individual discs, clips their steps against neighbors and impassable terrain, and derives each block's final position from its soldiers. Pressing against resistance spends movement. Forced displacement does not add to forward run distance.
- Contact requires six consecutive samples at 30 Hz within 1.16 times the sum of the two radii. A direct fighter counts against the nearest qualifying opponent. Support uses that same attack direction relative to the supporting unitâ€™s facing. A soldier surrounded by several enemies has only one entry.
- At first sustained contact, a defender caught on the flank moves and turns at 20% speed for two seconds. A rear hit or other qualifying contact leaves it at 40% speed for one second. Both manual attacks and charges can trigger these penalties. The defender keeps its order and movement allowance. Continued contact with the same attacker does not restart the slowdown.
- A one-sided charge makes the moving target the defender. An advancing enemy can also catch a moving formation on its flank or rear without a charge order. A stationary line, mutual charges and ordinary mutual fights do not trigger the slowdown. Forced displacement is unchanged.
- The GM rules after the movement segment. First sustained contact normally sets the initial direction. If an advancing wedge crosses the side of a non-advancing defender at first touch, the wedge keeps the attack even when the point slips between files and the opening contacts would give the defender the only attack. The usual peak-contact reply check still applies to the defender. For a completed pass through the flank where no wedge front contacts remained at peak engagement, the one-sided attack stays with the wedge. Squares and routing units keep their existing rules. A front against a side or rear normally prevents a reply. The target can fight back if at least half of its own fighting soldiers in this engagement face contact through the front at peak contact. Count ties in favour of a reply and exclude separate allied units. Squares still fight on all sides. This ruling does not change the earlier movement slowdown. A breakthrough is recorded once centers cross by more than half the combined depths and at least half of each formation has crossed the other rear plane along the original contact axis. When an attack enters from the rear and breaks through, both sides fight if the defender is not routing and more of its own fighting soldiers engage at the front and sides combined than at the rear at peak contact. An advancing wedge still in contact can also trigger that reply once most of its soldiers pass the defending centre and the defenders engage on both sides at peak contact. Ordinary rear attacks and flank rulings are unchanged. Pushback shows the largest retreat along that axis above 0.1 MU.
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
- Run with `--headless --path . -s tests/cavalrycheck.gd` to compare cavalry breakthroughs against stationary and advancing levy spearmen.
- Run with `--headless --path . -s tests/massprogression.gd` to check whether heavier cavalry finish farther beyond the defenders. Against the mass 5 spearmen in this test, mass 8 should stop and mass 9 should cross.
- Run with `--headless --path . -s tests/bracecheck.gd` to check order sequencing, the half-allowance cutoff, rewind, expiry, saved ratings and taper.
- Run `--headless --path . -s res://tests/receptioncheck.gd` for charge reception, flank and rear exclusions, support, cavalry specialisation and replay.
- Run with `--headless --path . -s res://tests/brace_balance.gd -- all` to repeat the 644 balance trials. Compare the 536 original live cases in `tests/brace_balance.tsv` with `tests/brace_comparison.tsv`. Blank old values identify extra roster trials. Peak push credits the defender only. Reported push can belong to either unit, with pushed_id 1 for the attacker and 2 for the defender. A breakthrough can leave little displacement, so inspect through as well.
- Run with `--headless --path . -s tests/depthcheck.gd` to compare two through five ranks, allied support and high mass.
- Run with --headless --path . -- --solo --rank-demo --momentumcheck to test gains, carryover, decay and rollback.
- For a blank soldier game use `--path . -- --solo`.
- `--headless --path . -- --solo --staminacheck` checks forward and backward allowances, movement speed, terrain timing, recovery and fixed MU costs.

For the multiplayer regression, set BLOCKMOVE_TEST_DIR to a writable folder and run the following commands in separate terminals with Godot on PATH. Start Red and Blue before the GM.

    godot --headless --path . -- --server --loopback-only --rank-demo --auto-resolve=false
    godot --headless --path . -- --join=127.0.0.1 --side=red --soldiernet
    godot --headless --path . -- --join=127.0.0.1 --side=blue --soldiernet
    godot --headless --path . -- --join=127.0.0.1 --side=gm --soldiernet

The Blue client disconnects during movement and rejoins on a fresh connection. Check for a separate `SOLDIERNET` pass from each client. The file-backed peer in `tests/local_test_peer.gd` can exercise the same game messages in an isolated test copy when UDP is unavailable. Use a fresh shared `BM_TEST_BUS` directory per run. This test does not verify ENet connectivity.

For deterministic replay checks, run `godot --headless --path . -s res://tests/playbackcheck.gd`. A pause without edits must preserve every frame of a rush, including when rewinding between cached checkpoints. Run `godot --headless --path . -s res://tests/fragmentcheck.gd` to compare all saved soldier offsets and regrouping targets after reload.

### Street movement

Break Ranks and Reform gives runners extra room around corners and retries tight turns at individual clearance. A reachable destination does not guarantee a full rally in one turn. Crowding, movement allowance and occupied slots still matter. Local route searches consider nearby terrain corners and apply terrain costs along the full path.

In the 48-soldier street test with 160 buildings, calculation took about 1.1 seconds before the change and 0.4 seconds after it on the development machine. Two stragglers previously stalled at a corner. All 48 now pass the building. The regression test also includes 180 distant brush patches.

On dense boards, charges sample nearby terrain bends and retain the best collision-checked path found within a fixed search budget. This can miss a longer detour. A blocked attacker retries as the target moves. Failed retries no longer keep a stationary encounter active indefinitely.

The optional tests/bhhb.gd benchmark takes the original turn 3 save after -- and an optional approx argument for a reconstructed moving-target encounter. The original search generated 13,016 points. Revised previews finished in under 0.3 seconds per unit in local tests. The reconstructed encounter settled in 87 ticks.
