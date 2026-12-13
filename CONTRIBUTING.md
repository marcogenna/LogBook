# Contributing to LogBook

Thanks for helping! LogBook is a native SwiftUI macOS app for pilots. There are
two easy, high-value ways to contribute — one needs no code.

## Prerequisites

- macOS 14+ and Xcode 15+
- Clone, open `LogBook.xcodeproj`, build & run (⌘R)

```bash
git clone https://github.com/marcogenna/LogBook.git
cd LogBook
open LogBook.xcodeproj
```

## 1. Add your airline's import format (no code)

The fastest contribution. Add a JSON preset so LogBook auto-detects and maps your
airline's or app's CSV export. See
[`docs/adding-airline-formats.md`](docs/adding-airline-formats.md). If you only
have a sample export, open an **Airline / app import format** issue.

## 2. Add a new import source (code)

For non-CSV formats (a database, a different file type), implement the
`ImportSource` protocol and register it:

- Add a type in [`LogBook/Services/ImportSource.swift`](LogBook/Services/ImportSource.swift)
  conforming to `ImportSource` (`id`, `displayName`, `fileExtensions`, `load`).
- `load(url:)` returns `.flights([Flight])` for a ready list, or
  `.needsMapping(CSVParseResult)` to reuse the column-mapping UI.
- Add it to `ImportRegistry.sources`.

## Project structure

```
LogBook/
  Models/      Flight, Aircraft, PilotProfile, FlightTemplate, enums, FlightStore
  Services/    Local/CloudKit/Supabase sync, importers (ImportSource, CSVImporter,
               SQLiteImporter), MappingPreset, PDFExporter, Keychain
  Views/       SwiftUI screens (Logbook, editor, Settings, Import, Export, …)
  Resources/   icao_types.json, mapping_presets.json
```

Key patterns: offline-first (`LocalStore` saves immediately), a `SyncProvider`
protocol abstracts the cloud backend (iCloud / Supabase / none), and imports go
through the `ImportSource` plugin system above.

## Style & PRs

- SwiftUI + MVVM with `ObservableObject`; follow the existing file layout and naming.
- Keep changes focused; one topic per PR. Run the app and verify it builds (⌘B).
- Describe what you changed and how you tested it.

## Good first issues

Look for the `good first issue` and `import-format` labels.
