"""Merge BodyParts3D STL parts into one named, layered, budgeted body.glb.

See design note 2026-08-31-ft-003-3d-body-map-design.md, decisions D1/D2/D4.

Upstream parts are far too dense to ship: one supraspinatus is ~14k faces, and the full
map is ~116 parts, so the raw merge is roughly a million triangles against a 200k budget.
Each group is therefore decimated to `faces_per_group` after its sided parts are merged —
per group rather than globally, so a small muscle keeps its shape instead of paying for a
large neighbour.
"""

from __future__ import annotations

import argparse
import hashlib
import math
from pathlib import Path

import numpy
import trimesh

from fitness_trainer.bodymesh.mesh_map import MESH_MAP_PATH, MeshMapEntry, load_mesh_map

# 31 groups x 4000 faces is ~124k triangles, inside the 200k budget with room for the
# groups that merge six or eight parts.
FACES_PER_GROUP = 4_000
TRIANGLE_BUDGET = 212_000

# The skull reads as a recognisable shape in a way a generic muscle block doesn't, and the
# uniform per-group budget decimated its ~203k raw faces down to the same 4000 as everything
# else — visibly blocky. It is the one group worth spending the extra triangles on.
FACE_BUDGET_OVERRIDES = {"ctx_skull": 14_000}

# How dark a muscle gets at its tendon ends, as a fraction of its belly. Low enough to separate
# neighbours on a dark ground, high enough that a cold muscle is still visibly one object rather
# than a shape fading out. Tuned by eye against the phone, like the heat ramp itself.
_GRADIENT_FLOOR = 0.55

# A faint reddish "muscle tissue" undertone baked into every non-bone group, so a cold muscle
# reads as tissue rather than the same flat grey as its neighbour. Subtractive on G/B rather than
# additive on R: it darkens rather than saturating, so it survives being multiplied against
# whatever heat colour native paints on top and never competes with the heat ramp for attention.
_RED_UNDERTONE_G = 0.90
_RED_UNDERTONE_B = 0.84

# Per-group brightness jitter, deterministic from the group id. Two adjacent, unrelated muscles
# (rectus_abdominis, obliques) are otherwise the same flat tone at the same heat, and the only
# thing separating them on the plate is the silhouette — easy to lose where they overlap.
_JITTER_MIN = 0.90
_JITTER_MAX = 1.08

# A part never decimates below this, however small its share of the group. A pec head reduced to a
# handful of triangles is a hole, not a saving.
_MIN_PART_FACES = 120


def _load_part(parts_dir: Path, part_id: str, group_id: str) -> trimesh.Trimesh:
    path = parts_dir / f"{part_id}.stl"
    if not path.exists():
        raise FileNotFoundError(f"{group_id}: no part file for part_id {part_id!r} at {path}")
    return trimesh.load(path, force="mesh")


def _clip_midline(mesh: trimesh.Trimesh, fraction: float) -> trimesh.Trimesh:
    """Cut a band out of the middle of a mesh, leaving its two lateral halves.

    The obliques' aponeurosis sheets across the whole anterior abdominal wall and sits three
    thousandths of a unit in front of the rectus abdominis, so every ray cast at the abdomen hit
    `obliques` first: a 25-point sweep found obliques, lats and chest, and never `rectus_abdominis`
    or `abs`. That is faithful anatomy — the aponeuroses *are* the rectus sheath — and it made
    three tracked groups impossible to see or tap.

    The map's job is to answer "is this group recovered", so a shape nobody can reach is worse than
    a shape that is anatomically simplified. The bellies that remain are also where a person points
    when they mean obliques; nobody points at their own midline.
    """
    if fraction <= 0:
        return mesh

    half_width = float(numpy.abs(mesh.vertices[:, 0]).max())
    if half_width <= 0:
        return mesh

    centres = mesh.vertices[mesh.faces].mean(axis=1)
    keep = numpy.abs(centres[:, 0]) >= fraction * half_width
    if not keep.any():
        return mesh

    clipped = mesh.copy()
    clipped.update_faces(keep)
    clipped.remove_unreferenced_vertices()
    return clipped


def _group_jitter(group_id: str) -> float:
    """A deterministic per-group brightness multiplier, so re-running the build is reproducible."""
    digest = hashlib.md5(group_id.encode(), usedforsecurity=False).hexdigest()
    fraction = int(digest[:8], 16) / 0xFFFFFFFF
    return _JITTER_MIN + (_JITTER_MAX - _JITTER_MIN) * fraction


