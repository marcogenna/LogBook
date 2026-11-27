import SwiftUI
import Network

@MainActor
final class FlightStore: ObservableObject {

    // MARK: - Published State

    @Published var flights: [Flight] = []
    @Published var aircraft: [Aircraft] = []
    @Published var isLoading = false
    @Published var isSyncing = false
    @Published var errorMessage: String?
    @Published var lastSyncDate: Date? = nil
    @Published var pendingCount: Int = 0
    @Published var syncBackend: SyncBackend
    @Published var pilotProfile: PilotProfile
    @Published var templates: [FlightTemplate]
    @Published var defaultTemplateID: UUID?

    // MARK: - Private

    private let local = LocalStore.shared
    private var remote: SyncProvider
    private var monitor: NWPathMonitor?
    private var isOnline = false

    // MARK: - Init

    init() {
        flights = local.loadAll().sorted { $0.date > $1.date }
        aircraft = local.loadAircraft().sorted { $0.registration < $1.registration }

        // Resolve the selected backend, migrating existing Supabase users once.
        var backend = SyncBackend.current
        if UserDefaults.standard.string(forKey: SyncBackend.storageKey) == nil {
            let hasSupabase = !(UserDefaults.standard.string(forKey: "supabaseURL") ?? "").isEmpty
            backend = hasSupabase ? .supabase : .none
            UserDefaults.standard.set(backend.rawValue, forKey: SyncBackend.storageKey)
        }
        syncBackend = backend
        remote = Self.makeProvider(backend)

        // Pilot profile: load, or migrate once from the legacy AppStorage keys.
        if let saved = local.loadProfile() {
            pilotProfile = saved
        } else {
            var p = PilotProfile()
            let d = UserDefaults.standard
            p.name = d.string(forKey: "pilotName") ?? ""
            p.defaultPICName = d.string(forKey: "defaultPICName") ?? ""
            let legacyNumber = d.string(forKey: "pilotLicense") ?? ""
            if !legacyNumber.isEmpty {
                p.licenses = [PilotLicense(number: legacyNumber)]
            }
            pilotProfile = p
            local.saveProfile(p)
        }

        // Flight templates: load, or seed defaults on first launch.
        if let saved = local.loadTemplates() {
            templates = saved
        } else {
            templates = FlightTemplate.defaults
            local.saveTemplates(templates)
        }
        defaultTemplateID = UserDefaults.standard.string(forKey: "defaultTemplateID").flatMap(UUID.init)

        pendingCount = local.loadPendingIDs().count + local.loadPendingAircraftIDs().count

        // Instance methods may run only after every stored property is set.
        migrateAircraftIfNeeded()
        startNetworkMonitor()
    }

    // MARK: - Backend selection

    private static func makeProvider(_ backend: SyncBackend) -> SyncProvider {
        switch backend {
        case .none:     return DisabledProvider()
        case .iCloud:   return CloudKitProvider()
        case .supabase: return SupabaseProvider()
        }
    }

    /// Switch the active cloud backend, then push local data and pull remote data.
    /// All local records are queued so a freshly selected (possibly empty) backend
    /// receives the full logbook, not just changes made after the switch.
    func reconfigureBackend(_ backend: SyncBackend) {
        UserDefaults.standard.set(backend.rawValue, forKey: SyncBackend.storageKey)
        syncBackend = backend
        remote = Self.makeProvider(backend)
        errorMessage = nil

        if backend != .none {
            for flight in flights { local.markPending(flight.id) }
            for ac in aircraft { local.markAircraftPending(ac.id) }
            pendingCount = totalPending()
        }

        Task {
            await syncPending()
            await fetchFlights()
        }
    }

    private func totalPending() -> Int {
        local.loadPendingIDs().count + local.loadPendingAircraftIDs().count
    }

    // MARK: - Pilot profile

    func savePilotProfile(_ profile: PilotProfile) {
        var updated = profile
        updated.updatedAt = Date()
        pilotProfile = updated
        local.saveProfile(updated)
    }

    // MARK: - Flight templates

