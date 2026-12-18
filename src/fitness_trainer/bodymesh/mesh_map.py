"""Maps body.yaml group ids to BodyParts3D part ids and a render layer.

See design note 2026-08-31-ft-003-3d-body-map-design.md, decisions D1/D2/D4.
Hand-authored: BodyParts3D names its meshes by FMA id, so this file is the anatomy work of
FT-003, not a generated artifact.

Part ids are the *sided leaves* — `FMA32544` (right supraspinatus) and `FMA32545` (left),
not the unsided concept `FMA9629` (supraspinatus), which is an ontology node the database
ships no mesh for. A paired muscle therefore has two part_ids, merged into one node named
for the `body.yaml` group id.
"""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path

import yaml

MESH_MAP_PATH = Path(__file__).parent / "mesh_map.yaml"


@dataclass
class MeshMapEntry:
    layer: str  # "superficial" | "deep" | "context"
    part_ids: list[str]  # BodyParts3D FMA ids, merged into one mesh for this group
    # Fraction of the mesh's half-width to cut away either side of the midline, for a group whose
    # upstream parts include a sheet that buries a neighbour. 0 keeps the whole shape, which is
    # what every group but `obliques` wants — see `_clip_midline` in build.py.
    clip_midline: float = 0.0


def load_mesh_map(path: Path = MESH_MAP_PATH) -> dict[str, MeshMapEntry]:
    raw = yaml.safe_load(path.read_text())
    return {
        group_id: MeshMapEntry(
            layer=entry["layer"],
            part_ids=list(entry["part_ids"]),
            clip_midline=float(entry.get("clip_midline", 0.0)),
        )
        for group_id, entry in raw.items()
    }
