import Foundation

// MARK: - SupabaseProvider
// Uses only URLSession + PostgREST — no external SDK.
// To migrate to self-hosted: just change projectURL in Settings.

actor SupabaseProvider: SyncProvider {

    private static let flightsTable  = "flights"
    private static let aircraftTable = "aircraft"

    // Credentials read at call time (never cached)
    private var projectURL: String { UserDefaults.standard.string(forKey: "supabaseURL") ?? "" }
    private var anonKey: String { Keychain.load(for: Keychain.supabaseAnonKey) ?? "" }

    var isConfigured: Bool {
        !projectURL.isEmpty && !anonKey.isEmpty
    }

    // MARK: - Flights

    func fetchFlights() async throws -> [Flight] {
        try await fetch(from: Self.flightsTable, order: "date.desc")
    }

    func save(_ flight: Flight) async throws -> Flight {
        try await upsert(flight, into: Self.flightsTable)
    }

    func save(flights: [Flight]) async throws {
        try await upsertMany(flights, into: Self.flightsTable)
    }

    func delete(flightID: UUID) async throws {
        try await delete(id: flightID, from: Self.flightsTable)
    }

    // MARK: - Aircraft

    func fetchAircraft() async throws -> [Aircraft] {
        try await fetch(from: Self.aircraftTable, order: "registration.asc")
    }

    func save(_ aircraft: Aircraft) async throws -> Aircraft {
        try await upsert(aircraft, into: Self.aircraftTable)
    }

    func save(aircraft: [Aircraft]) async throws {
        try await upsertMany(aircraft, into: Self.aircraftTable)
    }

    func delete(aircraftID: UUID) async throws {
        try await delete(id: aircraftID, from: Self.aircraftTable)
    }

    // MARK: - Generic REST helpers

    private func fetch<T: Decodable>(from table: String, order: String) async throws -> [T] {
        guard isConfigured else { throw SyncError.notConfigured }
        var components = URLComponents(string: "\(projectURL)/rest/v1/\(table)")!
        components.queryItems = [URLQueryItem(name: "order", value: order)]

        var req = URLRequest(url: components.url!)
        addHeaders(to: &req)
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: req)
        try checkHTTP(response, data)

        do {
            return try JSONDecoder.supabase.decode([T].self, from: data)
        } catch {
            throw SyncError.decodingFailed(error)
        }
    }

    private func upsert<T: Codable>(_ value: T, into table: String) async throws -> T {
        guard isConfigured else { throw SyncError.notConfigured }
        let url = URL(string: "\(projectURL)/rest/v1/\(table)")!

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        addHeaders(to: &req)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        // Upsert: if id already exists, update
        req.setValue("resolution=merge-duplicates", forHTTPHeaderField: "Prefer")
        req.httpBody = try JSONEncoder.supabase.encode(value)

        let (data, response) = try await URLSession.shared.data(for: req)
        try checkHTTP(response, data)

        // Supabase returns an array even for single insert
        do {
            let items = try JSONDecoder.supabase.decode([T].self, from: data)
            return items.first ?? value
        } catch {
            // Some setups return a single object
            if let single = try? JSONDecoder.supabase.decode(T.self, from: data) {
                return single
            }
            return value
        }
    }

    private func upsertMany<T: Encodable>(_ values: [T], into table: String) async throws {
        guard isConfigured else { throw SyncError.notConfigured }
        guard !values.isEmpty else { return }
        let url = URL(string: "\(projectURL)/rest/v1/\(table)")!

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        addHeaders(to: &req)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // Do not return the inserted rows (faster), and upsert on conflict.
        req.setValue("resolution=merge-duplicates,return=minimal", forHTTPHeaderField: "Prefer")
        req.httpBody = try JSONEncoder.supabase.encode(values)

        let (data, response) = try await URLSession.shared.data(for: req)
        try checkHTTP(response, data)
    }

    private func delete(id: UUID, from table: String) async throws {
        guard isConfigured else { throw SyncError.notConfigured }
        var components = URLComponents(string: "\(projectURL)/rest/v1/\(table)")!
        components.queryItems = [URLQueryItem(name: "id", value: "eq.\(id.uuidString)")]

        var req = URLRequest(url: components.url!)
        req.httpMethod = "DELETE"
        addHeaders(to: &req)

        let (data, response) = try await URLSession.shared.data(for: req)
        try checkHTTP(response, data)
    }

    private func addHeaders(to req: inout URLRequest) {
        req.setValue(anonKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(anonKey)", forHTTPHeaderField: "Authorization")
    }

    private func checkHTTP(_ response: URLResponse, _ data: Data) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200...299).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? "(no body)"
            throw SyncError.httpError(statusCode: http.statusCode, body: body)
        }
    }
}
