# Liegesworn

Original 3D fantasy strategy game, evolved from [Commanders' Arena](https://github.com/Proflion32/Commanders-Arena) in **Godot 4**.
6v6 RTS / MOBA hybrid: each team has a Commander and five Heroes; destroy the enemy Keep.

## Status: first playable core (milestone 1)
- Procedural 104x104 map with three lanes, forests, bushes and base plazas (same generator rules as the original)
- Keeps, 12 lane towers, auto-sent creep waves (5 levies per lane every 28 s)
- 10 heroes (5 classes); you control one, bots fill the rest; levelling, gold, respawns, fountain healing
- One ability per class: *Shockwave Slam* (melee classes) or *Arcane Bolt* (ranged classes)
- Host-authoritative simulation at 20 Hz with 10 Hz snapshots; Solo vs bots, Host and Join (direct IP, port 7777)
- Generated models: faction heroes and levies (rigged, with procedural idle/walk/attack poses and weapons in hand),
  keeps, watchtowers, base buildings, forests, rocks, painted terrain and arrows. Each team plays a faction
  (`TEAM_FACTIONS` in `scripts/config.gd`): Oakhollow Crown, Emberhoof Clans or Lanternwake Circle

Next: commander gameplay (economy, buildings, unit training), Steam lobbies, generated models.

## Controls
Right-click move/attack, F + left-click attack-move, H stop, Q ability, WASD/arrows/screen edge pan,
wheel zoom, C follow hero, Space centre, Esc menu. Minimap: left-click looks, right-click moves.

## Development
Every push runs `.github/workflows/ci.yml`: simulation tests (headless), screenshots under software
rendering, and a Windows build (`Liegesworn-windows` artifact).

Models live on the `assets` branch, not here. Fetch them once (and again after new models land):

```
git clone --depth 1 --filter=blob:none --sparse -b assets https://github.com/Proflion32/Liegesworn ../assets-src
git -C ../assets-src sparse-checkout set final/rigged-lo final/rigged final/bastion final/horde final/covenant final/env final/lod final/projectiles textures/terrain
python tools/sync_assets.py ../assets-src
```

Without them the game falls back to simple placeholder shapes.

Run locally with Godot 4.5: open the folder in the editor and press Play, or
`godot --headless --script res://tests/run_tests.gd` for the tests.

Layout: `scripts/sim.gd` (rules, host only), `scripts/map_data.gd` (map), `scripts/net.gd` (lobby/network),
`scripts/game.gd` (match controller), `scripts/world_view.gd` (3D), `scripts/models.gd` (model loading and fitting),
`scripts/rig_pose.gd` (procedural unit poses), `shaders/terrain.gdshader`, `scripts/hud.gd`, `scripts/camera_rig.gd`,
`scripts/menu.gd`, `tests/run_tests.gd`.

## Asset pipeline
`tools/art/` generates concept art through GitHub Actions; `tools/asset-factory/` holds the Colab/Kaggle notebooks for 3D models, rigging and music
(see `tools/asset-factory/SETUP.md`).

Music plays from `audio/music/` (generated with the music factory, looped with a crossfade): `menu`; your faction's
theme as the match intro; `battle`, then `battle_intense` late in the match; `jungle` while your hero is off the lanes
with no enemies near; `victory` and `defeat`.
Missing tracks are skipped. Sound effects in `audio/sfx/` are CC0 sounds from Kenney and OpenGameArt (see `audio/sfx/CREDITS.txt`);
`scripts/sfx.gd` plays a random variant of each positionally from game events.
The notebooks clone this repo and load their code from `src/`.
