import Foundation

// MARK: - Flight Template
// A named set of pre-selected options applied to a new flight, so common
// combinations (category + crew role + aircraft) don't need re-entering.

struct FlightTemplate: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String = ""
    var category: AircraftCategory = .aeroplane
    var crewRole: CrewRole = .pic
    var defaultAircraftType: String = ""      // e.g. "A320"
    var defaultRegistration: String = ""      // e.g. "" (usually left blank)
    var defaultIFR: Bool = false              // pre-tick IFR conditions
    var defaultRemarks: String = ""

    init(id: UUID = UUID(),
         name: String = "",
         category: AircraftCategory = .aeroplane,
         crewRole: CrewRole = .pic,
         defaultAircraftType: String = "",
         defaultRegistration: String = "",
         defaultIFR: Bool = false,
         defaultRemarks: String = "") {
        self.id = id
        self.name = name
        self.category = category
        self.crewRole = crewRole
        self.defaultAircraftType = defaultAircraftType
        self.defaultRegistration = defaultRegistration
        self.defaultIFR = defaultIFR
        self.defaultRemarks = defaultRemarks
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id                  = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name                = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        category            = try c.decodeIfPresent(AircraftCategory.self, forKey: .category) ?? .aeroplane
        crewRole            = try c.decodeIfPresent(CrewRole.self, forKey: .crewRole) ?? .pic
        defaultAircraftType = try c.decodeIfPresent(String.self, forKey: .defaultAircraftType) ?? ""
        defaultRegistration = try c.decodeIfPresent(String.self, forKey: .defaultRegistration) ?? ""
        defaultIFR          = try c.decodeIfPresent(Bool.self, forKey: .defaultIFR) ?? false
        defaultRemarks      = try c.decodeIfPresent(String.self, forKey: .defaultRemarks) ?? ""
    }

    /// A compact label for menus: "Airline PIC · A (MP)".
    var menuLabel: String {
        "\(name.isEmpty ? crewRole.short : name) · \(category.short)"
    }
}

extension FlightTemplate {
    /// Seed templates created on first launch.
    static let defaults: [FlightTemplate] = [
        FlightTemplate(name: "Airline – PIC", category: .aeroplane, crewRole: .pic, defaultIFR: true),
        FlightTemplate(name: "Airline – SIC", category: .aeroplane, crewRole: .sic, defaultIFR: true),
        FlightTemplate(name: "GA – PIC",      category: .aeroplane, crewRole: .pic),
        FlightTemplate(name: "Training – Dual", category: .aeroplane, crewRole: .dual),
        FlightTemplate(name: "Instructing",   category: .aeroplane, crewRole: .instructor),
        FlightTemplate(name: "Helicopter – PIC", category: .helicopter, crewRole: .pic),
    ]
}

// MARK: - Applying a template / role to a flight

extension Flight {
    /// Apply a template's preset options to this flight (does not touch times).
    mutating func apply(_ template: FlightTemplate) {
        aircraftCategory = template.category
        crewRole = template.crewRole
        if !template.defaultAircraftType.isEmpty { aircraftType = template.defaultAircraftType }
        if !template.defaultRegistration.isEmpty { aircraftRegistration = template.defaultRegistration }
        if remarks.isEmpty { remarks = template.defaultRemarks }
    }

    /// Route the total flight time into the function-time field matching the crew role.
    /// Only fills the target field; other function times are left untouched.
    mutating func applyRoleToFunctionTime() {
        guard let role = crewRole, totalFlightTime > 0 else { return }
        switch role {
        case .pic, .picus: picTime = totalFlightTime
        case .sic:         coPilotTime = totalFlightTime
        case .dual:        dualTime = totalFlightTime
        case .instructor:  instructorTime = totalFlightTime
        }
    }
}
