# Late medieval pike and shot

Load **Pike_and_Shot.bmsave** as GM. Red has six Swiss units, blue has five Burgundian units. The opening is a tactical exercise on flat ground. It has no preset orders or point handicaps.

* **Red** can target the Coustilliers with the upper crossbows on the first turn. Bring the Vorhut up beside the centre. Keep the halberdiers in reserve until a gap opens, then commit them to close combat.
* **Blue** can shoot at the upper Vorhut with the archers immediately. Let the Swiss come into handgun range. The lances on the lower wing start opposite a screen. Compare attacking there with charging straight into the deep centre.
* **For a town defence**, deploy two Guild Pikemen side by side, with a clear gap for Handgonne Crews and Guild Crossbowmen on a wing. Keep Goedendag Militia behind the gap. Try holding the lane against Generic Heavy Cavalry, then repeat with the guns directly behind a block.

For custom battles, select a faction and template as GM and add it to either side. **Manage → Restore playtest armies** fills missing units across all playtest factions while keeping existing edits. The automatic upgrade skips previously installed factions and respects existing faction names.

## Choosing a unit

The names and periods are historical inspirations. Formation sizes, movement, damage and ammunition are playtest values. Guns use the existing missile rules and range bands. There is no separate reload, smoke or misfire system.

| Faction | Unit | Men | Job and limitation |
|---|---|---:|---|
| Town Militias (1300s) | Guild Pikemen | 48 | Brace six ranks deep to defend a lane. Slow to turn. |
| | Goedendag Militia | 40 | Counterattack exposed troops. Avoid prolonged frontal attacks against pikes. |
| | Guild Crossbowmen | 30 | Shielded line with two shooting ranks. Outranged by archers. |
| | Handgonne Crews | 16 | High morale damage inside the short band. Only two shots and 2 organization. |
| Swiss Cantons (1470s) | Vorhut Pikes | 40 | Advance 9 MU and seize space. Five ranks are easier to penetrate than eight. |
| | Gewalthut Pikes | 80 | Hold the centre in eight ranks. Expensive turns and a dense target for missiles. |
| | Cantonal Halberdiers | 40 | Countercharge into gaps. Less reliable at receiving horse than deep pikes. |
| | Cantonal Crossbows | 20 | Shoot while moving and fall back. One shooting rank and low staying power. |
| Burgundy (1470s) | Ordonnance Pikes | 50 | Ten files cover a broad front. Protect a firing lane alongside the guns. |
| | Ordonnance Archers | 36 | Seven shots and a 22 MU long band. Armour reduces their effect. |
| | Ducal Handgunners | 24 | Hit armoured targets at short range. Three shots and little melee protection. |
| | Ducal Lances | 35 | Heavy wedge for punching into shallow formations. A long approach alone cannot guarantee penetration. |
| | Coustilliers | 24 | Ride 15 MU to threaten exposed guns. Lose the damage exchange against formed pikes. |

## What the tests measured

The 365 trials consist of 34 calibration cases, 215 shooting cases, 100 close combat matchups, six firing lanes and ten additional flank probes. Each starts fresh. Movement and soldier contact run through the simulation. Melee numbers use the suggested first exchange with participation frozen before damage. They exclude separate damage sources, subsequent turns and GM adjustments. A breakthrough uses the simulator's through flag. These counts describe a fixed grid of starting conditions, not win probabilities.

### Receiving Ducal Lances

Eight frontal starts per defender combine 5 or 9 MU approach gaps, centred or 0.45 MU off centre, braced or unbraced. The last two columns show mean organization damage.

| Defender | Through / 8 | Lances deal | Defender deals |
|---|---:|---:|---:|
| Gewalthut Pikes | 0 | 1.34 | 1.81 |
| Guild Pikemen | 2 | 2.33 | 1.43 |
| Ordonnance Pikes | 2 | 1.93 | 1.72 |
| Vorhut Pikes | 4 | 1.69 | 1.67 |
| Cantonal Halberdiers | 4 | 2.51 | 1.78 |
| Ducal Handgunners | 7 | 2.68 | 0.19 |

In the initial calibration, the same probe wedge crossed all six three-rank lines, two of six six-rank lines and none of the eight-rank lines. These used eight files, so deeper lines also had more men. Even a stopped wedge can inflict substantial damage.

### Tuning the roles

* Against exposed Ducal Handgunners at a 3 MU gap, Coustilliers averaged 4.00 organization damage with the inherited cavalry table and 2.00 with their lighter table. The final version dealt 0.74 against Gewalthut Pikes and took 2.43 in return.
* Lowering halberdier mass from 6 to 5 and trimming their damage reduced the same handgun matchup from 4.59 to 3.91. Lances crossed one of eight halberdier formations before tuning and four afterward.
* The lance table now distinguishes losing from neutral contact. Mean lance damage against the deep centre fell from 1.76 to 1.34.
* At 2.5 MU against armoured lances, Ducal Handgunners dealt 2.25 organization damage, Guild Crossbowmen 1.33 and Ordonnance Archers 0.67. Only the archers reached 18 MU. In all three mixed formations a pike block directly in the lane stopped the shot. Moving it 2.5 MU sideways cleared the shot.

**Flank attribution regression.** A 9 MU approach against braced Guild Pikemen from either side at offsets −0.45, −0.15, 0, +0.15 and +0.45 MU originally gave the stationary pikes five one-sided attacks and one mutual fight. All ten now credit the Ducal Lances with a flank attack. The additional `tests/wedgeflank.gd` suite uses the Charge order, varies Brace and swaps unit IDs. It checks the pikemen's own front contacts at peak engagement to decide when they earn a reply.

## Reproduction

From the project root in PowerShell, run

```powershell
.\Godot_v4.7.2-stable_win64_console.exe --headless --path . -s res://tests/pikecheck.gd
```

Append `-- extras write-demo` to generate the local scenario on a fresh checkout. Saved games are ignored by Git. The generator leaves an existing file untouched. The suite also loads an in-memory copy through the server and verifies both opening shots. Use `-- calibrate` for the 34 control cases alone.

The existing library, order, effective strength, reception, volley, Engage wedge, Brace, simulation, frontage and breakthrough suites passed before and after. The extended library test checks deployment, saved edits, deletions and restoration. A dedicated loopback server, GM and two players verified replication of one template from each new faction.

## Historical references

* [Germanisches Nationalmuseum, Tannenberg handgonne](https://objektkatalog.gnm.de/objekt/W2034)
* [Swiss National Museum, History of Switzerland teaching materials](https://www.landesmuseum.ch/landesmuseum/ihr-besuch/schulen/dauerausstellungen/geschichte-schweiz/190621_ufs_geschichte_ch_arbeitsblaetter_englisch.pdf)
* [David Grummitt on English military service in 1475](https://oro.open.ac.uk/100961/8/1%20Grummitt%20-%201475%20revised%20version.pdf)
