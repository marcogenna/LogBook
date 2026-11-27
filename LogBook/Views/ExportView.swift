import SwiftUI
import AppKit

struct ExportView: View {

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: FlightStore

    @State private var options = ExportOptions()
    @State private var yearFilter: Int? = nil
    @State private var signatureImage: NSImage?
    @State private var status: StatusMessage?

    private struct StatusMessage: Identifiable {
        let id = UUID()
        let text: String
        let ok: Bool
    }

    var body: some View {
        NavigationStack {
            Form {
                // MARK: Content
                Section("Content") {
                    Picker("Period", selection: $yearFilter) {
                        Text("All flights").tag(Int?.none)
                        ForEach(store.availableYears, id: \.self) { y in
                            Text(String(y)).tag(Int?.some(y))
                        }
                    }
                    Stepper("Rows per page: \(options.rowsPerPage)",
                            value: $options.rowsPerPage, in: 10...28)
                    LabeledContent("Flights to export") {
                        Text("\(filteredFlights.count)").foregroundStyle(.secondary)
                    }
                }

                // MARK: Signature
                Section {
                    Picker("Signature", selection: $options.signatureMode) {
                        ForEach(SignatureMode.allCases) { Text($0.rawValue).tag($0) }
                    }

                    if options.signatureMode == .typed {
                        Picker("Font", selection: $options.signatureFontName) {
                            ForEach(ExportOptions.handwritingFonts, id: \.self) { name in
                                Text(name).font(.custom(name, size: 15)).tag(name)
                            }
                        }
                        if store.pilotProfile.name.isEmpty {
                            Label("Set your name in the pilot profile first.", systemImage: "exclamationmark.triangle")
                                .font(.caption).foregroundStyle(.orange)
                        } else {
                            HStack {
                                Text("Preview").foregroundStyle(.secondary)
                                Spacer()
                                Text(store.pilotProfile.name)
                                    .font(.custom(options.signatureFontName, size: 30))
                            }
                        }
                    }

                    if options.signatureMode == .image {
                        Button {
                            pickImage()
                        } label: {
                            Label("Choose signature image…", systemImage: "signature")
                        }
                        if let img = signatureImage {
                            HStack {
                                Text("Preview").foregroundStyle(.secondary)
                                Spacer()
                                Image(nsImage: img).resizable().scaledToFit()
                                    .frame(height: 40)
                            }
                        }
                    }
                } header: {
                    Text("Signature")
                } footer: {
                    Text("The signature and the certification line appear at the bottom of each page.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                if let status {
                    Section {
                        Label(status.text, systemImage: status.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(status.ok ? .green : .red)
                            .font(.callout)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Export PDF")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Export PDF…") { export() }
                        .buttonStyle(.borderedProminent)
                        .disabled(filteredFlights.isEmpty)
                }
            }
        }
        .frame(minWidth: 540, minHeight: 520)
    }

    private var filteredFlights: [Flight] {
        guard let y = yearFilter else { return store.flights }
        return store.flights.filter { Calendar.current.component(.year, from: $0.date) == y }
    }

    private func pickImage() {
        let panel = NSOpenPanel()
        panel.title = "Choose signature image"
        panel.allowedContentTypes = [.png, .jpeg, .image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url, let img = NSImage(contentsOf: url) {
            signatureImage = img
        }
    }

    private func export() {
        var opts = options
        opts.signatureImage = signatureImage
        let flights = filteredFlights
        let data = PDFExporter.makePDF(flights: flights, profile: store.pilotProfile, options: opts)

        let panel = NSSavePanel()
        panel.title = "Export logbook PDF"
        panel.allowedContentTypes = [.pdf]
        let suffix = yearFilter.map { "-\($0)" } ?? ""
        panel.nameFieldStringValue = "LogBook\(suffix).pdf"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data.write(to: url)
            status = StatusMessage(text: "Exported \(flights.count) flights to \(url.lastPathComponent)", ok: true)
        } catch {
            status = StatusMessage(text: "Save failed: \(error.localizedDescription)", ok: false)
        }
    }
}
