"""FT-003 mesh_map.yaml must cover every group id in the catalog it builds for.

See design note 2026-08-31-ft-003-3d-body-map-design.md, decisions D1/D2.
"""

from __future__ import annotations

from fitness_trainer.bodymesh.mesh_map import MESH_MAP_PATH, load_mesh_map
from fitness_trainer.loader import load_roadmap

# D1's deep-structure list, named by the `body.yaml` group id that carries each muscle:
# `tibialis` carries tibialis_posterior, `spinal_erectors` carries spinal_stabilizers.
DEEP_IDS = {
    "supraspinatus",
    "infraspinatus",
    "subscapularis",
    "teres_minor",
    "rotator_cuff",
    "deep_core",
    "neck",
    "tibialis",
    "spinal_erectors",
    "hip_flexors",
    "glute_medius",
}


def test_every_body_yaml_group_has_a_mesh_map_entry():
    rm = load_roadmap()
    mesh_map = load_mesh_map(MESH_MAP_PATH)
    missing = {g.id for g in rm.body.groups} - set(mesh_map)
    assert not missing, f"body.yaml groups with no mesh_map.yaml entry: {sorted(missing)}"


def test_mesh_map_has_no_orphan_entries():
    """An id in mesh_map.yaml that body.yaml doesn't define is a stale row, not a feature.

    Context geometry is the exception, and it is namespaced so it cannot be mistaken for one: a
    `ctx_` entry is bone and filler muscle that gives the body its shape, is never heated, never
    picked, and deliberately has no group behind it.
    """
    rm = load_roadmap()
    mesh_map = load_mesh_map(MESH_MAP_PATH)
    trainable = {k for k in mesh_map if not k.startswith("ctx_")}
    orphans = trainable - {g.id for g in rm.body.groups}
    assert not orphans, f"mesh_map.yaml entries with no matching body.yaml group: {sorted(orphans)}"


def test_context_entries_are_namespaced_and_on_the_context_layer():
    """Context geometry must be impossible to confuse with a trainable group."""
    for group_id, entry in load_mesh_map(MESH_MAP_PATH).items():
        if entry.layer == "context":
            assert group_id.startswith("ctx_"), f"{group_id} is context but not namespaced"
        if group_id.startswith("ctx_"):
            assert entry.layer == "context", f"{group_id} is namespaced but on {entry.layer!r}"


def test_context_geometry_exists():
    """The body had visible holes without it — the neck, the hips, the ankles, the hands."""
    context = {k for k, v in load_mesh_map(MESH_MAP_PATH).items() if v.layer == "context"}
    assert context, "no context geometry: the model will have gaps where nothing is trained"


def test_every_entry_has_a_valid_layer():
    for group_id, entry in load_mesh_map(MESH_MAP_PATH).items():
        assert entry.layer in ("superficial", "deep", "context"), (
            f"{group_id}: bad layer {entry.layer!r}"
        )


def test_every_entry_has_at_least_one_part_id():
    for group_id, entry in load_mesh_map(MESH_MAP_PATH).items():
        assert entry.part_ids, f"{group_id}: no part_ids"


def test_part_ids_are_fma_ids():
    """BodyParts3D names its meshes FMA<id>.stl — anything else will not resolve to a file."""
    for group_id, entry in load_mesh_map(MESH_MAP_PATH).items():
        for part_id in entry.part_ids:
            assert part_id.startswith("FMA"), f"{group_id}: {part_id!r} is not an FMA id"
            assert part_id[3:].isdigit(), f"{group_id}: {part_id!r} has a non-numeric FMA id"


def test_deep_structure_groups_are_on_the_deep_layer():
    """D1: these ids must not be folded onto a surface mesh."""
    mesh_map = load_mesh_map(MESH_MAP_PATH)
    for group_id in DEEP_IDS & set(mesh_map):
        assert mesh_map[group_id].layer == "deep", f"{group_id} should be on the deep layer"


def test_no_part_id_is_claimed_by_two_groups():
    """D2: parents own the geometry their children do not. Shared parts reintroduce averaging."""
    seen: dict[str, str] = {}
    for group_id, entry in load_mesh_map(MESH_MAP_PATH).items():
        for part_id in entry.part_ids:
            assert part_id not in seen, (
                f"{part_id} claimed by both {seen[part_id]!r} and {group_id!r} — "
                "parents must exclude their children's parts (decision D2)"
            )
            seen[part_id] = group_id
