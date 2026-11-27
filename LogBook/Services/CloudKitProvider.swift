import Foundation
import CloudKit

// MARK: - CloudKitProvider
// Syncs flights and aircraft to the user's PRIVATE iCloud database.
// Zero-config for the user: no URL or key, just a signed-in iCloud account.
//
// Records live in a dedicated CUSTOM zone ("LogBook"). A custom zone lets us
// pull every record via change-token fetching (CKFetchRecordZoneChangesOperation),
// which — unlike CKQuery on the default zone — needs no manually configured
// "queryable" index in the CloudKit schema. The record name equals the model's
// UUID so upsert/delete are addressable without a query.

actor CloudKitProvider: SyncProvider {

    static let containerID = "iCloud.com.logbook.atpl"

    private let container = CKContainer(identifier: containerID)
    private let db: CKDatabase
    private let zoneID = CKRecordZone.ID(zoneName: "LogBook", ownerName: CKCurrentUserDefaultName)
    private var zoneEnsured = false

    init() {
        db = container.privateCloudDatabase
    }

    private enum RecordType {
        static let flight   = "Flight"
        static let aircraft = "Aircraft"
    }

    /// The iCloud backend is "configured" whenever it is selected; account
    /// availability is verified at call time and surfaced as `iCloudUnavailable`.
    var isConfigured: Bool { true }

    // MARK: - Flights

    func fetchFlights() async throws -> [Flight] {
        try await ensureAccount()
        let records = try await fetchZoneRecords()
        return records
            .filter { $0.recordType == RecordType.flight }
            .map(Self.flight(from:))
    }

    func save(_ flight: Flight) async throws -> Flight {
        try await ensureAccount()
        try await upsert(recordType: RecordType.flight, recordName: flight.id.uuidString) {
            Self.apply(flight, to: $0)
        }
        return flight
    }

    func save(flights: [Flight]) async throws {
        guard !flights.isEmpty else { return }
        try await ensureAccount()
        let records = flights.map { f in
            makeRecord(type: RecordType.flight, name: f.id.uuidString) { Self.apply(f, to: $0) }
        }
        try await modify(records)
    }

    func delete(flightID: UUID) async throws {
        try await ensureAccount()
        try await deleteRecord(recordName: flightID.uuidString)
    }

    // MARK: - Aircraft

    func fetchAircraft() async throws -> [Aircraft] {
        try await ensureAccount()
        let records = try await fetchZoneRecords()
        return records
            .filter { $0.recordType == RecordType.aircraft }
            .map(Self.aircraft(from:))
    }

    func save(_ aircraft: Aircraft) async throws -> Aircraft {
        try await ensureAccount()
        try await upsert(recordType: RecordType.aircraft, recordName: aircraft.id.uuidString) {
            Self.apply(aircraft, to: $0)
        }
        return aircraft
    }

    func save(aircraft: [Aircraft]) async throws {
        guard !aircraft.isEmpty else { return }
        try await ensureAccount()
        let records = aircraft.map { a in
            makeRecord(type: RecordType.aircraft, name: a.id.uuidString) { Self.apply(a, to: $0) }
        }
        try await modify(records)
    }

    func delete(aircraftID: UUID) async throws {
        try await ensureAccount()
        try await deleteRecord(recordName: aircraftID.uuidString)
    }

    // MARK: - Account & zone

    private func ensureAccount() async throws {
        let status = try await container.accountStatus()
        guard status == .available else { throw SyncError.iCloudUnavailable }
    }

    /// Create the custom zone if it does not exist yet (idempotent).
    private func ensureZone() async throws {
        if zoneEnsured { return }
        do {
            _ = try await db.save(CKRecordZone(zoneID: zoneID))
        } catch let error as CKError where error.code == .serverRecordChanged {
            // Zone already exists.
        }
        zoneEnsured = true
    }

    // MARK: - Record helpers

    private func recordID(_ name: String) -> CKRecord.ID {
        CKRecord.ID(recordName: name, zoneID: zoneID)
    }

    private func makeRecord(type: String, name: String, apply: (CKRecord) -> Void) -> CKRecord {
        let record = CKRecord(recordType: type, recordID: recordID(name))
        apply(record)
        return record
    }

    /// Upsert a single record: fetch the existing one to preserve its change tag,
    /// or create a new one.
    private func upsert(recordType: String, recordName: String, apply: (CKRecord) -> Void) async throws {
        try await ensureZone()
        let id = recordID(recordName)
        let record: CKRecord
        do {
            record = try await db.record(for: id)
        } catch let error as CKError where error.code == .unknownItem {
            record = CKRecord(recordType: recordType, recordID: id)
        }
        apply(record)
        _ = try await db.save(record)
    }

    /// Bulk upsert in chunks. `.allKeys` overwrites server records without a
    /// prior fetch, so a first full upload of thousands of records is fast.
    private func modify(_ records: [CKRecord]) async throws {
        try await ensureZone()
        let chunkSize = 350   // CloudKit caps a modify operation at 400 records
        var start = 0
        while start < records.count {
            let chunk = Array(records[start ..< min(start + chunkSize, records.count)])
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                let op = CKModifyRecordsOperation(recordsToSave: chunk, recordIDsToDelete: nil)
                op.savePolicy = .allKeys
                op.isAtomic = false
                op.modifyRecordsResultBlock = { result in
                    switch result {
                    case .success:          cont.resume()
                    case .failure(let err): cont.resume(throwing: err)
                    }
                }
                db.add(op)
            }
            start += chunkSize
        }
    }

    private func deleteRecord(recordName: String) async throws {
        try await ensureZone()
        do {
            _ = try await db.deleteRecord(withID: recordID(recordName))
        } catch let error as CKError where error.code == .unknownItem {
            // Already gone — treat as success.
        }
    }

    // MARK: - Fetch all records in the zone (via change tokens, no index needed)

    private func fetchZoneRecords() async throws -> [CKRecord] {
        try await ensureZone()
        var all: [CKRecord] = []
        var token: CKServerChangeToken?
        var moreComing = true

        while moreComing {
            let page = try await fetchChangesPage(token: token)
            all.append(contentsOf: page.records)
            token = page.token
            moreComing = page.moreComing
        }
        return all
    }

    private func fetchChangesPage(
        token: CKServerChangeToken?
    ) async throws -> (records: [CKRecord], token: CKServerChangeToken?, moreComing: Bool) {

        var records: [CKRecord] = []
        var newToken: CKServerChangeToken? = token
        var more = false

        let config = CKFetchRecordZoneChangesOperation.ZoneConfiguration()
        config.previousServerChangeToken = token

        return try await withCheckedThrowingContinuation { cont in
            let op = CKFetchRecordZoneChangesOperation(
                recordZoneIDs: [zoneID],
                configurationsByRecordZoneID: [zoneID: config]
            )
            op.recordWasChangedBlock = { _, result in
                if case .success(let record) = result { records.append(record) }
            }
            op.recordZoneFetchResultBlock = { _, result in
                if case .success(let (serverToken, _, moreComing)) = result {
                    newToken = serverToken
                    more = moreComing
                }
            }
            op.fetchRecordZoneChangesResultBlock = { result in
                switch result {
                case .success:
                    cont.resume(returning: (records, newToken, more))
                case .failure(let error as CKError) where error.code == .zoneNotFound:
                    // Nothing ever saved to the zone yet — no data.
                    cont.resume(returning: ([], nil, false))
                case .failure(let error):
                    cont.resume(throwing: error)
                }
            }
            db.add(op)
        }
    }

    // MARK: - Flight <-> CKRecord

    private static func apply(_ f: Flight, to r: CKRecord) {
        r["date"]                  = f.date as CKRecordValue
        r["departure_place"]       = f.departurePlace as CKRecordValue
        r["departure_time"]        = f.departureTime as CKRecordValue?
        r["arrival_place"]         = f.arrivalPlace as CKRecordValue
        r["arrival_time"]          = f.arrivalTime as CKRecordValue?
        r["aircraft_type"]         = f.aircraftType as CKRecordValue
        r["aircraft_registration"] = f.aircraftRegistration as CKRecordValue
        r["se_single_pilot_time"]  = f.seSinglePilotTime as CKRecordValue
        r["me_single_pilot_time"]  = f.meSinglePilotTime as CKRecordValue
        r["multi_pilot_time"]      = f.multiPilotTime as CKRecordValue
        r["total_flight_time"]     = f.totalFlightTime as CKRecordValue
        r["pic_name"]              = f.picName as CKRecordValue
        r["day_landings"]          = f.dayLandings as CKRecordValue
        r["night_landings"]        = f.nightLandings as CKRecordValue
        r["night_time"]            = f.nightTime as CKRecordValue
        r["ifr_time"]              = f.ifrTime as CKRecordValue
        r["pic_time"]              = f.picTime as CKRecordValue
        r["co_pilot_time"]         = f.coPilotTime as CKRecordValue
        r["dual_time"]             = f.dualTime as CKRecordValue
        r["instructor_time"]       = f.instructorTime as CKRecordValue
        r["fstd_type"]             = f.fstdType as CKRecordValue
        r["fstd_time"]             = f.fstdTime as CKRecordValue
        r["remarks"]               = f.remarks as CKRecordValue
        r["aircraft_category"]     = f.aircraftCategory?.rawValue as CKRecordValue?
        r["crew_role"]             = f.crewRole?.rawValue as CKRecordValue?
        r["updated_at"]            = f.updatedAt as CKRecordValue
    }

    private static func flight(from r: CKRecord) -> Flight {
        Flight(
            id: UUID(uuidString: r.recordID.recordName) ?? UUID(),
            date: r["date"] as? Date ?? Date(),
            departurePlace: r["departure_place"] as? String ?? "",
            departureTime: r["departure_time"] as? Date,
            arrivalPlace: r["arrival_place"] as? String ?? "",
            arrivalTime: r["arrival_time"] as? Date,
            aircraftType: r["aircraft_type"] as? String ?? "",
            aircraftRegistration: r["aircraft_registration"] as? String ?? "",
            seSinglePilotTime: r["se_single_pilot_time"] as? Double ?? 0,
            meSinglePilotTime: r["me_single_pilot_time"] as? Double ?? 0,
            multiPilotTime: r["multi_pilot_time"] as? Double ?? 0,
            totalFlightTime: r["total_flight_time"] as? Double ?? 0,
            picName: r["pic_name"] as? String ?? "",
            dayLandings: r["day_landings"] as? Int ?? 0,
            nightLandings: r["night_landings"] as? Int ?? 0,
            nightTime: r["night_time"] as? Double ?? 0,
            ifrTime: r["ifr_time"] as? Double ?? 0,
            picTime: r["pic_time"] as? Double ?? 0,
            coPilotTime: r["co_pilot_time"] as? Double ?? 0,
            dualTime: r["dual_time"] as? Double ?? 0,
            instructorTime: r["instructor_time"] as? Double ?? 0,
            fstdType: r["fstd_type"] as? String ?? "",
            fstdTime: r["fstd_time"] as? Double ?? 0,
            remarks: r["remarks"] as? String ?? "",
            aircraftCategory: (r["aircraft_category"] as? String).flatMap(AircraftCategory.init(rawValue:)),
            crewRole: (r["crew_role"] as? String).flatMap(CrewRole.init(rawValue:)),
            updatedAt: r["updated_at"] as? Date ?? Date()
        )
    }

    // MARK: - Aircraft <-> CKRecord

    private static func apply(_ a: Aircraft, to r: CKRecord) {
        r["registration"]     = a.registration as CKRecordValue
        r["icao_code"]        = a.icaoCode as CKRecordValue
        r["manufacturer"]     = a.manufacturer as CKRecordValue
        r["model"]            = a.model as CKRecordValue
        r["variant"]          = a.variant as CKRecordValue
        r["serial_number"]    = a.serialNumber as CKRecordValue
        r["engine_type"]      = a.engineType as CKRecordValue
        r["engine_count"]     = a.engineCount as CKRecordValue
        r["mtow"]             = a.mtow as CKRecordValue
        r["first_flight"]     = a.firstFlight as CKRecordValue
        r["is_single_engine"] = (a.isSingleEngine ? 1 : 0) as CKRecordValue
        r["is_multi_engine"]  = (a.isMultiEngine ? 1 : 0) as CKRecordValue
        r["is_multi_pilot"]   = (a.isMultiPilot ? 1 : 0) as CKRecordValue
        r["company"]          = a.company as CKRecordValue
        r["notes"]            = a.notes as CKRecordValue
        r["updated_at"]       = a.updatedAt as CKRecordValue
    }

    private static func aircraft(from r: CKRecord) -> Aircraft {
        Aircraft(
            id: UUID(uuidString: r.recordID.recordName) ?? UUID(),
            registration: r["registration"] as? String ?? "",
            icaoCode: r["icao_code"] as? String ?? "",
            manufacturer: r["manufacturer"] as? String ?? "",
            model: r["model"] as? String ?? "",
            variant: r["variant"] as? String ?? "",
            serialNumber: r["serial_number"] as? String ?? "",
            engineType: r["engine_type"] as? String ?? "",
            engineCount: r["engine_count"] as? Int ?? 0,
            mtow: r["mtow"] as? String ?? "",
            firstFlight: r["first_flight"] as? String ?? "",
            isSingleEngine: (r["is_single_engine"] as? Int ?? 0) != 0,
            isMultiEngine: (r["is_multi_engine"] as? Int ?? 0) != 0,
            isMultiPilot: (r["is_multi_pilot"] as? Int ?? 0) != 0,
            company: r["company"] as? String ?? "",
            notes: r["notes"] as? String ?? "",
            updatedAt: r["updated_at"] as? Date ?? Date()
        )
    }
}
