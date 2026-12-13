import SwiftUI
import AppKit

struct ImportView: View {

    @EnvironmentObject private var store: FlightStore
    @Environment(\.dismiss) private var dismiss

    @State private var phase: Phase = .pick
    @State private var preview: [Flight] = []

    // CSV mapping state
    @State private var parseResult: CSVParseResult?
    @State private var mapping: [FlightField: Int] = [:]
    @State private var rowErrors: [CSVRowError] = []
    @State private var showErrors = false
    @State private var selectedPresetID: String?
    @State private var autoDetectedPreset: MappingPreset?

    private enum Phase {
        case pick, map, preview, importing, done(Int), failed(String)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                switch phase {
                case .pick:            pickView
                case .map:             mapView
                case .preview:         previewView
                case .importing:       progressView
                case .done(let count): doneView(count: count)
                case .failed(let msg): failedView(msg)
                }
            }
            .navigationTitle("Import Logbook")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                if case .map = phase {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Continue") { buildFromMapping() }
                            .buttonStyle(.borderedProminent)
                            .disabled(!requiredMapped)
                    }
                }
                if case .preview = phase {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Import \(preview.count) flights") { doImport() }
                            .buttonStyle(.borderedProminent)
                            .disabled(preview.isEmpty)
                    }
                }
            }
        }
        .frame(minWidth: 680, minHeight: 520)
    }

    // MARK: - Pick

    private var pickView: some View {
        VStack(spacing: 24) {
            Image(systemName: "cylinder.split.1x2")
                .font(.system(size: 64))
                .foregroundStyle(.secondary)

            VStack(spacing: 8) {
                Text("Select a file to import")
                    .font(.title2.bold())
                Text("CSV (any airline/app export, with column mapping),\nPilotLog (.db / .json), LogTen Pro, or any SQLite database.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }

            Button("Choose file…") { openFile() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }

    // MARK: - Map (CSV only)

    private var mapView: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label("Map CSV columns", systemImage: "arrow.left.arrow.right")
                    .font(.headline)
                Spacer()
                Text("\(parseResult?.headers.count ?? 0) columns · \(parseResult?.rows.count ?? 0) rows")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding()

            Divider()

            Form {
                if !MappingPresetStore.presets.isEmpty {
                    Section {
                        Picker("Known format", selection: Binding(
                            get: { selectedPresetID },
                            set: { applyPreset(id: $0) }
                        )) {
                            Text("Custom").tag(String?.none)
                            ForEach(MappingPresetStore.presets) { p in
                                Text(p.displayName).tag(String?.some(p.id))
                            }
                        }
                    } header: {
                        Text("Format")
                    } footer: {
                        if let p = autoDetectedPreset, selectedPresetID == p.id {
                            Label("Detected \(p.displayName) — mapping filled automatically.",
                                  systemImage: "checkmark.seal.fill")
                                .font(.caption).foregroundStyle(.green)
                        } else {
                            Text("Pick a known export to auto-fill the mapping, or map columns manually below.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }

                Section {
                    ForEach(FlightField.allCases) { field in
                        Picker(selection: bindingFor(field)) {
                            Text("— Not mapped —").tag(-1)
                            ForEach((parseResult?.headers ?? []).indices, id: \.self) { i in
                                Text(parseResult?.headers[i] ?? "").tag(i)
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(field.label)
                                if field.isRequired {
                                    Text("*").foregroundStyle(.red)
                                }
                            }
                        }
                    }
                } footer: {
                    Text("Fields marked * are required. Unmapped fields are left empty.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
        }
    }

    private func bindingFor(_ field: FlightField) -> Binding<Int> {
        Binding(
            get: { mapping[field] ?? -1 },
            set: { newValue in
                if newValue < 0 { mapping.removeValue(forKey: field) }
                else { mapping[field] = newValue }
            }
        )
    }

    private var requiredMapped: Bool {
        [FlightField.date, .aircraftType, .totalFlightTime].allSatisfy { mapping[$0] != nil }
    }

    // MARK: - Preview

    private var previewView: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Label("\(preview.count) valid", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.headline)
                if !rowErrors.isEmpty {
                    Button {
                        showErrors.toggle()
                    } label: {
                        Label("\(rowErrors.count) skipped", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Text("Preview (first 5 rows)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding()

            Divider()

            if showErrors && !rowErrors.isEmpty {
                errorList
                Divider()
            }

            VStack(spacing: 0) {
                previewHeader
                ForEach(Array(preview.prefix(5))) { flight in
                    previewRow(flight)
                }
                if preview.isEmpty {
                    Text("No valid rows to import.")
                        .foregroundStyle(.secondary)
                        .padding()
                }
            }
            .padding(.horizontal)

            Spacer()

            Text("Imported flights are saved locally and synced to your backend when available.")
                .font(.caption).foregroundStyle(.secondary)
                .padding()
        }
    }

    private var errorList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(rowErrors) { err in
                    HStack(alignment: .top, spacing: 6) {
                        Text("Row \(err.row)")
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 60, alignment: .leading)
                        Text(err.message)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        .frame(maxHeight: 140)
        .background(Color.orange.opacity(0.06))
    }

    private var previewHeader: some View {
        HStack(spacing: 0) {
            Text("Date").frame(width: 90, alignment: .leading)
            Text("Route").frame(width: 130, alignment: .leading)
            Text("Type").frame(width: 80, alignment: .leading)
            Text("Reg.").frame(width: 80, alignment: .leading)
            Text("Total").frame(width: 60, alignment: .trailing)
            Text("PIC").frame(width: 80, alignment: .leading)
            Spacer()
        }
        .font(.caption.bold())
        .foregroundStyle(.secondary)
        .padding(.vertical, 6)
    }

    private func previewRow(_ f: Flight) -> some View {
        HStack(spacing: 0) {
            Text(f.date, style: .date).frame(width: 90, alignment: .leading)
            Text(f.route).frame(width: 130, alignment: .leading)
            Text(f.aircraftType).frame(width: 80, alignment: .leading)
            Text(f.aircraftRegistration).frame(width: 80, alignment: .leading)
            Text(f.totalFlightTime > 0 ? f.totalFlightTime.hoursMinutes : "—")
                .frame(width: 60, alignment: .trailing)
            Text(f.picName).frame(width: 80, alignment: .leading)
            Spacer()
        }
        .font(.system(.caption, design: .monospaced))
        .padding(.vertical, 4)
    }

    // MARK: - Progress / Done / Failed

    private var progressView: some View {
        VStack(spacing: 16) {
            ProgressView().controlSize(.large)
            Text("Working…").font(.headline)
            Text("This may take a few seconds.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }

    private func doneView(count: Int) -> some View {
        VStack(spacing: 20) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 64)).foregroundStyle(.green)
            Text("\(count) flights imported").font(.title2.bold())
            Text("Available in the Logbook.").foregroundStyle(.secondary)
            Button("Close") { dismiss() }.buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }

    private func failedView(_ msg: String) -> some View {
        VStack(spacing: 20) {
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 64)).foregroundStyle(.red)
            Text("Import failed").font(.title2.bold())
            Text(msg)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .font(.callout)
                .textSelection(.enabled)
            Button("Retry") { phase = .pick }.buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }

    // MARK: - File handling

    private func openFile() {
        let panel = NSOpenPanel()
        panel.title = "Select logbook to import"
        panel.allowedContentTypes = [.commaSeparatedText, .data, .text]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false

        guard panel.runModal() == .OK, let url = panel.url else { return }

        let ext = url.pathExtension.lowercased()
        phase = .importing

        Task {
            do {
                let tempDir  = FileManager.default.temporaryDirectory
                let tempFile = tempDir.appendingPathComponent("import_\(UUID().uuidString).\(ext.isEmpty ? "dat" : ext)")
                try FileManager.default.copyItem(at: url, to: tempFile)
                defer { try? FileManager.default.removeItem(at: tempFile) }

                guard let srcType = ImportRegistry.source(for: tempFile) else {
                    phase = .failed("Unsupported file type: .\(ext)")
                    return
                }

                let outcome = try await Task.detached(priority: .userInitiated) {
                    try srcType.load(url: tempFile)
                }.value

                switch outcome {
                case .flights(let flights):
                    preview = flights
                    rowErrors = []
                    phase = .preview
                case .needsMapping(let result):
                    parseResult = result
                    if let preset = MappingPresetStore.autoMatch(headers: result.headers) {
                        autoDetectedPreset = preset
                        selectedPresetID = preset.id
                        mapping = preset.resolve(headers: result.headers)
                    } else {
                        autoDetectedPreset = nil
                        selectedPresetID = nil
                        mapping = CSVImporter.autoMap(headers: result.headers)
                    }
                    phase = .map
                }
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    private func applyPreset(id: String?) {
        selectedPresetID = id
        guard let result = parseResult else { return }
        if let id, let preset = MappingPresetStore.preset(id: id) {
            mapping = preset.resolve(headers: result.headers)
        } else {
            mapping = CSVImporter.autoMap(headers: result.headers)
        }
    }

    private func buildFromMapping() {
        guard let result = parseResult else { return }
        let built = CSVImporter.buildFlights(rows: result.rows, mapping: mapping)
        preview = built.flights
        rowErrors = built.errors
        showErrors = false
        phase = .preview
    }

    private func doImport() {
        let count = preview.count
        phase = .importing
        Task {
            store.importFlights(preview)
            phase = .done(count)
        }
    }
}
