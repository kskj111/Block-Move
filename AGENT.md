# BlockMove Development Instructions

## Project

BlockMove is a Godot 4.7.2 tabletop wargame with
simultaneous movement and human GM adjudication.

## Core design principles

Preserve all existing human-designed gameplay rules.

Do not silently change:
- Movement allowances
- Movement mathematics
- Unit dimensions
- Combat calculations
- Organisation and morale damage
- Stamina expenditure
- Initiative
- Shooting rules
- Ammunition consumption
- Terrain effects
- Routing and recovery
- Supply distribution
- Fog of war
- Formation behaviour
- Turn sequencing
- GM decision-making authority

Ask the developer before changing any ambiguous game rule.

## Technical requirements

Maintain compatibility with:
- Godot 4.7.2
- Solo gameplay
- Dedicated multiplayer servers
- Existing valid scenario files
- Windows exports
- Linux exports

The server remains authoritative.

Never expose hidden enemy information through
network updates, overlays or order previews.

## Development procedure

1. Inspect the existing implementation.
2. Identify affected systems.
3. Establish a working baseline.
4. Create a source backup before substantial changes.
5. Implement the requested feature.
6. Add regression tests.
7. Run all relevant existing tests.
8. Investigate and fix newly introduced failures.
9. Verify solo and multiplayer behaviour.
10. Document changes and remaining limitations.

## Optimisation requirements

Profile before optimising.

Record benchmark results before and after changes.

Preserve simulation results unless explicitly authorised
to correct an existing gameplay bug.

Do not remove existing tests or weaken assertions
to conceal regressions.

## Refactoring requirements

Work incrementally.

Preserve existing public interfaces where practical.

Do not rewrite multiple major systems simultaneously.

Keep the project runnable between development stages.

## Release requirements

When requested to produce a release:

- Export matching client and dedicated server builds.
- Verify that the exported builds launch.
- Test a GM and player connection.
- Include updated documentation.
- Exclude backups, development logs and test scenarios
  from distribution packages.