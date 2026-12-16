"""Generate data/world/world_01.json: an original world with a mainland, islands,
cities, roads, tall grass, and sea routes between ports.

Usage:
    python scripts/gen_world.py

The same SEED always gives the same world. Change REGIONS to move things around.
Names, layout and shapes are original. Regions have an "era" number (1 = oldest)
to keep the chronological idea, but they are spread around the map, not in a line.
"""

import json
import math
import random
from collections import deque
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "data" / "world" / "world_01.json"

W, H = 120, 90
SEED = 7
TILE = 2.0

REGIONS = [
    {"name": "Verdemar", "theme": "forest", "era": 1, "cx": 26, "cy": 26, "r": 20, "city": "Vila Musgo"},
    {"name": "Monte Brisa", "theme": "mountain", "era": 2, "cx": 60, "cy": 20, "r": 16, "city": "Pico Vento"},
    {"name": "Ilha Clara", "theme": "coast", "era": 3, "cx": 102, "cy": 16, "r": 12, "city": "Porto Clara"},
    {"name": "Vale Sereno", "theme": "forest", "era": 4, "cx": 56, "cy": 50, "r": 15, "city": "Vila Serra"},
    {"name": "Deserto Brasa", "theme": "desert", "era": 5, "cx": 22, "cy": 70, "r": 15, "city": "Dunas Brasa"},
    {"name": "Ilha Gelo", "theme": "snow", "era": 6, "cx": 104, "cy": 52, "r": 13, "city": "Neve Alta"},
    {"name": "Arquipelago Sol", "theme": "tropical", "era": 7, "cx": 92, "cy": 78, "r": 12, "city": "Sol Nascente"},
    {"name": "Ilha Vulcao", "theme": "volcanic", "era": 8, "cx": 50, "cy": 82, "r": 9, "city": "Cinza Fria"},
]

AMP = {"forest": 1.5, "mountain": 6.0, "coast": 0.6, "desert": 1.0, "snow": 2.0, "tropical": 1.2, "volcanic": 5.0}

# city footprint, relative to the city center (cx, cy)
HOUSES = [(-6, -4), (0, -4), (-3, 2)]  # top-left corner of each 3x3 house
HOUSE_KINDS = ["center", "shop", "gym"]  # same order as HOUSES
ROAD_DY = 6                            # road row, below the center
CITY_HALF_W = 7
CITY_HALF_H = 6


def value_noise(rnd, w, h, step):
    gw, gh = w // step + 2, h // step + 2
    lattice = [[rnd.random() for _ in range(gw)] for _ in range(gh)]
    out = [[0.0] * w for _ in range(h)]
    for y in range(h):
        for x in range(w):
            gx, gy = x / step, y / step
            x0, y0 = int(gx), int(gy)
            tx, ty = gx - x0, gy - y0
            tx = tx * tx * (3 - 2 * tx)
            ty = ty * ty * (3 - 2 * ty)
            a = lattice[y0][x0]
            b = lattice[y0][x0 + 1]
            c = lattice[y0 + 1][x0]
            d = lattice[y0 + 1][x0 + 1]
            out[y][x] = (a * (1 - tx) + b * tx) * (1 - ty) + (c * (1 - tx) + d * tx) * ty
    return out


def in_bounds(x, y):
    return 0 <= x < W and 0 <= y < H


def neighbors4(x, y):
    for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
        nx, ny = x + dx, y + dy
        if in_bounds(nx, ny):
            yield nx, ny


def flood(comp, owner, sx, sy, label):
    queue = deque([(sx, sy)])
    comp[sy][sx] = label
    while queue:
        x, y = queue.popleft()
        for nx, ny in neighbors4(x, y):
            if owner[ny][nx] >= 0 and comp[ny][nx] == -1:
                comp[ny][nx] = label
                queue.append((nx, ny))


def land_path(start, goal, owner, grid):
    """BFS over land tiles that are not houses, doors or sea."""
    prev = {start: None}
    queue = deque([start])
    while queue:
        cur = queue.popleft()
        if cur == goal:
            break
        for nx, ny in neighbors4(*cur):
            if (nx, ny) in prev or owner[ny][nx] < 0 or grid[ny][nx] in "HD~":
                continue
            prev[(nx, ny)] = cur
            queue.append((nx, ny))
    if goal not in prev:
        return None
    path, cur = [], goal
    while cur is not None:
        path.append(cur)
        cur = prev[cur]
    return path


def is_coast(x, y, owner, grid):
    if owner[y][x] < 0 or grid[y][x] not in ".=":
        return False
    for nx, ny in neighbors4(x, y):
        if grid[ny][nx] == "~":
            return True
    return False


