import Foundation

/// What a set is measured in.
///
/// Three kinds and not two, because "no external load" and "a load with no number" are
/// different facts. A bodyweight plank has nothing to record; a band has something real to
/// record that simply isn't a pound.
enum LoadType: String {
    case weight
    case band
    case bodyweight

    /// Unknown wire values read as `weight` — the shape the set logger was built for, and the
    /// value every row written before this existed carries.
    init(wire: String) { self = LoadType(rawValue: wire) ?? .weight }
}

/// A band's tension, as an ordinal rather than a number.
///
/// **These don't compare across band types.** A medium loop band and a medium flat band are
/// different tensions and the catalog claims no equivalence, which is why a set records which
/// scale it was on as well as where on it. The order here ranks within one scale and means
/// nothing between two.
enum BandTension: String, CaseIterable {
    case xLight = "X_LIGHT"
    case light = "LIGHT"
    case medium = "MEDIUM"
    case heavy = "HEAVY"
    case xHeavy = "X_HEAVY"

    var label: String {
        switch self {
        case .xLight: "Extra light"
        case .light: "Light"
        case .medium: "Medium"
        case .heavy: "Heavy"
        case .xHeavy: "Extra heavy"
        }
    }

    var short: String {
        switch self {
        case .xLight: "XL"
        case .light: "L"
        case .medium: "M"
        case .heavy: "H"
        case .xHeavy: "XH"
        }
    }

    /// Position on the scale, for ranking one band set against another on the same scale.
    var step: Int { Self.allCases.firstIndex(of: self) ?? 0 }

    /// The next band up, or nil at the top — where the honest advance is reps, not tension.
    var next: BandTension? { Self.allCases.dropFirst(step + 1).first }
}
