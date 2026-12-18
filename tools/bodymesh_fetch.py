"""Download the BodyParts3D STL files this repo's mesh_map.yaml references.

Run once before `python -m fitness_trainer.bodymesh.build`. Source and licence:
src/fitness_trainer/bodymesh/LICENSE-ASSETS.md

The mirror ships binary STL named FMA<id>.stl, converted from the project's original OBJ —
the plain-text OBJ files were too large for a git host. Only sided leaves have a mesh: the
unsided concept (FMA9629 "supraspinatus") is an ontology node and 404s.
"""

from __future__ import annotations

import urllib.request
from pathlib import Path

from fitness_trainer.bodymesh.mesh_map import MESH_MAP_PATH, load_mesh_map

PARTS_DIR = Path(__file__).parent.parent / "assets" / "bodymesh_parts"
MIRROR_BASE = (
    "https://raw.githubusercontent.com/Kevin-Mattheus-Moerman/BodyParts3D/"
    "main/assets/BodyParts3D_data/stl"
)


def main() -> None:
    PARTS_DIR.mkdir(parents=True, exist_ok=True)
    mesh_map = load_mesh_map(MESH_MAP_PATH)
    part_ids = sorted({p for entry in mesh_map.values() for p in entry.part_ids})
    for index, part_id in enumerate(part_ids, start=1):
        dest = PARTS_DIR / f"{part_id}.stl"
        if dest.exists():
            continue
        url = f"{MIRROR_BASE}/{part_id}.stl"
        print(f"[{index}/{len(part_ids)}] {part_id}", flush=True)
        urllib.request.urlretrieve(url, dest)  # noqa: S310 - hardcoded, trusted mirror

    print(f"{len(part_ids)} parts in {PARTS_DIR}")


if __name__ == "__main__":
    main()