def find_city_spot(reg, index, owner):
    """Closest tile to the region center where the whole city rectangle is land."""
    candidates = []
    for y in range(H):
        for x in range(W):
            if owner[y][x] != index:
                continue
            d = math.hypot(x - reg["cx"], y - reg["cy"])
            candidates.append((d, x, y))
    candidates.sort()
    for _, x, y in candidates:
        if x - CITY_HALF_W < 0 or x + CITY_HALF_W >= W or y - CITY_HALF_H < 0 or y + CITY_HALF_H >= H:
            continue
        if all(owner[yy][xx] >= 0 for yy in range(y - CITY_HALF_H, y + CITY_HALF_H + 1)
               for xx in range(x - CITY_HALF_W, x + CITY_HALF_W + 1)):
            return x, y
    return None


def place_city(grid, cx, cy):
    """Returns the doors as (x, y, kind). Kinds follow HOUSE_KINDS."""
    doors = []
    for (hx, hy), kind in zip(HOUSES, HOUSE_KINDS):
        x0, y0 = cx + hx, cy + hy
        for yy in range(y0, y0 + 3):
            for xx in range(x0, x0 + 3):
                grid[yy][xx] = "H"
        dx, dy = x0 + 1, y0 + 3
        grid[dy][dx] = "D"
        doors.append((dx, dy, kind))
    road_y = cy + ROAD_DY
    for x in range(cx - CITY_HALF_W, cx + CITY_HALF_W + 1):
        if grid[road_y][x] not in "HD":
            grid[road_y][x] = "="
    for dx, dy, _ in doors:
        for yy in range(dy + 1, road_y):
            if grid[yy][dx] in ".TGR":
                grid[yy][dx] = "="
    return doors