    func saveTemplates(_ list: [FlightTemplate]) {
        templates = list
        local.saveTemplates(list)
        // Clear the default if it was deleted.
        if let id = defaultTemplateID, !list.contains(where: { $0.id == id }) {
            setDefaultTemplate(nil)
        }
    }

    /// Template auto-applied to new flights (configured in Settings).
    var defaultTemplate: FlightTemplate? {
        guard let id = defaultTemplateID else { return nil }
        return templates.first { $0.id == id }
    }

    func setDefaultTemplate(_ id: UUID?) {
        defaultTemplateID = id
        if let id {
            UserDefaults.standard.set(id.uuidString, forKey: "defaultTemplateID")
        } else {
            UserDefaults.standard.removeObject(forKey: "defaultTemplateID")
        }
    }

    /// Normalize aircraft with legacy data (e.g. icaoCode="Airbus A320" → icao="A320", manufacturer="Airbus")
    private func migrateAircraftIfNeeded() {
        var changed = false
        for i in aircraft.indices {
            let raw = aircraft[i].icaoCode
            // If icaoCode contains spaces or more than 4 chars, it's a raw unparsed type
            if raw.contains(" ") || raw.count > 4 {
                let parsed = Self.parseFlightType(raw)
                aircraft[i].icaoCode = parsed.icao
                if aircraft[i].manufacturer.isEmpty { aircraft[i].manufacturer = parsed.manufacturer }
                if aircraft[i].model.isEmpty { aircraft[i].model = parsed.model }
                if aircraft[i].variant.isEmpty { aircraft[i].variant = parsed.variant }
                local.markAircraftPending(aircraft[i].id)
                changed = true
            }
        }
        if changed {
            local.saveAircraft(aircraft)
        }
    }

    // MARK: - Local Save (instant, offline)

    func save(_ flight: Flight) async {
        var updated = flight
        updated.updatedAt = Date()

        if let index = flights.firstIndex(where: { $0.id == flight.id }) {
            flights[index] = updated
        } else {
            flights.append(updated)
            flights.sort { $0.date > $1.date }
        }

        local.saveAll(flights)
        local.markPending(updated.id)
        pendingCount = totalPending()

        if isOnline { Task { await syncPending() } }
    }

    func delete(_ flight: Flight) async {
        flights.removeAll { $0.id == flight.id }
        local.saveAll(flights)

        if isOnline {
            do { try await remote.delete(flightID: flight.id) } catch {
                errorMessage = error.localizedDescription
            }
        }
        // If offline, flight is already removed locally.
        // On next sync the backend won't find it as "pending" to push.
        local.markSynced(flight.id)
        pendingCount = totalPending()
    }

    // MARK: - Fetch (pull from Supabase + merge with local)