def _shade(mesh: trimesh.Trimesh, group_id: str, tinted: bool) -> None:
    """Bake a belly-to-tendon gradient into the mesh as vertex colours.

    Every muscle is painted one flat heat colour, and on a dark ground a dozen adjacent muscles in
    one flat colour read as a single mass — which is what the first build looked like on the phone.
    A muscle is brightest across its belly and darkens towards the ends where it becomes tendon, so
    shading along each mesh's own longest axis separates neighbours and gives the shape somewhere
    to catch light.

    Baked into the asset rather than done in a shader: both platforms then get it identically, and
    the shell stays a painter that only sets a colour. The renderer multiplies these into the heat
    colour, so this changes shape-reading without touching what the colour *means*.

    `tinted` (every group except bone) adds two more effects the flat grey never had: a reddish
    tissue undertone, and a per-group brightness jitter so two unrelated adjacent muscles — the
    obliques sitting right up against rectus_abdominis — don't read as one shape at the same heat.
    """
    points = mesh.vertices
    spread = points.max(axis=0) - points.min(axis=0)
    axis = int(spread.argmax())
    extent = float(spread[axis])
    if extent <= 0:
        return

    along = (points[:, axis] - points[:, axis].min()) / extent
    # 0 at both ends, 1 across the middle: the belly is the bright part, the ends are tendon.
    belly = 1.0 - numpy.abs(along - 0.5) * 2.0
    shade = _GRADIENT_FLOOR + (1.0 - _GRADIENT_FLOOR) * belly

    colours = numpy.empty((len(points), 4), dtype=numpy.uint8)
    if tinted:
        shade = numpy.clip(shade * _group_jitter(group_id), 0.0, 1.0)
        colours[:, 0] = (shade * 255).astype(numpy.uint8)
        colours[:, 1] = (shade * _RED_UNDERTONE_G * 255).astype(numpy.uint8)
        colours[:, 2] = (shade * _RED_UNDERTONE_B * 255).astype(numpy.uint8)
    else:
        colours[:, :3] = (shade[:, None] * 255).astype(numpy.uint8)
    colours[:, 3] = 255
    mesh.visual = trimesh.visual.ColorVisuals(mesh=mesh, vertex_colors=colours)


def _normalise(scene: trimesh.Scene) -> None:
    """Centre the body on the origin, stand it up the glTF way, and scale it to unit height.

    BodyParts3D ships millimetres, Z-up, and offset from the origin — the raw merge is roughly
    610x248x1518 units centred at z=752. Delivered like that, every renderer needs its own framing
    fudge to see anything, and two of them quietly grew one: Filament's `scaleToUnits` normalised
    it on route A, while the route C shell showed a blank screen because the model sat far outside
    the camera frustum. The asset is normalised here instead, once, so a renderer can point a
    camera at the origin and see a body.
    """
    # Z-up (BodyParts3D) to Y-up (glTF): rotate -90 degrees about X.
    rotation = trimesh.transformations.rotation_matrix(-math.pi / 2, [1, 0, 0])
    scene.apply_transform(rotation)

    lower, upper = scene.bounds
    scene.apply_translation(-(lower + upper) / 2)

    longest = float(max(upper - lower))
    if longest > 0:
        scene.apply_scale(1.0 / longest)


def _feminize_skull(mesh: trimesh.Trimesh) -> None:
    """Narrow the jaw and round off the brow ridge and cheekbones.

    BodyParts3D ships one skeleton — there is no sex-variant skull to swap in — so this is a
    rough, code-only proportion nudge on the merged skull mesh rather than a different
    anatomical model. This runs on the mesh's own local vertices, still in BodyParts3D's
    native Z-up frame (`_normalise`'s Z-up-to-Y-up rotation lives on the scene graph node, not
    baked into vertex data) — so Z is vertical height here, not Y.
    """
    vertices = mesh.vertices.copy()
    lower, upper = vertices.min(axis=0), vertices.max(axis=0)
    height = upper[2] - lower[2]
    if height > 0:
        # 0 at the jaw, 1 at the crown: taper the width in toward the jaw, leave the crown be.
        rise = (vertices[:, 2] - lower[2]) / height
        jaw_taper = numpy.clip(1.0 - rise, 0.0, 1.0)
        width_scale = 1.0 - 0.12 * jaw_taper
        centre_x = (lower[0] + upper[0]) / 2
        vertices[:, 0] = centre_x + (vertices[:, 0] - centre_x) * width_scale
        # Grown up from the jaw/base rather than from the origin, so the neck attachment holds.
        vertices[:, 2] = lower[2] + (vertices[:, 2] - lower[2]) * 1.03
    mesh.vertices = vertices
    # A hand-rolled Laplacian pass (trimesh's own needs scipy, not a dependency here) rounds off
    # the brow ridge, the cheekbones and the jaw angle — the sharpest-reading parts of the raw
    # scan — without needing to know which way the face points.
    _smooth(mesh, lamb=0.5, iterations=4)


