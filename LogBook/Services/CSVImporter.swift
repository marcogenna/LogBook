import Foundation

// MARK: - CSV Importer
// Generic CSV → [Flight] with user-driven column mapping and per-row errors.

/// A Flight field that can be mapped from a CSV column.
enum FlightField: String, CaseIterable, Identifiable {
    case date
    case departurePlace, departureTime
    case arrivalPlace, arrivalTime
    case aircraftType, aircraftRegistration
    case totalFlightTime
    case picName
    case dayLandings, nightLandings
    case nightTime, ifrTime
    case picTime, coPilotTime, dualTime, instructorTime
    case seSinglePilotTime, meSinglePilotTime, multiPilotTime
    case fstdTime, remarks

    var id: String { rawValue }

    var label: String {
        switch self {
        case .date:                 return "Date"
        case .departurePlace:       return "Departure (ICAO)"
        case .departureTime:        return "Departure time"
        case .arrivalPlace:         return "Arrival (ICAO)"
        case .arrivalTime:          return "Arrival time"
        case .aircraftType:         return "Aircraft type"
        case .aircraftRegistration: return "Registration"
        case .totalFlightTime:      return "Total time"
        case .picName:              return "PIC name"
        case .dayLandings:          return "Day landings"
        case .nightLandings:        return "Night landings"
        case .nightTime:            return "Night time"
        case .ifrTime:              return "IFR time"
        case .picTime:              return "PIC time"
        case .coPilotTime:          return "Co-pilot time"
        case .dualTime:             return "Dual time"
        case .instructorTime:       return "Instructor time"
        case .seSinglePilotTime:    return "SE single-pilot"
        case .meSinglePilotTime:    return "ME single-pilot"
        case .multiPilotTime:       return "Multi-pilot"
        case .fstdTime:             return "Simulator (FSTD)"
        case .remarks:              return "Remarks"
        }
    }

    /// Minimum set required to form a valid flight.
    var isRequired: Bool {
        self == .date || self == .aircraftType || self == .totalFlightTime
    }

    enum Kind { case date, time, hours, int, text }

    var kind: Kind {
        switch self {
        case .date:                               return .date
        case .departureTime, .arrivalTime:        return .time
        case .totalFlightTime, .nightTime, .ifrTime, .picTime, .coPilotTime,
             .dualTime, .instructorTime, .seSinglePilotTime, .meSinglePilotTime,
             .multiPilotTime, .fstdTime:          return .hours
        case .dayLandings, .nightLandings:        return .int
        default:                                  return .text
        }
    }

    /// Header keywords used to auto-detect the matching CSV column.
    var aliases: [String] {
        switch self {
        case .date:                 return ["date", "data", "giorno"]
        case .departurePlace:       return ["from", "dep", "departure", "partenza", "origin", "adep"]
        case .departureTime:        return ["dep time", "off block", "departure time", "std", "out", "time off"]
        case .arrivalPlace:         return ["to", "arr", "arrival", "arrivo", "destination", "ades", "dest"]
        case .arrivalTime:          return ["arr time", "on block", "arrival time", "sta", "time on"]
        case .aircraftType:         return ["type", "aircraft type", "a/c type", "tipo", "model"]
        case .aircraftRegistration: return ["reg", "registration", "tail", "immatricolazione", "a/c reg", "aircraft reg"]
        case .totalFlightTime:      return ["total", "total time", "block time", "flight time", "totale", "duration", "hours"]
        case .picName:              return ["pic name", "pilot in command", "commander", "comandante", "name pic"]
        case .dayLandings:          return ["day ldg", "day landings", "ldg day", "landings day", "day ldgs"]
        case .nightLandings:        return ["night ldg", "night landings", "ldg night", "landings night"]
        case .nightTime:            return ["night", "night time", "notte"]
        case .ifrTime:              return ["ifr", "ifr time", "instrument"]
        case .picTime:              return ["pic", "p1", "pic time"]
        case .coPilotTime:          return ["co-pilot", "copilot", "sic", "p2", "second in command", "co pilot"]
        case .dualTime:             return ["dual"]
        case .instructorTime:       return ["instructor", "fi", "instruction", "pic us", "picus"]
        case .seSinglePilotTime:    return ["se", "single engine", "sep", "se sp"]
        case .meSinglePilotTime:    return ["me", "multi engine", "mep", "me sp"]
        case .multiPilotTime:       return ["mp", "multi pilot", "multi-pilot"]
        case .fstdTime:             return ["sim", "simulator", "fstd", "fnpt", "ffs"]
        case .remarks:              return ["remarks", "notes", "note", "comments", "osservazioni"]
        }
    }
}

