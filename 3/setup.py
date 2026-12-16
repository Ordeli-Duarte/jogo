"""One-time setup: Python deps, PokeAPI data, Godot editor and export templates.

Usage:
    python scripts/setup.py
    python scripts/setup.py --skip-data   # skip the PokeAPI download
"""

import argparse
import os
import shutil
import subprocess
import sys
import tempfile
import urllib.request
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TOOLS = ROOT / "tools"
GODOT_VERSION = "4.3-stable"
RELEASE_URL = f"https://github.com/godotengine/godot/releases/download/{GODOT_VERSION}"
TEMPLATES_FILE = f"Godot_v{GODOT_VERSION}_export_templates.tpz"
TEMPLATES_DIR_NAME = GODOT_VERSION.replace("-", ".")  # "4.3.stable"


def step(title: str) -> None:
    print(f"\n== {title} ==")


def download(url: str, dest: Path) -> None:
    print(f"downloading {url}")
    urllib.request.urlretrieve(url, dest)


def install_python_deps() -> None:
    step("Python deps")
    subprocess.run(
        [sys.executable, "-m", "pip", "install", "-r", str(ROOT / "requirements.txt")],
        check=True,
    )


def fetch_data() -> None:
    step("PokeAPI data")
    subprocess.run([sys.executable, str(ROOT / "scripts" / "fetch_data.py")], check=True)


def copy_data_to_game() -> None:
    step("Copy data into game (Godot reads res://data)")
    source = ROOT / "data"
    target = ROOT / "game" / "data"
    for file in source.rglob("*.json"):
        dest = target / file.relative_to(source)
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy(file, dest)
        print(f"copied {file.relative_to(source)}")


def godot_editor_zip() -> str:
    if sys.platform.startswith("win"):
        return f"Godot_v{GODOT_VERSION}_win64.exe.zip"
    if sys.platform == "darwin":
        return f"Godot_v{GODOT_VERSION}_macos.universal.zip"
    if sys.platform.startswith("linux"):
        return f"Godot_v{GODOT_VERSION}_linux.x86_64.zip"
    raise SystemExit(f"unsupported platform: {sys.platform}")


def find_godot_executable(folder: Path) -> Path:
    if sys.platform.startswith("win"):
        matches = list(folder.rglob("Godot_v*_win64.exe"))
    elif sys.platform == "darwin":
        matches = [p for p in folder.rglob("Godot") if p.parent.name == "MacOS"]
    else:
        matches = list(folder.rglob("Godot_v*_linux.x86_64"))
    if not matches:
        raise SystemExit(f"Godot executable not found in {folder}")
    return matches[0]


def install_godot_editor() -> Path:
    step("Godot editor")
    folder = TOOLS / "godot"
    if folder.exists():
        shutil.rmtree(folder)
    folder.mkdir(parents=True)

    with tempfile.TemporaryDirectory() as tmp:
        archive = Path(tmp) / "godot.zip"
        download(f"{RELEASE_URL}/{godot_editor_zip()}", archive)
        with zipfile.ZipFile(archive) as zf:
            zf.extractall(folder)

    exe = find_godot_executable(folder)
    if not sys.platform.startswith("win"):
        exe.chmod(0o755)
    (TOOLS / "godot_path.txt").write_text(str(exe.resolve()), encoding="utf-8")
    print(f"godot editor: {exe}")
    return exe


def export_templates_dir() -> Path:
    if sys.platform.startswith("win"):
        base = Path(os.environ["APPDATA"]) / "Godot"
    elif sys.platform == "darwin":
        base = Path.home() / "Library" / "Application Support" / "Godot"
    else:
        base = Path(os.environ.get("XDG_DATA_HOME", Path.home() / ".local" / "share")) / "godot"
    return base / "export_templates" / TEMPLATES_DIR_NAME


def install_export_templates() -> None:
    step("Export templates (large download, about 1.3 GB)")
    target = export_templates_dir()
    target.mkdir(parents=True, exist_ok=True)

    with tempfile.TemporaryDirectory() as tmp:
        archive = Path(tmp) / "templates.tpz"
        download(f"{RELEASE_URL}/{TEMPLATES_FILE}", archive)
        extracted = Path(tmp) / "extracted"
        with zipfile.ZipFile(archive) as zf:
            zf.extractall(extracted)
        shutil.copytree(extracted / "templates", target, dirs_exist_ok=True)

    print(f"templates installed in {target}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--skip-data", action="store_true", help="skip the PokeAPI download")
    args = parser.parse_args()

    install_python_deps()
    if not args.skip_data:
        fetch_data()
    copy_data_to_game()
    install_godot_editor()
    install_export_templates()

    step("Done")
    print("Next: python scripts/build.py exe   (or apk)")
    print("Android apk also needs the Android SDK and JDK set in Godot: Editor > Editor Settings > Export > Android.")


if __name__ == "__main__":
    main()
