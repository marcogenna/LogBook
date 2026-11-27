import Foundation

// MARK: - Shared domain enums
// Used across pilot profile, aircraft, flights and (later) presets/export.

/// Aircraft category (EASA).
enum AircraftCategory: String, Codable, CaseIterable, Identifiable {
    case aeroplane  = "Aeroplane"
    case helicopter = "Helicopter"
    case glider     = "Glider"
    case tmg        = "TMG"
    case airship    = "Airship"
    case balloon    = "Balloon"

    var id: String { rawValue }

    /// Short code used in compact UI / logbook headers.
    var short: String {
        switch self {
        case .aeroplane:  return "A"
        case .helicopter: return "H"
        case .glider:     return "S"
        case .tmg:        return "TMG"
        case .airship:    return "As"
        case .balloon:    return "B"
        }
    }

    var symbol: String {
        switch self {
        case .aeroplane:  return "airplane"
        case .helicopter: return "helicopter"
        case .glider:     return "paperplane"
        case .tmg:        return "airplane"
        case .airship:    return "sailboat"
        case .balloon:    return "balloon"
        }
    }
}

/// Pilot licence type.
enum LicenseType: String, Codable, CaseIterable, Identifiable {
    case atpl = "ATPL"
    case mpl  = "MPL"
    case cpl  = "CPL"
    case ppl  = "PPL"
    case lapl = "LAPL"
    case spl  = "SPL"
    case bpl  = "BPL"

    var id: String { rawValue }
}

/// Crew position / pilot function on a flight.
enum CrewRole: String, Codable, CaseIterable, Identifiable {
    case pic        = "PIC"
    case sic        = "Co-Pilot (SIC)"
    case picus      = "PICUS"
    case dual       = "Dual"
    case instructor = "Instructor"

    var id: String { rawValue }

    var short: String {
        switch self {
        case .pic:        return "PIC"
        case .sic:        return "SIC"
        case .picus:      return "PICUS"
        case .dual:       return "DUAL"
        case .instructor: return "INSTR"
        }
    }
}

/// Medical certificate class.
enum MedicalClass: String, Codable, CaseIterable, Identifiable {
    case none   = "None"
    case class1 = "Class 1"
    case class2 = "Class 2"
    case lapl   = "LAPL"

    var id: String { rawValue }
}