struct CSVRowError: Identifiable {
    let id = UUID()
    let row: Int          // 1-based data row number (excludes header)
    let message: String
}

struct CSVParseResult {
    var headers: [String]
    var rows: [[String]]  // data rows (header excluded)
}

enum CSVImportError: LocalizedError {
    case empty
    case unreadable
    var errorDescription: String? {
        switch self {
        case .empty:      return "The CSV file is empty."
        case .unreadable: return "Could not read the file as text (UTF-8 / Latin-1)."
        }
    }
}

enum CSVImporter {

    // MARK: - Parse

    static func parse(contentsOf url: URL) throws -> CSVParseResult {
        guard let text = readText(url) else { throw CSVImportError.unreadable }
        let delimiter = detectDelimiter(text)
        var records = parseRecords(text, delimiter: delimiter)
        records.removeAll { $0.count == 1 && $0[0].trimmingCharacters(in: .whitespaces).isEmpty }
        guard let header = records.first else { throw CSVImportError.empty }
        let headers = header.map { $0.trimmingCharacters(in: .whitespaces) }
        let rows = Array(records.dropFirst())
        return CSVParseResult(headers: headers, rows: rows)
    }

    private static func readText(_ url: URL) -> String? {
        if let s = try? String(contentsOf: url, encoding: .utf8) { return s }
        if let s = try? String(contentsOf: url, encoding: .isoLatin1) { return s }
        return nil
    }

