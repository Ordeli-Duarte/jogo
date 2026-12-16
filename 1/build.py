"""Export game builds with the Godot CLI. Run scripts/setup.py first.

Usage:
    python scripts/build.py exe    # Windows -> builds/pokemon-definitive.exe
    python scripts/build.py apk    # Android -> builds/pokemon-definitive.apk
    python scripts/build.py all
"""

import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
GAME = ROOT / "game"
BUILDS = ROOT / "builds"

TARGETS = {
    "exe": ("Windows Desktop", "pokemon-definitive.exe"),
    "apk": ("Android", "pokemon-definitive.apk"),
}


def godot_path() -> str:
    marker = ROOT / "tools" / "godot_path.txt"
    if not marker.exists():
        raise SystemExit("Godot not found. Run: python scripts/setup.py")
    return marker.read_text(encoding="utf-8").strip()


def export(target: str) -> None:
    preset, filename = TARGETS[target]
    BUILDS.mkdir(exist_ok=True)
    output = (BUILDS / filename).resolve()
    print(f"exporting '{preset}' -> {output}")

    # debug export: Godot signs with its own debug key, no keystore needed
    command = [
        godot_path(), "--headless", "--path", str(GAME),
        "--export-debug", preset, str(output),
    ]
    result = subprocess.run(command)
    if result.returncode != 0:
        if target == "apk":
            print("\nApk failed. Check Android SDK and JDK in Godot: Editor > Editor Settings > Export > Android.")
        raise SystemExit(result.returncode)
    print(f"done: {output}")


def main() -> None:
    if len(sys.argv) != 2 or sys.argv[1] not in ("exe", "apk", "all"):
        raise SystemExit(__doc__)
    choice = sys.argv[1]
    targets = ["exe", "apk"] if choice == "all" else [choice]
    for target in targets:
        export(target)


if __name__ == "__main__":
    main()
