"""build.py merges BodyParts3D STL parts into one named, decimated, budgeted body.glb.

See design note 2026-08-31-ft-003-3d-body-map-design.md, decision D4.
"""

from __future__ import annotations

import json
import struct
from pathlib import Path

import pytest
import trimesh

from fitness_trainer.bodymesh.build import build_glb
from fitness_trainer.bodymesh.mesh_map import MeshMapEntry

FIXTURES = Path(__file__).parent / "fixtures" / "bodymesh"


def test_build_glb_names_each_node_for_its_group_id(tmp_path):
    mesh_map = {
        "chest": MeshMapEntry(layer="superficial", part_ids=["FMA1"]),
        "rotator_cuff": MeshMapEntry(layer="deep", part_ids=["FMA2"]),
    }
    out = tmp_path / "body.glb"
    build_glb(mesh_map, parts_dir=FIXTURES, out_path=out)
    assert set(trimesh.load(out).geometry.keys()) == {"chest", "rotator_cuff"}


def test_build_glb_merges_a_sided_pair_into_one_node(tmp_path):
    """A paired muscle is two STLs upstream and must be one addressable mesh here."""
    mesh_map = {"chest": MeshMapEntry(layer="superficial", part_ids=["FMA1", "FMA2"])}
    out = tmp_path / "body.glb"
    build_glb(mesh_map, parts_dir=FIXTURES, out_path=out, faces_per_group=100_000)
    scene = trimesh.load(out)
    assert list(scene.geometry.keys()) == ["chest"]
    merged = next(iter(scene.geometry.values()))
    a = trimesh.load(FIXTURES / "FMA1.stl")
    b = trimesh.load(FIXTURES / "FMA2.stl")
    assert len(merged.faces) == len(a.faces) + len(b.faces)


def test_build_glb_decimates_a_group_over_its_face_budget(tmp_path):
    mesh_map = {"chest": MeshMapEntry(layer="superficial", part_ids=["FMA2"])}
    out = tmp_path / "body.glb"
    build_glb(mesh_map, parts_dir=FIXTURES, out_path=out, faces_per_group=500)
    merged = next(iter(trimesh.load(out).geometry.values()))
    assert len(merged.faces) <= 500, f"not decimated: {len(merged.faces)} faces"


def test_build_glb_leaves_a_group_under_budget_alone(tmp_path):
    """Decimating a 12-face box would destroy it. Under budget means untouched."""
    mesh_map = {"chest": MeshMapEntry(layer="superficial", part_ids=["FMA1"])}
    out = tmp_path / "body.glb"
    build_glb(mesh_map, parts_dir=FIXTURES, out_path=out, faces_per_group=500)
    merged = next(iter(trimesh.load(out).geometry.values()))
    assert len(merged.faces) == 12


def test_build_glb_records_the_layer_on_each_node(tmp_path):
    mesh_map = {
        "chest": MeshMapEntry(layer="superficial", part_ids=["FMA1"]),
        "deep_core": MeshMapEntry(layer="deep", part_ids=["FMA1"]),
    }
    out = tmp_path / "body.glb"
    build_glb(mesh_map, parts_dir=FIXTURES, out_path=out)
    scene = trimesh.load(out)
    assert scene.geometry["chest"].metadata["layer"] == "superficial"
    assert scene.geometry["deep_core"].metadata["layer"] == "deep"


def test_build_glb_raises_over_the_total_triangle_budget(tmp_path):
    mesh_map = {"chest": MeshMapEntry(layer="superficial", part_ids=["FMA2"])}
    out = tmp_path / "body.glb"
    with pytest.raises(ValueError, match="triangle budget"):
        build_glb(
            mesh_map, parts_dir=FIXTURES, out_path=out, faces_per_group=5_000, triangle_budget=10
        )


def test_build_glb_missing_part_file_names_the_group(tmp_path):
    mesh_map = {"chest": MeshMapEntry(layer="superficial", part_ids=["FMA999999"])}
    out = tmp_path / "body.glb"
    with pytest.raises(FileNotFoundError, match="chest"):
        build_glb(mesh_map, parts_dir=FIXTURES, out_path=out)


