// swiftlint:disable line_length
//
// The coordinate rows below are data, laid out one polygon per line so a shape can be read
// and edited as a unit. They are also the source `android/.../BodyLayout.kt` is a port of,
// so a wrap here becomes a diff against the Kotlin that has nothing to do with anatomy.

import SwiftUI

/// The body map's geometry: a drawn silhouette with muscle groups inset into it, in the
/// manner of an anatomy plate rather than a diagram of boxes.
///
/// All coordinates are normalised (0...1 across, 0...1 down) and scaled to whatever the
/// view is given. Paired muscles are authored once on the right-hand side and mirrored,
/// so the two halves can never drift apart.

/// One muscle group's outline.
struct BodyRegion: Identifiable {
    let id: String              // matches a MuscleGroup id from body.yaml
    let points: [CGPoint]
    let mirrored: Bool

    init(_ id: String, mirrored: Bool = false, _ points: [(CGFloat, CGFloat)]) {
        self.id = id
        self.mirrored = mirrored
        self.points = points.map { CGPoint(x: $0.0, y: $0.1) }
    }

    /// Normalised bounding box, used by tests and hit-testing.
    var bounds: CGRect {
        let xs = points.map(\.x), ys = points.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else {
            return .zero
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

/// A closed shape drawn through its points with Catmull-Rom smoothing, so muscles read as
/// organic bellies rather than polygons.
struct OrganicShape: Shape {
    let points: [CGPoint]
    var mirrored = false

    func path(in rect: CGRect) -> Path {
        let mapped = points.map { point -> CGPoint in
            let x = mirrored ? 1 - point.x : point.x
            return CGPoint(x: rect.minX + x * rect.width, y: rect.minY + point.y * rect.height)
        }
        return Path.smoothClosed(mapped)
    }
}

extension Path {
    /// Closed Catmull-Rom spline through every point, converted to cubic Béziers.
    static func smoothClosed(_ points: [CGPoint], tension: CGFloat = 0.22) -> Path {
        var path = Path()
        guard points.count > 2 else {
            guard let first = points.first else { return path }
            path.move(to: first)
            points.dropFirst().forEach { path.addLine(to: $0) }
            path.closeSubpath()
            return path
        }

        let count = points.count
        path.move(to: points[0])
        for index in 0..<count {
            let previous = points[(index - 1 + count) % count]
            let current = points[index]
            let next = points[(index + 1) % count]
            let following = points[(index + 2) % count]

            let control1 = CGPoint(
                x: current.x + (next.x - previous.x) * tension,
                y: current.y + (next.y - previous.y) * tension
            )
            let control2 = CGPoint(
                x: next.x - (following.x - current.x) * tension,
                y: next.y - (following.y - current.y) * tension
            )
            path.addCurve(to: next, control1: control1, control2: control2)
        }
        path.closeSubpath()
        return path
    }
}

enum BodyLayout {

    /// Right-hand half of the standing figure, head to foot. Mirrored at draw time.
    private static let halfOutline: [(CGFloat, CGFloat)] = [
        (0.500, 0.014),  // crown
        (0.552, 0.030),
        (0.563, 0.072),
        (0.541, 0.106),  // jaw
        (0.532, 0.128),  // neck
        (0.598, 0.146),  // trapezius slope
        (0.663, 0.180),  // deltoid
        (0.692, 0.222),
        (0.699, 0.302),  // elbow
        (0.712, 0.398),
        (0.700, 0.468),  // wrist
        (0.690, 0.512),  // hand
        (0.645, 0.506),
        (0.651, 0.438),
        (0.640, 0.330),
        (0.612, 0.244),
        (0.598, 0.206),  // armpit
        (0.575, 0.302),  // waist
        (0.634, 0.366),  // hip
        (0.646, 0.422),
        (0.601, 0.628),  // knee
        (0.616, 0.702),  // calf
        (0.566, 0.872),  // ankle
        (0.588, 0.928),  // foot
        (0.516, 0.926),
        (0.521, 0.860),
        (0.531, 0.630),
        (0.500, 0.442),  // crotch
    ]

    /// The full silhouette, right half plus its mirror.
    static func silhouette(in size: CGSize) -> Path {
        var points = halfOutline.map { CGPoint(x: $0.0 * size.width, y: $0.1 * size.height) }
        points += halfOutline.reversed().dropFirst().dropLast().map {
            CGPoint(x: (1 - $0.0) * size.width, y: $0.1 * size.height)
        }
        return Path.smoothClosed(points, tension: 0.12)
    }

    static let front: [BodyRegion] = [
        BodyRegion("front_delts", mirrored: true, [
            (0.585, 0.156), (0.634, 0.166), (0.659, 0.202), (0.643, 0.238), (0.604, 0.228), (0.583, 0.190),
        ]),
        // The middle head, outboard of the front delt and slightly above it — the cap of the
        // shoulder. Sits inside the deltoid bulge of the outline, which reaches x=0.663 at
        // this height.
        // Lower than the anatomy suggests. Above y=0.16 the outline is still climbing the
        // trapezius slope from (0.598, 0.146) toward the deltoid at (0.663, 0.180), so a cap
        // drawn at true shoulder height has its top corner off the body. Caught by
        // `BodyMapRenderTests`, same as the serratus.
        BodyRegion("lateral_delts", mirrored: true, [
            (0.600, 0.160), (0.632, 0.166), (0.640, 0.190), (0.622, 0.204), (0.600, 0.188),
        ]),
        // Not mirrored: the neck is one midline structure, not a pair. The outline runs jaw
        // (0.541, 0.106) to neck (0.532, 0.128) to the trapezius slope, so this sits in the
        // column between them.
        BodyRegion("neck", [
            (0.470, 0.112), (0.530, 0.112), (0.534, 0.134), (0.500, 0.144), (0.466, 0.134),
        ]),
        BodyRegion("chest", mirrored: true, [
            (0.505, 0.176), (0.574, 0.172), (0.609, 0.202), (0.598, 0.246), (0.544, 0.256), (0.505, 0.246),
        ]),
        BodyRegion("biceps", mirrored: true, [
            (0.640, 0.238), (0.677, 0.248), (0.684, 0.306), (0.659, 0.326), (0.634, 0.306), (0.632, 0.262),
        ]),
        BodyRegion("forearms", mirrored: true, [
            (0.650, 0.346), (0.689, 0.352), (0.699, 0.420), (0.684, 0.464), (0.659, 0.458), (0.649, 0.400),
        ]),
        BodyRegion("abs", [
            (0.456, 0.272), (0.544, 0.272), (0.552, 0.340), (0.534, 0.378), (0.500, 0.388), (0.466, 0.378), (0.448, 0.340),
        ]),
        // The two structures that were split out of `abs`, drawn inside it and *after* it so
        // the parent does not paint over them — the plate is a ZStack in array order, same
        // rule the cuff shapes follow. The parent still draws, because `core` is still its
        // own member and most of the catalog tags it.
        //
        // Upper column, above the navel: the part of the wall a crunch actually shortens.
        BodyRegion("rectus_abdominis", [
            (0.468, 0.278), (0.532, 0.278), (0.538, 0.318), (0.500, 0.330), (0.462, 0.318),
        ]),
        // A transverse band low across the abdomen, because that is how the TVA runs — a
        // corset rather than a column. Not mirrored: it is one structure crossing the midline.
        BodyRegion("deep_core", [
            (0.462, 0.346), (0.538, 0.346), (0.530, 0.378), (0.500, 0.386), (0.470, 0.378),
        ]),
        BodyRegion("obliques", mirrored: true, [
            (0.552, 0.276), (0.584, 0.292), (0.584, 0.342), (0.559, 0.366), (0.547, 0.320),
        ]),
        // Lateral ribcage, tucked under the chest and above the obliques — where the
        // anatomy plate draws the serratus fingers. Added with the body.yaml group; a
        // group with no region here draws nothing and the map loses it silently.
        //
        // Sits further medial than the anatomy wants it to. The outline runs from the armpit
        // at (0.598, 0.206) to the waist at (0.575, 0.302), so the torso is *narrowing*
        // exactly where the serratus belongs, and the first draft of this shape put its
        // bounding-box centre outside the body by about half a percent of the width.
        // `BodyMapRenderTests` samples the centre column, which is what caught it.
        BodyRegion("serratus", mirrored: true, [
            (0.552, 0.250), (0.585, 0.244), (0.596, 0.266), (0.588, 0.288), (0.562, 0.290), (0.548, 0.272),
        ]),
        BodyRegion("hip_flexors", mirrored: true, [
            (0.506, 0.388), (0.559, 0.378), (0.585, 0.408), (0.559, 0.432), (0.510, 0.428),
        ]),
        BodyRegion("quads", mirrored: true, [
            (0.514, 0.438), (0.585, 0.428), (0.624, 0.474), (0.614, 0.560), (0.584, 0.614), (0.546, 0.620), (0.520, 0.552),
        ]),
        // The foot itself, below the ankle. The outline runs ankle (0.566, 0.872) to foot
        // (0.588, 0.928), so this sits in the narrow column between that edge and the inner
        // one at about x=0.518.
        BodyRegion("feet", mirrored: true, [
            (0.528, 0.882), (0.566, 0.884), (0.578, 0.906), (0.564, 0.920), (0.530, 0.914),
        ]),
        BodyRegion("tibialis", mirrored: true, [
            (0.534, 0.668), (0.574, 0.668), (0.584, 0.752), (0.569, 0.844), (0.546, 0.844), (0.536, 0.752),
        ]),
    ]

    static let back: [BodyRegion] = [
        BodyRegion("traps", [
            (0.442, 0.138), (0.558, 0.138), (0.598, 0.178), (0.544, 0.226), (0.500, 0.236), (0.456, 0.226), (0.402, 0.178),
        ]),
        // The lower fibres, over the medial border of the scapula: a pair hugging the spine,
        // below the upper trap's mass and medial to the cuff shapes, which start at x=0.518.
        // Drawn after `traps` so the larger shape does not paint over it.
        BodyRegion("lower_traps", mirrored: true, [
            (0.502, 0.196), (0.520, 0.200), (0.524, 0.222), (0.510, 0.240), (0.501, 0.220),
        ]),
        BodyRegion("rear_delts", mirrored: true, [
            (0.588, 0.162), (0.636, 0.172), (0.660, 0.206), (0.644, 0.242), (0.606, 0.232), (0.586, 0.196),
        ]),
        // ---- The cuff, over the scapula ----
        //
        // Four small shapes in the space between the trapezius and the rear delt, which is
        // where the scapula is. They are deliberately modest: at this figure size the cuff is
        // a coin, and drawing it larger to be tappable would put it somewhere it isn't.
        //
        // All four stay well inside the torso. The outline runs from the armpit at
        // (0.598, 0.206) to the waist, so anything past about x=0.590 at this height is off
        // the body — see the serratus, which learned that the hard way.
        // The scapula as a whole. This is the parent group and it carries the generic
        // `rotator_cuff` tag — work that loads the cuff as a unit rather than one head — so
        // it heats in its own right and needs a shape. The four heads draw over it.
        BodyRegion("rotator_cuff", mirrored: true, [
            (0.524, 0.174), (0.586, 0.170), (0.594, 0.208), (0.582, 0.242), (0.532, 0.234), (0.518, 0.202),
        ]),
        BodyRegion("supraspinatus", mirrored: true, [
            (0.548, 0.176), (0.580, 0.172), (0.590, 0.186), (0.578, 0.198), (0.550, 0.196),
        ]),
        BodyRegion("infraspinatus", mirrored: true, [
            (0.546, 0.200), (0.582, 0.196), (0.592, 0.210), (0.580, 0.222), (0.548, 0.220),
        ]),
        BodyRegion("teres_minor", mirrored: true, [
            (0.552, 0.224), (0.582, 0.222), (0.590, 0.232), (0.578, 0.242), (0.554, 0.240),
        ]),
        // Anatomically this lines the *front* of the scapula. There is no way to draw that on
        // a front view — the ribcage is in the way — so it sits medial to the others here,
        // which is where it is in depth if not in aspect.
        BodyRegion("subscapularis", mirrored: true, [
            (0.522, 0.198), (0.550, 0.196), (0.556, 0.212), (0.548, 0.226), (0.524, 0.222),
        ]),
        BodyRegion("lats", mirrored: true, [
            (0.546, 0.218), (0.599, 0.228), (0.598, 0.302), (0.558, 0.336), (0.534, 0.300), (0.532, 0.242),
        ]),
        BodyRegion("mid_back", [
            (0.456, 0.228), (0.544, 0.228), (0.552, 0.286), (0.500, 0.302), (0.448, 0.286),
        ]),
        BodyRegion("triceps", mirrored: true, [
            (0.632, 0.238), (0.672, 0.248), (0.681, 0.312), (0.655, 0.332), (0.632, 0.302),
        ]),
        BodyRegion("spinal_erectors", [
            (0.470, 0.302), (0.530, 0.302), (0.536, 0.376), (0.500, 0.392), (0.464, 0.376),
        ]),
        // Superior and lateral to the glute max, which is where the medius actually is —
        // and drawn *before* it, so the larger shape does not paint over it.
        BodyRegion("glute_medius", mirrored: true, [
            (0.556, 0.358), (0.598, 0.362), (0.612, 0.386), (0.590, 0.402), (0.556, 0.390),
        ]),
        BodyRegion("glutes", mirrored: true, [
            (0.506, 0.376), (0.574, 0.372), (0.624, 0.406), (0.619, 0.456), (0.559, 0.470), (0.510, 0.450),
        ]),
        BodyRegion("hamstrings", mirrored: true, [
            (0.516, 0.476), (0.609, 0.470), (0.617, 0.546), (0.589, 0.614), (0.550, 0.620), (0.523, 0.546),
        ]),
        BodyRegion("calves", mirrored: true, [
            (0.531, 0.668), (0.584, 0.668), (0.594, 0.746), (0.574, 0.836), (0.546, 0.836), (0.533, 0.746),
        ]),
    ]
}

// swiftlint:enable line_length
