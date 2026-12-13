import Foundation

// MARK: - Mapping preset (data-driven airline/app CSV formats)
// A preset maps a known export's column headers to LogBook fields. Presets
// live in Resources/mapping_presets.json — contributing a new airline format
// is just a new JSON object, no code. See community docs in the repo.

struct MappingPreset: Codable, Identifiable, Hashable {
    var id: String
    var airline: String
    var source: String
    var delimiter: String?            // optional override, e.g. ";"
    var headerMatch: [String]         // all must be present for auto-detection
    var mapping: [String: String]     // FlightField.rawValue -> CSV header
    var notes: String?

    var displayName: String {
        source.isEmpty ? airline : "\(airline) — \(source)"
    }

    private static func norm(_ s: String) -> String {
        s.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// True if every `headerMatch` entry is present in the CSV headers.
    func matches(headers: [String]) -> Bool {
        guard !headerMatch.isEmpty else { return false }
        let present = Set(headers.map(Self.norm))
        return headerMatch.allSatisfy { present.contains(Self.norm($0)) }
    }

    /// Resolve into a FlightField → column-index map for the given headers.
    func resolve(headers: [String]) -> [FlightField: Int] {
        let normalized = headers.map(Self.norm)
        var result: [FlightField: Int] = [:]
        for (fieldRaw, header) in mapping {
            guard let field = FlightField(rawValue: fieldRaw),
                  let idx = normalized.firstIndex(of: Self.norm(header)) else { continue }
            result[field] = idx
        }
        return result
    }
}

// MARK: - Store (bundled presets)

enum MappingPresetStore {
    static let presets: [MappingPreset] = load()

    private static func load() -> [MappingPreset] {
        guard let url = Bundle.main.url(forResource: "mapping_presets", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([MappingPreset].self, from: data)
        else { return [] }
        return list.sorted { $0.airline.localizedCaseInsensitiveCompare($1.airline) == .orderedAscending }
    }

    /// First preset whose header signature matches the file.
    static func autoMatch(headers: [String]) -> MappingPreset? {
        presets.first { $0.matches(headers: headers) }
    }

    static func preset(id: String) -> MappingPreset? {
        presets.first { $0.id == id }
    }
}