def _smooth(mesh: trimesh.Trimesh, lamb: float, iterations: int) -> None:
    """Move each vertex a fraction of the way toward its neighbours' average, `iterations` times."""
    vertices = mesh.vertices.copy()
    neighbours = mesh.vertex_neighbors
    for _ in range(iterations):
        moved = vertices.copy()
        for index, neighbour_indices in enumerate(neighbours):
            if neighbour_indices:
                moved[index] += lamb * (vertices[neighbour_indices].mean(axis=0) - vertices[index])
        vertices = moved
    mesh.vertices = vertices


def _feminize_pelvis(mesh: trimesh.Trimesh) -> None:
    """Widen the pelvis laterally and shallow its front-to-back depth.

    The clearest skeletal sex difference is a broader, shallower pelvis. Scaling around the
    mesh's own centre on X (lateral) and Y (anteroposterior — BodyParts3D's native Z-up frame,
    same axis note as `_feminize_skull`) leaves the vertical axis, and so the hip sockets'
    height, untouched.
    """
    vertices = mesh.vertices.copy()
    centre_x = (vertices[:, 0].min() + vertices[:, 0].max()) / 2
    centre_y = (vertices[:, 1].min() + vertices[:, 1].max()) / 2
    vertices[:, 0] = centre_x + (vertices[:, 0] - centre_x) * 1.08
    vertices[:, 1] = centre_y + (vertices[:, 1] - centre_y) * 0.96
    mesh.vertices = vertices


def build_glb(
    mesh_map: dict[str, MeshMapEntry],
    parts_dir: Path,
    out_path: Path,
    faces_per_group: int = FACES_PER_GROUP,
    triangle_budget: int = TRIANGLE_BUDGET,
) -> None:
    scene = trimesh.Scene()
    total_triangles = 0

    for group_id, entry in mesh_map.items():
        parts = [_load_part(parts_dir, part_id, group_id) for part_id in entry.part_ids]
        group_budget = FACE_BUDGET_OVERRIDES.get(group_id, faces_per_group)
        tinted = entry.layer != "context"

        # Decimate each part to its share of the group's budget, then shade it, then merge.
        #
        # The order matters twice. Decimation discards vertex colours, so shading has to come
        # after it — shading first left every muscle a flat 102. And both have to happen per part
        # rather than per group: one gradient along a merged group's longest axis blurs the pec
        # into a slab, and does the same to the quads, the triceps and the calves, which is
        # exactly the structure a person reads a muscle by.
        total_faces = sum(len(part.faces) for part in parts)
        for index, part in enumerate(parts):
            if total_faces > group_budget:
                share = len(part.faces) / total_faces
                target = max(_MIN_PART_FACES, int(group_budget * share))
                if target < len(part.faces):
                    parts[index] = part.simplify_quadric_decimation(face_count=target)
            _shade(parts[index], group_id, tinted)

        merged = trimesh.util.concatenate(parts) if len(parts) > 1 else parts[0]
        merged = _clip_midline(merged, entry.clip_midline)

        merged.metadata["layer"] = entry.layer
        total_triangles += len(merged.faces)
        scene.add_geometry(merged, node_name=group_id, geom_name=group_id)

    if total_triangles > triangle_budget:
        raise ValueError(
            f"body mesh exceeds triangle budget: {total_triangles} > {triangle_budget}. "
            f"Lower faces_per_group (currently {faces_per_group}) or drop a group."
        )

    _normalise(scene)

    if "ctx_skull" in scene.geometry:
        _feminize_skull(scene.geometry["ctx_skull"])
    if "ctx_pelvis" in scene.geometry:
        _feminize_pelvis(scene.geometry["ctx_pelvis"])

    # `include_normals` is not the default, and its absence is invisible until something renders
    # the asset: a glb carrying only POSITION is shaded unlit — black — by any renderer that does
    # not synthesise normals itself. Filament does, and hid this. three.js does not, and the
    # FT-003 route C spike drew nothing at all until the normals were computed in the page, with
    # the meshes present and ray-pickable the whole time. The asset must not depend on which
    # renderer loads it.
    out_path.write_bytes(trimesh.exchange.gltf.export_glb(scene, include_normals=True))


def main() -> None:
    parser = argparse.ArgumentParser(description="Build body.glb from BodyParts3D parts.")
    parser.add_argument("--parts-dir", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--mesh-map", type=Path, default=MESH_MAP_PATH)
    parser.add_argument("--faces-per-group", type=int, default=FACES_PER_GROUP)
    parser.add_argument("--triangle-budget", type=int, default=TRIANGLE_BUDGET)
    args = parser.parse_args()

    build_glb(
        load_mesh_map(args.mesh_map),
        args.parts_dir,
        args.out,
        args.faces_per_group,
        args.triangle_budget,
    )
    print(f"wrote {args.out}")


if __name__ == "__main__":
    main()
