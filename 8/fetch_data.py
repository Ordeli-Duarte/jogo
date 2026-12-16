"""Fetch Pokémon data from PokeAPI into data/. Slow: a few thousand requests, expect ~10 minutes.

Writes:
  data/pokemon.json  species 1-1025: name, types, base stats, base_experience,
                     capture_rate, learnset (level-up moves of the latest game)
  data/moves.json    every move used in those learnsets (power, accuracy, pp, type, class)
  data/types.json    type chart: for each attacking type, what it hits double / half / not at all

natures.json is written by hand in the repo and is not fetched here.

Usage:
    python scripts/fetch_data.py
"""

import json
import time
from pathlib import Path

import requests

BASE = "https://pokeapi.co/api/v2"
ROOT = Path(__file__).resolve().parent.parent
DATA = ROOT / "data"
GAME_VERSION_GROUP = "scarlet-violet"  # learnsets come from the latest main game
MAX_SPECIES = 1025                     # main species only, no alternate forms
DELAY = 0.05
TYPES = [
    "normal", "fire", "water", "electric", "grass", "ice", "fighting", "poison",
    "ground", "flying", "psychic", "bug", "rock", "ghost", "dragon", "dark", "steel", "fairy",
]

session = requests.Session()


def get(url: str) -> dict:
    last_error = None
    for attempt in range(1, 4):
        try:
            response = session.get(url, timeout=20)
            response.raise_for_status()
            time.sleep(DELAY)
            return response.json()
        except requests.RequestException as error:
            last_error = error
            time.sleep(attempt * 2)
    raise RuntimeError(f"failed: {url}") from last_error


def write(name: str, payload) -> None:
    DATA.mkdir(parents=True, exist_ok=True)
    with (DATA / name).open("w", encoding="utf-8") as file:
        json.dump(payload, file, ensure_ascii=False, indent=1)
    print(f"wrote data/{name}")


def fetch_species(index: int) -> dict:
    pokemon = get(f"{BASE}/pokemon/{index}")
    species = get(f"{BASE}/pokemon-species/{index}")
    learnset = []
    for move in pokemon["moves"]:
        for detail in move["version_group_details"]:
            if detail["version_group"]["name"] != GAME_VERSION_GROUP:
                continue
            if detail["move_learn_method"]["name"] != "level-up":
                continue
            learnset.append({"name": move["move"]["name"], "level": detail["level_learned_at"]})
    return {
        "id": pokemon["id"],
        "name": pokemon["name"],
        "types": [t["type"]["name"] for t in pokemon["types"]],
        "stats": {s["stat"]["name"]: s["base_stat"] for s in pokemon["stats"]},
        "base_experience": pokemon.get("base_experience") or 50,
        "capture_rate": species["capture_rate"],
        "moves": learnset,
    }


def fetch_move(name: str) -> dict:
    move = get(f"{BASE}/move/{name}")
    return {
        "name": move["name"],
        "type": move["type"]["name"],
        "power": move["power"],
        "accuracy": move["accuracy"],
        "pp": move["pp"],
        "damage_class": move["damage_class"]["name"],
    }


def fetch_type(name: str) -> dict:
    relations = get(f"{BASE}/type/{name}")["damage_relations"]
    return {
        "double": [t["name"] for t in relations["double_damage_to"]],
        "half": [t["name"] for t in relations["half_damage_to"]],
        "none": [t["name"] for t in relations["no_damage_to"]],
    }


def main() -> None:
    species = []
    for index in range(1, MAX_SPECIES + 1):
        species.append(fetch_species(index))
        print(f"[species {index}/{MAX_SPECIES}] {species[-1]['name']}")
    write("pokemon.json", species)

    move_names = sorted({m["name"] for s in species for m in s["moves"]})
    moves = {}
    for i, name in enumerate(move_names, start=1):
        moves[name] = fetch_move(name)
        print(f"[move {i}/{len(move_names)}] {name}")
    write("moves.json", moves)

    chart = {}
    for name in TYPES:
        chart[name] = fetch_type(name)
    write("types.json", chart)

    print("done")


if __name__ == "__main__":
    main()