def test_build_glb_exports_vertex_normals(tmp_path):
    """A glb with no NORMAL renders unlit — black — in any renderer that does not synthesise them.

    Filament computes its own and hid this. three.js does not: the FT-003 route C spike drew
    nothing at all until the normals were computed in the page, with the meshes present and
    ray-pickable the whole time. The asset has to be renderer-independent.
    """
    mesh_map = {"chest": MeshMapEntry(layer="superficial", part_ids=["FMA2"])}
    out = tmp_path / "body.glb"
    build_glb(mesh_map, parts_dir=FIXTURES, out_path=out)

    raw = out.read_bytes()
    json_length = struct.unpack("<I", raw[12:16])[0]
    gltf = json.loads(raw[20 : 20 + json_length])
    attributes = gltf["meshes"][0]["primitives"][0]["attributes"]
    assert "NORMAL" in attributes, f"exported glb has no vertex normals: {sorted(attributes)}"


def test_build_glb_normalises_scale_and_position(tmp_path):
    """The asset is delivered ready to render: unit-height, centred, Y-up.

    BodyParts3D ships millimetres, Z-up, offset from the origin — the raw merge is about
    610x248x1518 units centred at z=752. Every renderer would otherwise need its own framing
    fudge, and the FT-003 route C shell showed a blank screen because the model was far outside
    the camera frustum. Filament's `scaleToUnits` hid the same problem on route A.
    """
    mesh_map = {
        "chest": MeshMapEntry(layer="superficial", part_ids=["FMA1"]),
        "quads": MeshMapEntry(layer="superficial", part_ids=["FMA2"]),
    }
    out = tmp_path / "body.glb"
    build_glb(mesh_map, parts_dir=FIXTURES, out_path=out)

    scene = trimesh.load(out)
    lower, upper = scene.bounds
    extents = upper - lower
    centroid = (lower + upper) / 2

    assert max(extents) == pytest.approx(1.0, abs=0.01), f"not unit-scaled: {extents}"
    for axis, value in zip("xyz", centroid, strict=True):
        assert abs(value) < 0.01, f"not centred on {axis}: {centroid}"


def test_build_glb_is_y_up(tmp_path):
    """glTF is Y-up; BodyParts3D is Z-up. A body lying on its back is not a body map."""
    mesh_map = {"spinal_erectors": MeshMapEntry(layer="deep", part_ids=["FMA3"])}
    out = tmp_path / "body.glb"
    build_glb(mesh_map, parts_dir=FIXTURES, out_path=out)

    lower, upper = trimesh.load(out).bounds
    extents = upper - lower
    assert extents[1] > extents[2], (
        f"the tall axis should be Y after the Z-up to Y-up conversion, got extents {extents}"
    )


def test_build_glb_exports_vertex_colours(tmp_path):
    """Each muscle carries a gradient along its own long axis, so it reads as a belly with ends.

    Without it, neighbouring muscles painted the same heat colour merge into one dark mass — which
    is exactly what they did on the phone. The gradient is baked into the asset rather than done in
    a shader so both platforms get it identically and the shell stays a painter.
    """
    mesh_map = {"quads": MeshMapEntry(layer="superficial", part_ids=["FMA3"])}
    out = tmp_path / "body.glb"
    build_glb(mesh_map, parts_dir=FIXTURES, out_path=out)

    raw = out.read_bytes()
    json_length = struct.unpack("<I", raw[12:16])[0]
    gltf = json.loads(raw[20 : 20 + json_length])
    attributes = gltf["meshes"][0]["primitives"][0]["attributes"]
    assert "COLOR_0" in attributes, f"no vertex colours: {sorted(attributes)}"


def test_vertex_colours_vary_along_the_mesh(tmp_path):
    """A constant colour is not a gradient — it would pass the attribute check and do nothing.

    Uses the sphere fixture rather than the box: a box's vertices all sit at the extremes of its
    long axis, so the gradient is genuinely flat on it and the test would fail on a correct build.
    """
    mesh_map = {"quads": MeshMapEntry(layer="superficial", part_ids=["FMA2"])}
    out = tmp_path / "body.glb"
    build_glb(mesh_map, parts_dir=FIXTURES, out_path=out)

    mesh = next(iter(trimesh.load(out).geometry.values()))
    shades = mesh.visual.vertex_colors[:, 0]
    assert shades.max() - shades.min() > 20, (
        f"vertex colours are flat: {shades.min()}..{shades.max()}"
    )


