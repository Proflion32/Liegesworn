# Liegesworn

Original 3D fantasy strategy game, evolved from [Commanders' Arena](https://github.com/Proflion32/Commanders-Arena) in **Godot 4**.
6v6 RTS / MOBA hybrid: each team has a Commander and five Heroes; destroy the enemy Keep.

## Status: first playable core (milestone 1)
- Procedural 104x104 map with three lanes, forests, bushes and base plazas (same generator rules as the original)
- Keeps, 12 lane towers, auto-sent creep waves (5 levies per lane every 28 s)
- 10 heroes (5 classes); you control one, bots fill the rest; levelling, gold, respawns, fountain healing
- One ability per class: *Shockwave Slam* (melee classes) or *Arcane Bolt* (ranged classes)
- Host-authoritative simulation at 20 Hz with 10 Hz snapshots; Solo vs bots, Host and Join (direct IP, port 7777)
- Placeholder 3D figures (team-coloured), ready to be swapped for generated models

Next: commander gameplay (economy, buildings, unit training), Steam lobbies, generated models.

## Controls
Right-click move/attack, F + left-click attack-move, H stop, Q ability, WASD/arrows/screen edge pan,
wheel zoom, C follow hero, Space centre, Esc menu. Minimap: left-click looks, right-click moves.

## Development
Every push runs `.github/workflows/ci.yml`: simulation tests (headless), screenshots under software
rendering, and a Windows build (`Liegesworn-windows` artifact).

Run locally with Godot 4.5: open the folder in the editor and press Play, or
`godot --headless --script res://tests/run_tests.gd` for the tests.

Layout: `scripts/sim.gd` (rules, host only), `scripts/map_data.gd` (map), `scripts/net.gd` (lobby/network),
`scripts/game.gd` (match controller), `scripts/world_view.gd` (3D), `scripts/hud.gd`, `scripts/camera_rig.gd`,
`scripts/menu.gd`, `tests/run_tests.gd`.

## Asset pipeline
`tools/asset-factory/` holds the Colab/Kaggle notebooks that generate concept art, 3D models, rigged characters and music
(see `tools/asset-factory/SETUP.md`). Results land on the `assets-inbox` branch under `assets/`.

Music plays from `audio/music/`: `menu`, `battle`, `battle_intense`, `victory` and `defeat` (`.ogg`, `.mp3` or `.wav`).
Missing tracks are skipped.
The notebooks clone this repo and load their code from `src/`.
