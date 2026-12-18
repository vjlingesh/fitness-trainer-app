import SwiftUI

/// What the 3D body map sends across the bridge to its web shell.
///
/// **The page paints; it never computes.** `Theme.heat` is tuned by eye and pinned by
/// `DesignSystemTests`, and `MuscleHeat.shown` is the same compression the 2D plate used — a
/// second implementation of either in JavaScript would be a third copy of the ramp that no test
/// pins, which is the drift `CLAUDE.md` warns about in both repos. So the colour is decided here
/// and the shell only sets it.
enum BodyMeshPayload {
    /// `body.yaml` group id to `#rrggbb`, for every group — heated or not.
    ///
    /// `heat` is raw debt, so it goes through `MuscleHeat.shown` first: the map wants the
    /// compressed value, and clamping instead would cost the ramp its top half (FT-024).
    static func colours(heat: [String: Double], groups: [MuscleGroup]) -> [String: String] {
        var out: [String: String] = [:]
        for group in groups {
            out[group.id] = Theme.heat(MuscleHeat.shown(heat[group.id] ?? 0)).hexString
        }
        return out
    }

    /// Sorted, so an unchanged payload serialises identically and a repaint that changes nothing
    /// is recognisable as such.
    static func json(_ colours: [String: String]) -> String {
        let body = colours.keys.sorted()
            .map { "\"\($0)\":\"\(colours[$0] ?? "")\"" }
            .joined(separator: ",")
        return "{\(body)}"
    }

    /// The structures hidden until the deep layer is asked for — spec decision D1. These are the
    /// ids with no honest surface representation: the cuff heads, the TVA, the psoas, the glute
    /// medius. Folding them onto a surface mesh is what FT-023's split existed to stop.
    static func deepGroupIds(groups: [MuscleGroup]) -> [String] {
        groups.map(\.id).filter(deepIds.contains).sorted()
    }

    private static let deepIds: Set<String> = [
        "supraspinatus", "infraspinatus", "subscapularis", "teres_minor", "rotator_cuff",
        "deep_core", "neck", "tibialis", "spinal_erectors", "hip_flexors", "glute_medius",
    ]
}

extension Color {
    /// `#rrggbb`, for handing a colour to the body map's web shell.
    ///
    /// The shell takes a CSS colour string; this is the only place a `Theme` colour is converted
    /// into one, so the ramp stays the single source of truth.
    var hexString: String {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        UIColor(self).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return String(
            format: "#%02x%02x%02x",
            Int((red * 255).rounded()),
            Int((green * 255).rounded()),
            Int((blue * 255).rounded())
        )
    }
}
