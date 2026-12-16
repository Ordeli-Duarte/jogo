# Pokémon Definitive

Personal open-world Pokémon game. 3D, Legends Arceus-style UI, built with Godot 4.
Targets: Windows (exe) and Android (apk).

## Status

Early stage. Playable test scene with touch and keyboard controls. Data layer in progress.

## Quick start

Requires Python 3.10+ and an internet connection. First setup downloads about 1.5 GB (Godot editor and export templates).

```bash
python scripts/setup.py          # installs deps, PokeAPI data, Godot, export templates
python scripts/build.py exe      # Windows build -> builds/pokemon-definitive.exe
python scripts/build.py apk      # Android build -> builds/pokemon-definitive.apk
```

Open the game in the editor: run Godot, Import `game/project.godot`, press F5.

### World

The world is generated, not hand-drawn:

```bash
python scripts/gen_world.py      # writes data/world/world_01.json (same seed = same world)
```

Change `REGIONS` in `scripts/gen_world.py` to move regions, cities and islands. Or edit the `rows` of the json by hand.

### Android one-time setup

Building the apk needs the Android SDK and a JDK. Set them once in Godot:
Editor > Editor Settings > Export > Android (SDK path, Java path). Godot creates the debug keystore on its own.

Skip the data download with `python scripts/setup.py --skip-data` if you only want the game tools.

## Controls

| Action | PC | Phone |
|---|---|---|
| Move | WASD | Left circle (drag) |
| Look | Mouse | Drag on right side |
| Jump | Space | Round button, bottom right |
| Release mouse | ESC | n/a |

## Project layout

```
pokemon-definitive/
├── data/            # game data (JSON), natures are fixed, species from PokeAPI
├── docs/            # roadmap and data format
├── game/            # Godot 4 project
├── scripts/
│   ├── setup.py     # one-time setup
│   ├── build.py     # exports exe / apk
│   └── fetch_data.py
├── requirements.txt
└── README.md
```

## Notes

- No official game assets (models, sprites, audio) are included. Use original or properly licensed assets only.
- Data source is PokeAPI (open, free). Custom data lives in `data/` and is documented in `docs/DATA_FORMAT.md`.
- Repo is private. Do not redistribute builds that contain copyrighted content.
