import Foundation

// MARK: - Import source plugin system
// Adding support for a new file/export format = add one ImportSource and
// register it below. CSV-family exports additionally use data-driven
// MappingPreset entries (see mapping_presets.json) so an airline format can
// be contributed with no code at all.

enum ImportOutcome {
    /// Flights parsed directly (no user mapping needed).
    case flights([Flight])
    /// A CSV-like file that needs the column-mapping step.
    case needsMapping(CSVParseResult)
}

protocol ImportSource {
    static var id: String { get }
    static var displayName: String { get }
    static var fileExtensions: [String] { get }
    static func detect(url: URL) -> Bool
    static func load(url: URL) throws -> ImportOutcome
}

extension ImportSource {
    static func detect(url: URL) -> Bool {
        fileExtensions.contains(url.pathExtension.lowercased())
    }
}

// MARK: - Registry

enum ImportRegistry {
    /// Registered sources, in priority order (first match wins).
    static let sources: [ImportSource.Type] = [
        CSVSource.self,
        SQLiteSource.self,
    ]

    static func source(for url: URL) -> ImportSource.Type? {
        sources.first { $0.detect(url: url) }
    }
}

// MARK: - Built-in sources

struct CSVSource: ImportSource {
    static let id = "csv"
    static let displayName = "CSV (airline / app export)"
    static let fileExtensions = ["csv", "tsv", "txt"]

    static func load(url: URL) throws -> ImportOutcome {
        .needsMapping(try CSVImporter.parse(contentsOf: url))
    }
}

struct SQLiteSource: ImportSource {
    static let id = "sqlite"
    static let displayName = "PilotLog / LogTen / SQLite"
    static let fileExtensions = ["db", "sqlite", "sqlite3", "json"]

    static func load(url: URL) throws -> ImportOutcome {
        .flights(try SQLiteImporter.importFlights(from: url))
    }
}
