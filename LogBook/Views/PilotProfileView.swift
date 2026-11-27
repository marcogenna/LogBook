import SwiftUI

// MARK: - Pilot Profile Editor (sheet)

struct PilotProfileView: View {

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: FlightStore
    @State private var draft: PilotProfile

    init(profile: PilotProfile) {
        _draft = State(initialValue: profile)
    }

    var body: some View {
        NavigationStack {
            Form {
                // MARK: Pilot
                Section("Pilot") {
                    labeledField("Name", "John Smith", $draft.name)
                    labeledField("Default PIC", "Self", $draft.defaultPICName)
                    labeledField("Address", "City, Country", $draft.address)
                }

                // MARK: Licences
                Section {
                    if draft.licenses.isEmpty {
                        Text("No licence added yet.")
                            .foregroundStyle(.secondary)
                            .font(.callout)
                    }
                    ForEach($draft.licenses) { $lic in
                        LicenseRow(license: $lic) { remove(licenseID: lic.id) }
                    }
                    Button {
                        draft.licenses.append(PilotLicense())
                    } label: {
                        Label("Add licence", systemImage: "plus.circle.fill")
                    }
                } header: {
                    Text("Licences")
                } footer: {
                    Text("Type, category and number as printed on the licence (e.g. ATPL(A), ENAC).")
                        .font(.caption).foregroundStyle(.secondary)
                }

                // MARK: Ratings
                Section {
                    if draft.ratings.isEmpty {
                        Text("No rating added yet.")
                            .foregroundStyle(.secondary)
                            .font(.callout)
                    }
                    ForEach($draft.ratings) { $rating in
                        RatingRow(rating: $rating) { remove(ratingID: rating.id) }
                    }
                    Button {
                        draft.ratings.append(Rating())
                    } label: {
                        Label("Add rating", systemImage: "plus.circle.fill")
                    }
                } header: {
                    Text("Ratings & Type Ratings")
                } footer: {
                    Text("E.g. A320, IR(A), FI(A). Add an expiry to track validity.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                // MARK: Medical
                Section("Medical") {
                    Picker("Class", selection: $draft.medicalClass) {
                        ForEach(MedicalClass.allCases) { Text($0.rawValue).tag($0) }
                    }
                    OptionalDateRow(label: "Valid until", date: $draft.medicalValidUntil)
                    if let m = draft.medicalValidUntil {
                        ExpiryBadge(date: m)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Pilot Profile")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        store.savePilotProfile(draft)
                        dismiss()
                    }
                }
            }
        }
        .frame(minWidth: 560, minHeight: 640)
    }

    private func remove(licenseID: UUID) {
        draft.licenses.removeAll { $0.id == licenseID }
    }

    private func remove(ratingID: UUID) {
        draft.ratings.removeAll { $0.id == ratingID }
    }

    private func labeledField(_ label: String, _ placeholder: String, _ text: Binding<String>) -> some View {
        LabeledContent(label) {
            TextField(placeholder, text: text)
                .multilineTextAlignment(.trailing)
        }
    }
}

// MARK: - License row

private struct LicenseRow: View {
    @Binding var license: PilotLicense
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("", selection: $license.type) {
                    ForEach(LicenseType.allCases) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden()
                .frame(width: 90)

                Picker("", selection: $license.category) {
                    ForEach(AircraftCategory.allCases) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden()

                Spacer()

                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
            }

            TextField("Licence number", text: $license.number)
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))

            HStack {
                TextField("Authority (ENAC, EASA…)", text: $license.authority)
                    .textFieldStyle(.roundedBorder)
                OptionalDateRow(label: "Issued", date: $license.issueDate)
                    .frame(maxWidth: 230)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Rating row

private struct RatingRow: View {
    @Binding var rating: Rating
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            TextField("Rating (A320, IR(A)…)", text: $rating.name)
                .textFieldStyle(.roundedBorder)

            OptionalDateRow(label: "Until", date: $rating.validUntil)
                .frame(maxWidth: 220)

            if let v = rating.validUntil, v.isExpired {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
            } else if let v = rating.validUntil, v.isExpiring(within: 60) {
                Image(systemName: "clock.badge.exclamationmark")
                    .foregroundStyle(.orange)
            }

            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Optional date row

struct OptionalDateRow: View {
    let label: String
    @Binding var date: Date?

    var body: some View {
        HStack {
            Toggle(isOn: Binding(
                get: { date != nil },
                set: { on in date = on ? (date ?? Date()) : nil }
            )) {
                Text(label).foregroundStyle(.secondary)
            }
            .toggleStyle(.checkbox)

            if date != nil {
                DatePicker("", selection: Binding(
                    get: { date ?? Date() },
                    set: { date = $0 }
                ), displayedComponents: .date)
                .labelsHidden()
            }
        }
    }
}

// MARK: - Expiry badge

struct ExpiryBadge: View {
    let date: Date

    var body: some View {
        if date.isExpired {
            Label("Expired \(date.formatted(date: .abbreviated, time: .omitted))",
                  systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red).font(.caption)
        } else if date.isExpiring(within: 60) {
            Label("Expires \(date.formatted(date: .abbreviated, time: .omitted))",
                  systemImage: "clock.badge.exclamationmark")
                .foregroundStyle(.orange).font(.caption)
        } else {
            Label("Valid until \(date.formatted(date: .abbreviated, time: .omitted))",
                  systemImage: "checkmark.seal")
                .foregroundStyle(.green).font(.caption)
        }
    }
}
