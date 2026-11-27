import Foundation

// MARK: - Pilot Profile
// Structured licence / rating / medical data for the pilot.
// Persisted locally as JSON. Lenient decoders keep older saved profiles
// readable when new fields are added later.

struct PilotLicense: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var type: LicenseType = .atpl
    var category: AircraftCategory = .aeroplane
    var number: String = ""
    var authority: String = ""        // issuing authority, e.g. "ENAC", "EASA"
    var issueDate: Date? = nil

    init(id: UUID = UUID(),
         type: LicenseType = .atpl,
         category: AircraftCategory = .aeroplane,
         number: String = "",
         authority: String = "",
         issueDate: Date? = nil) {
        self.id = id
        self.type = type
        self.category = category
        self.number = number
        self.authority = authority
        self.issueDate = issueDate
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id        = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        type      = try c.decodeIfPresent(LicenseType.self, forKey: .type) ?? .atpl
        category  = try c.decodeIfPresent(AircraftCategory.self, forKey: .category) ?? .aeroplane
        number    = try c.decodeIfPresent(String.self, forKey: .number) ?? ""
        authority = try c.decodeIfPresent(String.self, forKey: .authority) ?? ""
        issueDate = try c.decodeIfPresent(Date.self, forKey: .issueDate)
    }
}

struct Rating: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String = ""             // e.g. "A320", "IR(A)", "FI(A)"
    var validUntil: Date? = nil

    init(id: UUID = UUID(), name: String = "", validUntil: Date? = nil) {
        self.id = id
        self.name = name
        self.validUntil = validUntil
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id         = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name       = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        validUntil = try c.decodeIfPresent(Date.self, forKey: .validUntil)
    }
}

struct PilotProfile: Codable {
    var name: String = ""
    var defaultPICName: String = ""
    var address: String = ""
    var licenses: [PilotLicense] = []
    var ratings: [Rating] = []
    var medicalClass: MedicalClass = .none
    var medicalValidUntil: Date? = nil
    var updatedAt: Date = Date()

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name              = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        defaultPICName    = try c.decodeIfPresent(String.self, forKey: .defaultPICName) ?? ""
        address           = try c.decodeIfPresent(String.self, forKey: .address) ?? ""
        licenses          = try c.decodeIfPresent([PilotLicense].self, forKey: .licenses) ?? []
        ratings           = try c.decodeIfPresent([Rating].self, forKey: .ratings) ?? []
        medicalClass      = try c.decodeIfPresent(MedicalClass.self, forKey: .medicalClass) ?? .none
        medicalValidUntil = try c.decodeIfPresent(Date.self, forKey: .medicalValidUntil)
        updatedAt         = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }
}

// MARK: - Convenience

extension PilotProfile {
    /// The primary licence (first in the list), if any.
    var primaryLicense: PilotLicense? { licenses.first }

    /// A one-line summary for Settings, e.g. "ATPL(A) · ENAC".
    var summary: String {
        guard let lic = primaryLicense else { return "No licence set" }
        var s = "\(lic.type.rawValue)(\(lic.category.short))"
        if !lic.authority.isEmpty { s += " · \(lic.authority)" }
        return s
    }
}

extension Date {
    /// True if this (expiry) date is in the past.
    var isExpired: Bool { self < Date() }

    /// True if within `days` of expiring (but not yet expired).
    func isExpiring(within days: Int) -> Bool {
        guard !isExpired else { return false }
        let limit = Calendar.current.date(byAdding: .day, value: days, to: Date()) ?? Date()
        return self <= limit
    }
}