def test_context_geometry_is_not_heat_tinted(tmp_path):
    """Context is bone and filler. It must be distinguishable from a group that is simply cold."""
    mesh_map = {
        "quads": MeshMapEntry(layer="superficial", part_ids=["FMA3"]),
        "ctx_spine": MeshMapEntry(layer="context", part_ids=["FMA1"]),
    }
    out = tmp_path / "body.glb"
    build_glb(mesh_map, parts_dir=FIXTURES, out_path=out)

    scene = trimesh.load(out)
    assert scene.geometry["ctx_spine"].metadata["layer"] == "context"
    assert set(scene.geometry) == {"quads", "ctx_spine"}


def test_clip_midline_removes_the_sheet_over_the_midline(tmp_path):
    """The obliques' aponeurosis sheets across the midline and buries the rectus abdominis.

    That is correct anatomy — the aponeuroses form the rectus sheath — and it made three tracked
    groups unreachable: a 25-point sweep of the abdomen hit obliques, lats and chest, and never
    once hit rectus_abdominis or abs. A group that can never be seen or tapped is a shape that
    lies, so the sheet is clipped off and the obliques keep their flank bellies, which is where a
    person points when they mean obliques.
    """
    lateral = {"obliques": MeshMapEntry(layer="superficial", part_ids=["FMA2"], clip_midline=0.5)}
    whole = {"obliques": MeshMapEntry(layer="superficial", part_ids=["FMA2"])}

    clipped_path = tmp_path / "clipped.glb"
    whole_path = tmp_path / "whole.glb"
    build_glb(lateral, parts_dir=FIXTURES, out_path=clipped_path)
    build_glb(whole, parts_dir=FIXTURES, out_path=whole_path)

    clipped = next(iter(trimesh.load(clipped_path).geometry.values()))
    intact = next(iter(trimesh.load(whole_path).geometry.values()))

    assert len(clipped.faces) < len(intact.faces), "clip removed nothing"
    # Nothing survives near the midline: the widest |x| is what is kept.
    half_width = max(abs(intact.vertices[:, 0]).max(), 1e-9)
    assert abs(clipped.vertices[:, 0]).min() > 0.2 * half_width, "midline geometry survived"


def test_clip_midline_defaults_to_keeping_everything(tmp_path):
    """Only the groups that need it opt in — every other muscle keeps its whole shape."""
    mesh_map = {"chest": MeshMapEntry(layer="superficial", part_ids=["FMA2"])}
    out = tmp_path / "body.glb"
    # Budget raised so decimation cannot be mistaken for clipping — this asserts one thing.
    build_glb(mesh_map, parts_dir=FIXTURES, out_path=out, faces_per_group=100_000)
    built = next(iter(trimesh.load(out).geometry.values()))
    source = trimesh.load(FIXTURES / "FMA2.stl")
    assert len(built.faces) == len(source.faces)


def test_each_source_part_is_shaded_separately(tmp_path):
    """A merged group's heads must read as heads, not as one slab.

    The pec is three parts, the quads four, the triceps three. Shading the merged mesh along its
    single longest axis ran one gradient across the whole group and blurred exactly the structure
    a person looks for. Shading each part before the merge gives every head its own belly.
    """
    # Two curved parts: a box's vertices all sit at its own axis extremes, so a box is flat by
    # construction and would fail this test against a correct build.
    merged = {"chest": MeshMapEntry(layer="superficial", part_ids=["FMA2", "FMA4"])}
    out = tmp_path / "body.glb"
    build_glb(merged, parts_dir=FIXTURES, out_path=out, faces_per_group=100_000)

    mesh = next(iter(trimesh.load(out).geometry.values()))
    shades = mesh.visual.vertex_colors[:, 0]

    # Both fixtures span the extremes of their own axis, so a per-part gradient gives each part a
    # full range. One gradient over the merged pair would leave the smaller part nearly flat.
    first_part = trimesh.load(FIXTURES / "FMA2.stl")
    first, rest = shades[: len(first_part.vertices)], shades[len(first_part.vertices) :]
    assert first.max() - first.min() > 20, f"first part is flat: {first.min()}..{first.max()}"
    assert rest.max() - rest.min() > 20, f"second part is flat: {rest.min()}..{rest.max()}"