def main():
    rnd = random.Random(SEED)
    noise = value_noise(rnd, W, H, 9)

    owner = [[-1] * W for _ in range(H)]
    heights = [[-1] * W for _ in range(H)]
    for y in range(H):
        for x in range(W):
            best, best_d = -1, 9.0
            for i, reg in enumerate(REGIONS):
                d = math.hypot(x - reg["cx"], y - reg["cy"]) / reg["r"]
                wobble = (noise[y][x] - 0.5) * 0.5
                if d + wobble < 1.0 and d < best_d:
                    best, best_d = i, d
            if best >= 0:
                owner[y][x] = best
                amp = AMP[REGIONS[best]["theme"]]
                falloff = max(0.0, 1.0 - best_d)
                h = amp * falloff ** 0.8 * (0.6 + 0.4 * noise[y][x])
                heights[y][x] = max(0, round(h))

    # base terrain: trees, rocks, tall grass by theme
    grid = [["~"] * W for _ in range(H)]
    for y in range(H):
        for x in range(W):
            if owner[y][x] < 0:
                continue
            theme = REGIONS[owner[y][x]]["theme"]
            roll = rnd.random()
            ch = "."
            if theme in ("forest", "tropical") and roll < 0.32:
                ch = "T"
            elif theme == "coast" and roll < 0.08:
                ch = "T"
            elif theme in ("mountain", "volcanic") and heights[y][x] >= 3 and roll < 0.2:
                ch = "R"
            elif theme in ("desert", "snow") and roll < 0.04:
                ch = "R"
            if ch == "." and noise[y][x] > 0.66 and theme in ("forest", "tropical", "coast"):
                ch = "G"
            grid[y][x] = ch

    # islands and mainland: connected land pieces
    comp = [[-1] * W for _ in range(H)]
    label = 0
    for y in range(H):
        for x in range(W):
            if owner[y][x] >= 0 and comp[y][x] == -1:
                flood(comp, owner, x, y, label)
                label += 1

    # cities
    cities = []  # dicts: name, cx, cy, comp
    doors_out = []  # {col, row, kind, region, city}, read by the game to open each building
    npcs_out = []   # {col, row, name, lines}, residents standing in each city
    for i, reg in enumerate(REGIONS):
        spot = find_city_spot(reg, i, owner)
        if spot is None:
            print(f"no room for city in {reg['name']}, skipped")
            continue
        cx, cy = spot
        for dx, dy, kind in place_city(grid, cx, cy):
            doors_out.append({"col": dx, "row": dy, "kind": kind, "region": reg["name"], "city": reg["city"]})
        # resident: stands on open ground, a little off the road
        nx, ny = cx + 4, cy + 2
        if grid[ny][nx] in "TRG":
            grid[ny][nx] = "."
        npcs_out.append({
            "col": nx, "row": ny, "region": reg["name"], "city": reg["city"],
            "name": f"Morador de {reg['city']}",
            "lines": [f"Bem-vindo a {reg['city']}!", "Os prédios aqui têm portas para os serviços da cidade."],
        })
        cities.append({"name": reg["city"], "cx": cx, "cy": cy, "comp": comp[cy][cx], "region": i})

    # land roads: each city links to its nearest city on the same piece of land
    linked = set()
    for a, ca in enumerate(cities):
        same = [(math.hypot(ca["cx"] - cb["cx"], ca["cy"] - cb["cy"]), b)
                for b, cb in enumerate(cities) if b != a and cb["comp"] == ca["comp"]]
        if not same:
            continue
        _, b = min(same)
        key = tuple(sorted((a, b)))
        if key in linked:
            continue
        linked.add(key)
        cb = cities[b]
        start = (ca["cx"], ca["cy"] + ROAD_DY)
        goal = (cb["cx"], cb["cy"] + ROAD_DY)
        path = land_path(start, goal, owner, grid)
        if path:
            for x, y in path:
                if grid[y][x] in ".TGR":
                    grid[y][x] = "="

    # ports: nearest coast tile of each city, then sea routes between islands
    ports = []
    for ci, city in enumerate(cities):
        best = None
        for y in range(H):
            for x in range(W):
                if comp[y][x] != city["comp"] or not is_coast(x, y, owner, grid):
                    continue
                d = math.hypot(x - city["cx"], y - city["cy"])
                if best is None or d < best[0]:
                    best = (d, x, y)
        if best is None:
            continue
        _, x, y = best
        grid[y][x] = "P"
        ports.append({"city": ci, "x": x, "y": y, "comp": city["comp"]})

    candidates = []
    for a in range(len(ports)):
        for b in range(a + 1, len(ports)):
            pa, pb = ports[a], ports[b]
            if pa["comp"] != pb["comp"]:
                d = math.hypot(pa["x"] - pb["x"], pa["y"] - pb["y"])
                candidates.append((d, a, b))
    candidates.sort()
    used = set()
    pairs = []
    for _, a, b in candidates:
        if a in used or b in used:
            continue
        used.add(a)
        used.add(b)
        pairs.append((a, b))

    port_list = []
    for a, b in pairs:
        for me, other in ((a, b), (b, a)):
            p = ports[me]
            port_list.append({
                "id": f"port_{me}",
                "col": p["x"],
                "row": p["y"],
                "to": f"port_{other}",
                "label": f"Barco para {cities[ports[other]['city']]['name']}",
            })
    kept = {i for pair in pairs for i in pair}
    for i, p in enumerate(ports):
        if i not in kept:
            grid[p["y"]][p["x"]] = "="

    # spawn on the road of the first city
    if cities:
        sx, sy = cities[0]["cx"], cities[0]["cy"] + ROAD_DY
        grid[sy][sx] = "S"

    # zones: regions first, then cities (cities win when the player is inside both)
    zones = []
    for reg in REGIONS:
        zones.append({
            "name": reg["name"], "kind": "region", "theme": reg["theme"], "era": reg["era"],
            "col": max(0, reg["cx"] - reg["r"]), "row": max(0, reg["cy"] - reg["r"]),
            "w": reg["r"] * 2, "h": reg["r"] * 2,
        })
    for city in cities:
        zones.append({
            "name": city["name"], "kind": "city", "theme": "city", "era": None,
            "col": city["cx"] - CITY_HALF_W, "row": city["cy"] - CITY_HALF_H,
            "w": CITY_HALF_W * 2 + 1, "h": CITY_HALF_H * 2 + 1,
        })

    data = {
        "name": "World 01 (original)",
        "note": "Generated by scripts/gen_world.py. Edit rows by hand if you like.",
        "tile_size": TILE,
        "width": W,
        "height": H,
        "legend": {
            ".": "grass", "=": "path", "S": "spawn", "G": "tall grass (encounters)",
            "T": "tree (solid)", "R": "rock (solid)", "~": "sea", "H": "house wall (solid)",
            "D": "door (walk onto it to enter)", "P": "dock (port, travel by sea)",
        },
        "heights": heights,
        "rows": ["".join(row) for row in grid],
        "zones": zones,
        "ports": port_list,
        "doors": doors_out,
        "npcs": npcs_out,
    }
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(data, ensure_ascii=False), encoding="utf-8")
    print(f"wrote {OUT}")
    print(f"cities: {len(cities)}  land pieces: {label}  sea routes: {len(pairs)}  unlinked docks: {len(ports) - len(kept)}")


if __name__ == "__main__":
    main()