    func fetchFlights() async {
        guard await remote.isConfigured else {
            errorMessage = SyncError.notConfigured.errorDescription
            return
        }
        isLoading = true
        defer { isLoading = false }
        errorMessage = nil

        do {
            let remoteFlights = try await remote.fetchFlights()
            mergeRemoteFlights(remoteFlights)
            let remoteAircraft = try await remote.fetchAircraft()
            mergeRemoteAircraft(remoteAircraft)
            lastSyncDate = Date()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Sync now (push pending, then pull remote)

    func syncNow() async {
        await syncPending()
        await fetchFlights()
    }

    // MARK: - Sync pending → active backend

    func syncPending() async {
        guard await remote.isConfigured else { return }
        let pendingFlightIDs = local.loadPendingIDs()
        let pendingAircraftIDs = local.loadPendingAircraftIDs()
        guard !pendingFlightIDs.isEmpty || !pendingAircraftIDs.isEmpty else { return }

        isSyncing = true
        defer { isSyncing = false }
        errorMessage = nil

        let pendingFlights = flights.filter { pendingFlightIDs.contains($0.id) }
        let pendingAircraft = aircraft.filter { pendingAircraftIDs.contains($0.id) }

        do {
            // Upload in chunks so progress is visible and each batch is one round-trip.
            for chunk in pendingFlights.chunked(into: 300) {
                try await remote.save(flights: chunk)
                for f in chunk { local.markSynced(f.id) }
                pendingCount = totalPending()
            }
            for chunk in pendingAircraft.chunked(into: 300) {
                try await remote.save(aircraft: chunk)
                for a in chunk { local.markAircraftSynced(a.id) }
                pendingCount = totalPending()
            }
            if totalPending() == 0 { lastSyncDate = Date() }
        } catch {
            // Records left in pending are retried on the next sync.
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Import (from SQLite or other source)

    func importFlights(_ incoming: [Flight]) {
        var merged = Dictionary(uniqueKeysWithValues: flights.map { ($0.id, $0) })
        for flight in incoming {
            merged[flight.id] = flight
            local.markPending(flight.id)
        }
        flights = merged.values.sorted { $0.date > $1.date }
        local.saveAll(flights)
        pendingCount = totalPending()
        if isOnline { Task { await syncPending() } }
    }

    // MARK: - Aircraft CRUD

    func saveAircraft(_ ac: Aircraft) {
        var updated = ac
        updated.updatedAt = Date()

        if let index = aircraft.firstIndex(where: { $0.id == ac.id }) {
            aircraft[index] = updated
        } else {
            aircraft.append(updated)
        }
        aircraft.sort { $0.registration < $1.registration }
        local.saveAircraft(aircraft)
        local.markAircraftPending(updated.id)
        pendingCount = totalPending()

        if isOnline { Task { await syncPending() } }
    }

    func deleteAircraft(_ ac: Aircraft) {
        aircraft.removeAll { $0.id == ac.id }
        local.saveAircraft(aircraft)

        if isOnline {
            Task {
                do { try await remote.delete(aircraftID: ac.id) } catch {
                    errorMessage = error.localizedDescription
                }
            }
        }
        local.markAircraftSynced(ac.id)
        pendingCount = totalPending()
    }

    /// Extracts unique aircraft from imported flights and adds them to the list.
    func autoPopulateAircraft() -> Int {
        var seen = Set(aircraft.map { $0.registration.uppercased() })
        var added = 0

        // Group flights by registration
        var byReg: [String: [Flight]] = [:]
        for f in flights where !f.aircraftRegistration.isEmpty {
            byReg[f.aircraftRegistration.uppercased(), default: []].append(f)
        }

        for (reg, regFlights) in byReg {
            guard !seen.contains(reg) else { continue }
            seen.insert(reg)

            // Most frequent type for this registration
            let typeCounts = Dictionary(grouping: regFlights, by: { $0.aircraftType })
            let bestType = typeCounts.max(by: { $0.value.count < $1.value.count })?.key ?? ""

            // Parse raw type: "Airbus A320", "A320", "B738", "Cessna 172", etc.
            let parsed = Self.parseFlightType(bestType)

            // Classify SE/ME/MP based on predominant flight times
            let totalSE = regFlights.reduce(0.0) { $0 + $1.seSinglePilotTime }
            let totalME = regFlights.reduce(0.0) { $0 + $1.meSinglePilotTime }
            let totalMP = regFlights.reduce(0.0) { $0 + $1.multiPilotTime }
            let maxTime = max(totalSE, totalME, totalMP)

            let ac = Aircraft(
                registration: reg,
                icaoCode: parsed.icao,
                manufacturer: parsed.manufacturer,
                model: parsed.model,
                variant: parsed.variant,
                isSingleEngine: maxTime > 0 && totalSE == maxTime,
                isMultiEngine:  maxTime > 0 && totalME == maxTime,
                isMultiPilot:   maxTime > 0 && totalMP == maxTime
            )
            aircraft.append(ac)
            local.markAircraftPending(ac.id)
            added += 1
        }

        aircraft.sort { $0.registration < $1.registration }
        local.saveAircraft(aircraft)
        pendingCount = totalPending()
        if isOnline { Task { await syncPending() } }
        return added
    }

    // MARK: - Parsing aircraft type from imported flights

    private static let manufacturerMap: [(keyword: String, name: String)] = [
        ("AIRBUS", "Airbus"),
        ("BOEING", "Boeing"),
        ("CESSNA", "Cessna"),
        ("PIPER", "Piper"),
        ("BEECHCRAFT", "Beechcraft"),
        ("BEECH", "Beechcraft"),
        ("BOMBARDIER", "Bombardier"),
        ("EMBRAER", "Embraer"),
        ("ATR", "ATR"),
        ("DIAMOND", "Diamond"),
        ("PILATUS", "Pilatus"),
        ("DASSAULT", "Dassault"),
        ("GULFSTREAM", "Gulfstream"),
        ("FOKKER", "Fokker"),
        ("SAAB", "Saab"),
        ("DE HAVILLAND", "De Havilland"),
        ("MCDONNELL", "McDonnell Douglas"),
        ("TECNAM", "Tecnam"),
        ("CIRRUS", "Cirrus"),
        ("SOCATA", "Socata"),
        ("ROBIN", "Robin"),
    ]

    /// Mapping common models → ICAO code
    private static let modelToICAO: [String: String] = [
        "A318": "A318", "A319": "A319", "A320": "A320", "A321": "A321",
        "A319NEO": "A19N", "A320NEO": "A20N", "A321NEO": "A21N",
        "A330": "A333", "A340": "A343", "A350": "A359", "A380": "A388",
        "717": "B712",
        "727": "B727", "737": "B738", "747": "B744", "757": "B752",
        "767": "B763", "777": "B772", "787": "B789",
        "B717": "B712",
        "B727": "B727", "B737": "B738", "B738": "B738", "B739": "B739",
        "B747": "B744", "B757": "B752", "B767": "B763",
        "B777": "B772", "B787": "B789",
        "737-800": "B738", "737-900": "B739", "737-700": "B737",
        "747-400": "B744", "747-8": "B748",
        "777-200": "B772", "777-300": "B773", "777-300ER": "B77W",
        "787-8": "B788", "787-9": "B789", "787-10": "B78X",
        "172": "C172", "C172": "C172", "182": "C182", "C182": "C182",
        "152": "C152", "C152": "C152", "150": "C150", "C150": "C150",
        "208": "C208", "C208": "C208",
        "ATR42": "AT43", "ATR72": "AT72", "ATR 42": "AT43", "ATR 72": "AT72",
        "DA40": "DA40", "DA42": "DA42", "DA62": "DA62",
        "PA28": "P28A", "PA34": "PA34", "PA44": "PA44", "PA46": "PA46",
        "PC12": "PC12", "PC24": "PC24",
        "CRJ": "CRJ2", "ERJ": "E145",
        "E170": "E170", "E175": "E175", "E190": "E190", "E195": "E195",
        "F50": "F50", "F70": "F70", "F100": "F100",
        "DASH 8": "DH8D", "Q400": "DH8D",
        "SAAB 340": "SF34", "SAAB 2000": "SB20",
        "SEP": "SEP", "MEP": "MEP", "TMG": "TMG",
    ]

    struct ParsedFlightType {
        var icao: String
        var manufacturer: String
        var model: String
        var variant: String
    }

    /// Parse type strings from flights: "Airbus A320", "A320", "B738", "Cessna 172 Skyhawk", etc.
    static func parseFlightType(_ raw: String) -> ParsedFlightType {
        let upper = raw.trimmingCharacters(in: .whitespaces).uppercased()
        var manufacturer = ""
        var rest = upper

        // 1. Extract manufacturer if present at the start
        for (keyword, name) in manufacturerMap {
            if upper.hasPrefix(keyword) {
                manufacturer = name
                rest = String(upper.dropFirst(keyword.count)).trimmingCharacters(in: .whitespaces)
                break
            }
        }

        // 2. Separate model and variant: "A320-271N" → model="A320", variant="271N"
        let normalized = rest.replacingOccurrences(of: "-", with: " ")
        let parts = normalized.split(separator: " ").map(String.init)

        let modelPart = parts.first ?? rest
        let variant: String
        if parts.count >= 2 {
            variant = parts.dropFirst().joined(separator: "")
        } else {
            variant = ""
        }

        // 3. Look up ICAO code from model
        //    Try "A320" directly first, then full "A320-271N"
        let fullModel = variant.isEmpty ? modelPart : "\(modelPart)-\(variant)"
        let icao = modelToICAO[fullModel]
            ?? modelToICAO[modelPart]
            ?? modelPart  // fallback: use model as ICAO code

        return ParsedFlightType(
            icao: icao,
            manufacturer: manufacturer,
            model: modelPart,
            variant: variant
        )
    }

    /// Find an aircraft by registration (case insensitive)
    func findAircraft(byRegistration reg: String) -> Aircraft? {
        aircraft.first { $0.registration.uppercased() == reg.uppercased() }
    }

    // MARK: - Statistics

    var totals: FlightTotals { FlightTotals(flights: flights) }

    func totals(forYear year: Int) -> FlightTotals {
        FlightTotals(flights: flights.filter {
            Calendar.current.component(.year, from: $0.date) == year
        })
    }

    var availableYears: [Int] {
        Set(flights.map { Calendar.current.component(.year, from: $0.date) })
            .sorted(by: >)
    }

    // MARK: - Private helpers

    private func mergeRemoteFlights(_ remoteFlights: [Flight]) {
        var merged = Dictionary(uniqueKeysWithValues: flights.map { ($0.id, $0) })
        for rf in remoteFlights {
            if let local = merged[rf.id] {
                // Most recent updatedAt wins
                if rf.updatedAt > local.updatedAt { merged[rf.id] = rf }
            } else {
                merged[rf.id] = rf
            }
        }
        flights = merged.values.sorted { $0.date > $1.date }
        local.saveAll(flights)
    }

    private func mergeRemoteAircraft(_ remoteAircraft: [Aircraft]) {
        var merged = Dictionary(uniqueKeysWithValues: aircraft.map { ($0.id, $0) })
        for ra in remoteAircraft {
            if let local = merged[ra.id] {
                // Most recent updatedAt wins
                if ra.updatedAt > local.updatedAt { merged[ra.id] = ra }
            } else {
                merged[ra.id] = ra
            }
        }
        aircraft = merged.values.sorted { $0.registration < $1.registration }
        local.saveAircraft(aircraft)
    }

    private func startNetworkMonitor() {
        let monitor = NWPathMonitor()
        self.monitor = monitor
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let wasOffline = !self.isOnline
                self.isOnline = path.status == .satisfied
                if wasOffline && self.isOnline {
                    await self.syncPending()
                }
            }
        }
        monitor.start(queue: DispatchQueue(label: "net.monitor"))
    }
}

// MARK: - Aggregated Totals

struct FlightTotals {
    let flightCount: Int
    let totalFlightTime: Double
    let multiPilotTime: Double
    let seSinglePilotTime: Double
    let meSinglePilotTime: Double
    let nightTime: Double
    let ifrTime: Double
    let picTime: Double
    let coPilotTime: Double
    let dualTime: Double
    let instructorTime: Double
    let fstdTime: Double
    let dayLandings: Int
    let nightLandings: Int

    init(flights: [Flight]) {
        flightCount       = flights.count
        totalFlightTime   = flights.reduce(0) { $0 + $1.totalFlightTime }
        multiPilotTime    = flights.reduce(0) { $0 + $1.multiPilotTime }
        seSinglePilotTime = flights.reduce(0) { $0 + $1.seSinglePilotTime }
        meSinglePilotTime = flights.reduce(0) { $0 + $1.meSinglePilotTime }
        nightTime         = flights.reduce(0) { $0 + $1.nightTime }
        ifrTime           = flights.reduce(0) { $0 + $1.ifrTime }
        picTime           = flights.reduce(0) { $0 + $1.picTime }
        coPilotTime       = flights.reduce(0) { $0 + $1.coPilotTime }
        dualTime          = flights.reduce(0) { $0 + $1.dualTime }
        instructorTime    = flights.reduce(0) { $0 + $1.instructorTime }
        fstdTime          = flights.reduce(0) { $0 + $1.fstdTime }
        dayLandings       = flights.reduce(0) { $0 + $1.dayLandings }
        nightLandings     = flights.reduce(0) { $0 + $1.nightLandings }
    }
}

// MARK: - Array chunking

extension Array {
    func chunked(into size: Int) -> [[Element]] {
        guard size > 0 else { return [self] }
        return stride(from: 0, to: count, by: size).map {
            Array(self[$0 ..< Swift.min($0 + size, count)])
        }
    }
}
