# BlockMove · six gameplay fixes

## Install

Back up your full Godot 4.7 project. Merge the included scripts/ and tests/ folders into the folder containing project.godot, replacing only the seven matching files. Keep all other project files. Rebuild both client and dedicated server from the updated project.

If your project has diverged from the supplied ZIP, review BlockMove.patch first. As an alternative to copying files, run `git apply --check /path/to/BlockMove.patch` from the project root, followed by `git apply /path/to/BlockMove.patch` if the check succeeds. Use one installation method.

## Gameplay changes

1. Missile damage accumulates per target before casualties are removed. Surviving shooters spend one ammo per volley, including when another shot destroyed the same target.
2. A pursuing wedge stops at a new enemy without a ruling. Existing rulings and cavalry overruns of routed units retain their rules.
3. Saving is available during plotting. Finish or roll back the turn first. Existing mid-turn saves cannot be reconstructed by this update.
4. Resumed movement credits playback already completed. Early rulings retain unplayed time. A client missing the first segment receives the estimated playback offset.
5. A cancelled melee no longer costs the surviving participant recovery or a forced-fight turn. A GM decision to skip damage still counts as fighting.
6. Wagons distribute before carriers. A wagon can refill both ammo and surplus for one point. Newly supplied carriers can distribute immediately. Within each group and for recipients, lower map X takes priority, then lower Y, then unit ID for identical positions.

## Verify in the complete project

Open the project in Godot once to import it. From its root, run these commands with your Godot 4.7 executable.

```sh
godot --headless --path . -s res://tests/test_sim.gd
godot --headless --path . -- --solo --flowcheck
godot --headless --path . -- --solo --inputcheck
```

The first two suites include new cases covering the six changes. Also run the existing three-process netcheck from the original README. Check that a remote player sees resumed movement continue after both immediate and delayed GM decisions.

The supplied ZIP lacked project.godot, main.tscn and required scripts. The Godot suites have not been run here. A separate Python translation checked missile ordering, supply ordering and playback arithmetic only.
