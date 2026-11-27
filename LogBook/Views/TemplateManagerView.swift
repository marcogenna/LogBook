import SwiftUI

// MARK: - Flight Template Manager (sheet)

struct TemplateManagerView: View {

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: FlightStore
    @State private var drafts: [FlightTemplate]

    init(templates: [FlightTemplate]) {
        _drafts = State(initialValue: templates)
    }

    var body: some View {
        NavigationStack {
            Form {
                if drafts.isEmpty {
                    Section {
                        Text("No templates. Add one to pre-fill new flights.")
                            .foregroundStyle(.secondary)
                    }
                }

                ForEach($drafts) { $t in
                    Section {
                        LabeledContent("Name") {
                            TextField("Airline – PIC", text: $t.name)
                                .multilineTextAlignment(.trailing)
                        }
                        Picker("Category", selection: $t.category) {
                            ForEach(AircraftCategory.allCases) { Text($0.rawValue).tag($0) }
                        }
                        Picker("Role", selection: $t.crewRole) {
                            ForEach(CrewRole.allCases) { Text($0.rawValue).tag($0) }
                        }
                        LabeledContent("Default type") {
                            TextField("A320 (optional)", text: $t.defaultAircraftType)
                                .textCase(.uppercase)
                                .multilineTextAlignment(.trailing)
                        }
                        Toggle("Default IFR conditions", isOn: $t.defaultIFR)

                        Button(role: .destructive) {
                            drafts.removeAll { $0.id == t.id }
                        } label: {
                            Label("Delete template", systemImage: "trash")
                        }
                    }
                }

                Section {
                    Button {
                        drafts.append(FlightTemplate(name: "New template"))
                    } label: {
                        Label("Add template", systemImage: "plus.circle.fill")
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Flight Templates")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        store.saveTemplates(drafts)
                        dismiss()
                    }
                }
            }
        }
        .frame(minWidth: 520, minHeight: 560)
    }
}
