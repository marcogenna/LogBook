import Foundation

// MARK: - SyncProvider
// Abstract protocol: swap backend by replacing only the provider,
// FlightStore and the entire app remain unchanged.
// Covers both flights and aircraft so every backend keeps full parity.

protocol SyncProvider: Actor {
    var isConfigured: Bool { get }

    // Flights
    func fetchFlights() async throws -> [Flight]
    func save(_ flight: Flight) async throws -> Flight     // insert or update
    func save(flights: [Flight]) async throws              // bulk upsert
    func delete(flightID: UUID) async throws

    // Aircraft
    func fetchAircraft() async throws -> [Aircraft]
    func save(_ aircraft: Aircraft) async throws -> Aircraft   // insert or update
    func save(aircraft: [Aircraft]) async throws              // bulk upsert
    func delete(aircraftID: UUID) async throws
}

// MARK: - SyncBackend
// User-selectable cloud backend, persisted in UserDefaults.

enum SyncBackend: String, CaseIterable, Identifiable {
    case none
    case iCloud
    case supabase

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none:     return "None"
        case .iCloud:   return "iCloud"
        case .supabase: return "Supabase"
        }
    }

    var symbol: String {
        switch self {
        case .none:     return "icloud.slash"
        case .iCloud:   return "icloud"
        case .supabase: return "server.rack"
        }
    }

    static let storageKey = "syncBackend"

    /// Backend currently selected by the user (defaults to `.none`).
    static var current: SyncBackend {
        SyncBackend(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .none
    }
}

// MARK: - DisabledProvider
// No-op provider used when the user chose "None". Keeps everything offline.

actor DisabledProvider: SyncProvider {
    var isConfigured: Bool { false }

    func fetchFlights() async throws -> [Flight] { [] }
    func save(_ flight: Flight) async throws -> Flight { flight }
    func save(flights: [Flight]) async throws {}
    func delete(flightID: UUID) async throws {}

    func fetchAircraft() async throws -> [Aircraft] { [] }
    func save(_ aircraft: Aircraft) async throws -> Aircraft { aircraft }
    func save(aircraft: [Aircraft]) async throws {}
    func delete(aircraftID: UUID) async throws {}
}

// MARK: - SyncError

enum SyncError: LocalizedError {
    case notConfigured
    case iCloudUnavailable
    case httpError(statusCode: Int, body: String)
    case decodingFailed(Error)
    case noData

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Configure a sync backend in Settings."
        case .iCloudUnavailable:
            return "iCloud is not available. Sign in to iCloud in System Settings."
        case .httpError(let code, let body):
            return "HTTP Error \(code): \(body)"
        case .decodingFailed(let err):
            return "Response decoding error: \(err.localizedDescription)"
        case .noData:
            return "No data received from server."
        }
    }
}
