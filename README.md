# Liegesworn

Original 3D fantasy strategy game, evolved from [Commanders' Arena](https://github.com/Proflion32/Commanders-Arena) in **Godot 4**.
6v6 RTS / MOBA hybrid: each team has a Commander and five Heroes; destroy the enemy Keep.

## Status: first playable core (milestone 1)
- Procedural 104x104 map with three lanes, forests, bushes and base plazas (same generator rules as the original)
- Keeps, 12 lane towers, auto-sent creep waves (5 levies per lane every 28 s)
- 10 heroes (5 classes); you control one, bots fill the rest; levelling, gold, respawns, fountain healing
- Wind in the trees and grass, drifting cloud shadows, firelight, weapon trails and ground-cracking slams, at three picture qualities
- One ability per class: *Shockwave Slam* (melee classes) or *Arcane Bolt* (ranged classes)
- Host-authoritative simulation at 20 Hz with 10 Hz snapshots; Solo vs bots, Host and Join (direct IP, port 7777)
- 48 human units, each with its own outfit, weapons, moves and physics cloth; generated
  keeps, watchtowers, base buildings, forests, rocks, painted terrain and arrows. Each team plays a faction
  (`TEAM_FACTIONS` in `scripts/config.gd`): Oakhollow Crown, Emberhoof Clans or Lanternwake Circle

- Commanders (one per team; pick Commander in the menu, otherwise the AI commands): workers mine the gold mine and
  raise buildings (Barracks, Supply Post, Workshop, Guard Tower, Shrine), the keep trains workers, barracks train four
  faction soldiers (melee, ranged, tank, support), the workshop researches weapon and armour upgrades, supply caps the army.
  Full RTS control with a command card, selection panel, production queues, rally points and control groups

Next: Steam lobbies, creep camps.

## Controls
Every key can be rebound from **Controls** in the main menu (saved to `user://controls.cfg`).

Hero: right-click move/attack, F + left-click attack-move, H stop, Q ability, WASD/arrows/screen edge pan,
wheel zoom, C follow hero, Space centre, Esc menu. Minimap: left-click looks, right-click moves.

Commander: left-click or drag to select (double-click selects all of a type on screen, Shift adds), right-click to
move, attack, gather from the mine, help build or set a rally point. The command card uses a 3x4 grid on
Q W E R / A S D F / Z X C V. Ctrl+1..0 assigns a control group, 1..0 selects it (double-tap centres), F1 idle worker,
F2 army, F3 keep, Space centres on the selection, arrows/screen edge pan.

## Development
`.github/workflows/ci.yml`, started by hand, runs the tests, takes screenshots under software rendering and publishes a
Windows build.

Models live on the `assets` branch, not here. Fetch them once (and again after new models land):

```
git clone --depth 1 --filter=blob:none --sparse -b assets https://github.com/Proflion32/Liegesworn ../assets-src
git -C ../assets-src sparse-checkout set final/rigged final/bastion final/horde final/covenant final/creatures final/env final/lod final/projectiles textures/terrain anim
python tools/sync_assets.py ../assets-src
```

Without them the game falls back to simple placeholder shapes.

**Start game** puts you in a pool of players looking for a ranked match (`scripts/matchmaker.gd`). The pool is a set of Steam
lobbies, so there is no server to run: players join the fullest lobby near their rank, small lobbies merge, and the accepted
rank gap widens the longer you wait. A full match starts at once, a short-handed one after 20 to 45 seconds with bots in the empty
places. The lobby then splits teams by rank, role and class and picks a host by weighing how fast each machine runs the
simulation (`scripts/hardware.gd`) against Steam's ping estimates to everyone else (`scripts/match_rules.gd`). If that host
cannot be reached, the others go back to the pool. If the host leaves mid-match, the next best
machine takes over from a save it is sent every second, behind a waiting screen (`scripts/succession.gd`). Ratings are kept on the player's own machine (`scripts/rank.gd`).

Online play goes through Steam (the Spacewar test app, 480) with the GodotSteam plug-in, which the build
fetches into `addons/godotsteam` (`python tools/fetch_godotsteam.py` when running from source); direct IP host/join
stays as a fallback. Ready-to-play Windows builds: they are on the repo's Releases page (unzip, run
`Liegesworn.exe`). Run locally with Godot 4.5: open the folder in the editor and press Play, or
`godot --headless --script res://tests/run_tests.gd` and `res://tests/matchmaking.gd` for the tests.

Layout: `scripts/sim.gd` (rules, host only), `scripts/map_data.gd` (map), `scripts/net.gd` (lobby/network),
`scripts/game.gd` (match controller), `scripts/world_view.gd` (3D), `scripts/models.gd` (model loading and fitting),
`scripts/rig_anim.gd` (unit animation), `scripts/cloth.gd` (capes, robes and hair), `shaders/terrain.gdshader`, `scripts/hud.gd`, `scripts/camera_rig.gd`,
`scripts/menu.gd`, `scripts/commander.gd` (commander selection, orders, control groups), `scripts/command_card.gd`
(commander interface), `scripts/commander_ai.gd`, `scripts/keybinds.gd` and `scripts/controls_menu.gd` (rebinding),
`tests/run_tests.gd`. Interface icons in `ui/icons/` are rendered from the models with `tools/render_icons.gd`.

## Asset pipeline
Units are built from Quaternius' CC0 character parts (`human-parts/` on the `assets` branch), then given weapons and moves:

```
python tools/art/build_humans.py ../assets-src/human-parts assets/rigged   # outfits and colours: tools/art/humans.json
python tools/art/build_weapons.py assets
godot --headless --import
godot --headless --path . -s tools/bake_moves.gd -- res://anim/units       # moves: tools/art/moves.json
```

The bake turns weapons out of the body frame by frame and prints how much still clips.

`tools/art/` generates concept art through GitHub Actions; `tools/asset-factory/` holds the Colab/Kaggle notebooks for 3D models, rigging and music
(see `tools/asset-factory/SETUP.md`).

Music plays from `audio/music/` (generated with the music factory). `scripts/match_music.gd` reads the match around the player
and picks calm (your faction's theme, `jungle` or `commander`, with rests in between), laning, fight or siege; `scripts/music.gd`
fades between tracks at matched loudness and steps back under big moments.

Sound effects and ambience are cut and layered from CC0 recordings, listed file by file in `audio/sfx/CREDITS.txt` and
`audio/ambience/CREDITS.txt`. `tools/audio/sfx.json` is the recipe: `python tools/audio/build_sfx.py <recordings> audio [sound ...]`
builds them, `python tools/audio/measure.py audio/sfx` checks length, peaks and loudness. In the game `scripts/battle_sound.gd` decides what
is heard, `scripts/sound_bank.gd` sets the mix, `scripts/sfx.gd` shares out the voices, and `tests/sound.gd` plays a stretch of a
match and reports what sounded, what was dropped and the peaks.
The notebooks clone this repo and load their code from `src/`.