    private static func detectDelimiter(_ text: String) -> Character {
        let firstLine = text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).first.map(String.init) ?? text
        let candidates: [Character] = [",", ";", "\t"]
        let counts = candidates.map { c in (c, firstLine.filter { $0 == c }.count) }
        return counts.max(by: { $0.1 < $1.1 })?.0 ?? ","
    }

    /// RFC4180-style parser (handles quotes, escaped quotes, embedded newlines).
    private static func parseRecords(_ text: String, delimiter: Character) -> [[String]] {
        var rows: [[String]] = []
        var record: [String] = []
        var field = ""
        var inQuotes = false
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" { field.append("\""); i += 1 }
                    else { inQuotes = false }
                } else { field.append(c) }
            } else {
                switch c {
                case "\"": inQuotes = true
                case delimiter: record.append(field); field = ""
                case "\r": break
                case "\n": record.append(field); field = ""; rows.append(record); record = []
                default: field.append(c)
                }
            }
            i += 1
        }
        record.append(field)
        if !(record.count == 1 && record[0].isEmpty) { rows.append(record) }
        return rows
    }

    // MARK: - Auto-map

    static func autoMap(headers: [String]) -> [FlightField: Int] {
        var mapping: [FlightField: Int] = [:]
        var used = Set<Int>()
        let normalized = headers.map { $0.lowercased().trimmingCharacters(in: .whitespaces) }

        // Pass 1: exact header == alias
        for field in FlightField.allCases {
            if let idx = normalized.firstIndex(where: { h in field.aliases.contains(h) && !used.contains(headers.firstIndex(of: h) ?? -1) }),
               !used.contains(idx) {
                mapping[field] = idx
                used.insert(idx)
            }
        }
        // Pass 2: header contains alias
        for field in FlightField.allCases where mapping[field] == nil {
            if let idx = normalized.firstIndex(where: { h in
                !used.contains(normalized.firstIndex(of: h) ?? -1) &&
                field.aliases.contains(where: { h.contains($0) })
            }), !used.contains(idx) {
                mapping[field] = idx
                used.insert(idx)
            }
        }
        return mapping
    }

    // MARK: - Build flights

    static func buildFlights(
        rows: [[String]],
        mapping: [FlightField: Int]
    ) -> (flights: [Flight], errors: [CSVRowError]) {

        var flights: [Flight] = []
        var errors: [CSVRowError] = []

        for (offset, row) in rows.enumerated() {
            let rowNum = offset + 1

            func raw(_ field: FlightField) -> String? {
                guard let idx = mapping[field], idx < row.count else { return nil }
                let v = row[idx].trimmingCharacters(in: .whitespaces)
                return v.isEmpty ? nil : v
            }

            // Required: date
            guard let dateStr = raw(.date), let date = parseDate(dateStr) else {
                errors.append(CSVRowError(row: rowNum, message: "Invalid or missing date (\(raw(.date) ?? "empty"))"))
                continue
            }
            // Required: aircraft type
            guard let type = raw(.aircraftType) else {
                errors.append(CSVRowError(row: rowNum, message: "Missing aircraft type"))
                continue
            }
            // Required: total time
            guard let totalStr = raw(.totalFlightTime), let total = parseHours(totalStr) else {
                errors.append(CSVRowError(row: rowNum, message: "Invalid or missing total time (\(raw(.totalFlightTime) ?? "empty"))"))
                continue
            }

            var f = Flight()
            f.date = date
            f.aircraftType = type.uppercased()
            f.totalFlightTime = total
            f.departurePlace = (raw(.departurePlace) ?? "").uppercased()
            f.arrivalPlace = (raw(.arrivalPlace) ?? "").uppercased()
            f.aircraftRegistration = (raw(.aircraftRegistration) ?? "").uppercased()
            f.picName = raw(.picName) ?? ""
            f.remarks = raw(.remarks) ?? ""
            f.departureTime = raw(.departureTime).flatMap { parseTime($0, on: date) }
            f.arrivalTime = raw(.arrivalTime).flatMap { parseTime($0, on: date) }
            f.dayLandings = raw(.dayLandings).flatMap { Int($0) } ?? 0
            f.nightLandings = raw(.nightLandings).flatMap { Int($0) } ?? 0
            f.nightTime = raw(.nightTime).flatMap(parseHours) ?? 0
            f.ifrTime = raw(.ifrTime).flatMap(parseHours) ?? 0
            f.picTime = raw(.picTime).flatMap(parseHours) ?? 0
            f.coPilotTime = raw(.coPilotTime).flatMap(parseHours) ?? 0
            f.dualTime = raw(.dualTime).flatMap(parseHours) ?? 0
            f.instructorTime = raw(.instructorTime).flatMap(parseHours) ?? 0
            f.seSinglePilotTime = raw(.seSinglePilotTime).flatMap(parseHours) ?? 0
            f.meSinglePilotTime = raw(.meSinglePilotTime).flatMap(parseHours) ?? 0
            f.multiPilotTime = raw(.multiPilotTime).flatMap(parseHours) ?? 0
            f.fstdTime = raw(.fstdTime).flatMap(parseHours) ?? 0

            flights.append(f)
        }

        return (flights, errors)
    }

    // MARK: - Value parsing

    static func parseDate(_ s: String) -> Date? {
        let formats = ["yyyy-MM-dd", "dd/MM/yyyy", "MM/dd/yyyy", "dd.MM.yyyy",
                       "dd-MM-yyyy", "yyyy/MM/dd", "d/M/yyyy", "d-M-yyyy", "dd/MM/yy"]
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(identifier: "UTC")
        for fmt in formats {
            df.dateFormat = fmt
            if let d = df.date(from: s) { return d }
        }
        // ISO8601 fallback
        return ISO8601DateFormatter().date(from: s)
    }

    /// Parse "1:30", "1.5", "1,5" into decimal hours.
    static func parseHours(_ s: String) -> Double? {
        let clean = s.trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty else { return nil }
        if clean.contains(":") {
            let parts = clean.split(separator: ":")
            guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]) else { return nil }
            return Double(h) + Double(m) / 60.0
        }
        return Double(clean.replacingOccurrences(of: ",", with: "."))
    }

    /// Parse a clock time ("14:35") anchored to the flight's date.
    static func parseTime(_ s: String, on date: Date) -> Date? {
        let clean = s.trimmingCharacters(in: .whitespaces)
        let parts = clean.split(separator: ":")
        guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC") ?? .current
        return cal.date(bySettingHour: h, minute: m, second: 0, of: date)
    }
}
