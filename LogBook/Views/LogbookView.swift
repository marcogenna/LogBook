import SwiftUI

struct LogbookView: View {

    @EnvironmentObject private var store: FlightStore
    @State private var sortOrder = [KeyPathComparator(\Flight.date, order: .reverse)]
    @State private var selection: Set<Flight.ID> = []
    @State private var editorDraft: Flight?
    @State private var showEditor = false
    @State private var searchText = ""
    @State private var confirmDelete = false

    // Customizable columns (persisted as JSON in AppStorage).
    @AppStorage("logbookColumns") private var columnStore = Data()
    @State private var columns = TableColumnCustomization<Flight>()

    /// Columns the user can show/hide from the "Columns" menu (Date stays fixed).
    private let customizableColumns: [(id: String, title: String)] = [
        ("route", "Route"), ("type", "Type"), ("reg", "Reg."), ("picName", "PIC"),
        ("dayLdg", "Day Ldg"), ("ngtLdg", "Night Ldg"),
        ("spSE", "SP SE"), ("spME", "SP ME"), ("mp", "MP"), ("total", "Total"),
        ("night", "Night"), ("ifr", "IFR"), ("picFn", "PIC (function)"), ("coP", "Co-Pilot"),
        ("dual", "Dual"), ("sim", "Simulator"), ("remarks", "Remarks"),
    ]

    private var filtered: [Flight] {
        if searchText.isEmpty { return store.flights }
        return store.flights.filter { flight in
            flight.departurePlace.localizedCaseInsensitiveContains(searchText)
            || flight.arrivalPlace.localizedCaseInsensitiveContains(searchText)
            || flight.aircraftType.localizedCaseInsensitiveContains(searchText)
            || flight.aircraftRegistration.localizedCaseInsensitiveContains(searchText)
            || flight.picName.localizedCaseInsensitiveContains(searchText)
            || flight.remarks.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        Table(filtered, selection: $selection, sortOrder: $sortOrder, columnCustomization: $columns) {
            colsRouteAircraft
            colsTime
            colsConditionsFunction
        }
        .contextMenu(forSelectionType: Flight.ID.self) { ids in
            if let id = ids.first,
               let flight = store.flights.first(where: { $0.id == id }) {
                Button("Edit") {
                    openEditor(flight)
                }
                Divider()
                Button("Delete", role: .destructive) {
                    selection = ids
                    confirmDelete = true
                }
                .disabled(showEditor)
            }
        } primaryAction: { ids in
            if let id = ids.first,
               let flight = store.flights.first(where: { $0.id == id }) {
                openEditor(flight)
            }
        }
        .onChange(of: sortOrder) { _, newOrder in
            store.flights.sort(using: newOrder)
        }
        .onAppear(perform: loadColumns)
        .onChange(of: columns) { _, _ in saveColumns() }
        .navigationTitle("Logbook")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if store.isLoading {
                    ProgressView().controlSize(.small)
                }
                columnsMenu
                Button {
                    Task { await store.fetchFlights() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                Button {
                    startNewFlight()
                } label: {
                    Label("Add Flight", systemImage: "plus")
                }
                .keyboardShortcut("n", modifiers: .command)
            }
            ToolbarItem(placement: .destructiveAction) {
                if !selection.isEmpty && !showEditor {
                    Button(role: .destructive) {
                        confirmDelete = true
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
            }
        }
        .searchable(text: $searchText, prompt: "Search flights…")
        .onDeleteCommand { if !selection.isEmpty && !showEditor { confirmDelete = true } }
        .confirmationDialog(
            "Delete \(selection.count) flight(s)?",
            isPresented: $confirmDelete,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) { deleteSelected() }
        }
        .inspector(isPresented: $showEditor) {
            Group {
                if let draft = editorDraft {
                    FlightEditorView(
                        flight: draft,
                        onSave: { saved in Task { await store.save(saved) } },
                        onClose: { closeEditor() }
                    )
                    .id(draft.id)
                } else {
                    ContentUnavailableView("No flight selected",
                                           systemImage: "airplane",
                                           description: Text("Press ⌘N to add a flight"))
                }
            }
            .inspectorColumnWidth(min: 430, ideal: 480, max: 680)
        }
        .overlay {
            if store.flights.isEmpty && !store.isLoading {
                ContentUnavailableView(
                    "No flights recorded",
                    systemImage: "airplane",
                    description: Text("Press ⌘N to add your first flight")
                )
            }
        }
    }

    // MARK: - Columns menu

    private var columnsMenu: some View {
        Menu {
            ForEach(customizableColumns, id: \.id) { col in
                Toggle(col.title, isOn: Binding(
                    get: { columns[visibility: col.id] != .hidden },
                    set: { columns[visibility: col.id] = $0 ? .visible : .hidden }
                ))
            }
            Divider()
            Button("Show all") {
                for col in customizableColumns { columns[visibility: col.id] = .visible }
            }
            Button("Reset layout") {
                columns = TableColumnCustomization<Flight>()
            }
        } label: {
            Label("Columns", systemImage: "slider.horizontal.3")
        }
    }

    private func loadColumns() {
        guard !columnStore.isEmpty,
              let decoded = try? JSONDecoder().decode(TableColumnCustomization<Flight>.self, from: columnStore)
        else { return }
        columns = decoded
    }

    private func saveColumns() {
        columnStore = (try? JSONEncoder().encode(columns)) ?? Data()
    }

    // MARK: - Column Groups (split for the type-checker)

    @TableColumnBuilder<Flight, KeyPathComparator<Flight>>
    private var colsRouteAircraft: some TableColumnContent<Flight, KeyPathComparator<Flight>> {
        TableColumn("Date", value: \Flight.date) { flight in
            Text(flight.date, style: .date)
                .font(.system(.body, design: .monospaced))
        }
        .width(min: 90, ideal: 100)
        .customizationID("date")
        .disabledCustomizationBehavior(.visibility)

        TableColumn("Route") { flight in
            Text(flight.route)
                .font(.system(.body, design: .monospaced))
        }
        .width(min: 110, ideal: 130)
        .customizationID("route")

        TableColumn("Type", value: \Flight.aircraftType)
            .width(min: 60, ideal: 70)
            .customizationID("type")

        TableColumn("Reg.", value: \Flight.aircraftRegistration)
            .width(min: 70, ideal: 80)
            .customizationID("reg")

        TableColumn("PIC", value: \Flight.picName)
            .width(min: 80, ideal: 100)
            .customizationID("picName")

        TableColumn("Day Ldg") { flight in
            Text(flight.dayLandings > 0 ? "\(flight.dayLandings)" : "—")
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .width(min: 40, ideal: 45)
        .customizationID("dayLdg")

        TableColumn("Ngt Ldg") { flight in
            Text(flight.nightLandings > 0 ? "\(flight.nightLandings)" : "—")
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .width(min: 40, ideal: 45)
        .customizationID("ngtLdg")
    }

    @TableColumnBuilder<Flight, KeyPathComparator<Flight>>
    private var colsTime: some TableColumnContent<Flight, KeyPathComparator<Flight>> {
        TableColumn("SP SE") { flight in
            TimeCell(hours: flight.seSinglePilotTime)
        }
        .width(min: 55, ideal: 60)
        .customizationID("spSE")

        TableColumn("SP ME") { flight in
            TimeCell(hours: flight.meSinglePilotTime)
        }
        .width(min: 55, ideal: 60)
        .customizationID("spME")

        TableColumn("MP") { flight in
            TimeCell(hours: flight.multiPilotTime)
        }
        .width(min: 55, ideal: 60)
        .customizationID("mp")

        TableColumn("Total", value: \Flight.totalFlightTime) { flight in
            TimeCell(hours: flight.totalFlightTime, bold: true)
        }
        .width(min: 55, ideal: 65)
        .customizationID("total")
    }

    @TableColumnBuilder<Flight, KeyPathComparator<Flight>>
    private var colsConditionsFunction: some TableColumnContent<Flight, KeyPathComparator<Flight>> {
        TableColumn("Night") { flight in
            TimeCell(hours: flight.nightTime)
        }
        .width(min: 55, ideal: 60)
        .customizationID("night")

        TableColumn("IFR") { flight in
            TimeCell(hours: flight.ifrTime)
        }
        .width(min: 55, ideal: 60)
        .customizationID("ifr")

        TableColumn("PIC") { flight in
            TimeCell(hours: flight.picTime)
        }
        .width(min: 55, ideal: 60)
        .customizationID("picFn")

        TableColumn("Co-P") { flight in
            TimeCell(hours: flight.coPilotTime)
        }
        .width(min: 55, ideal: 60)
        .customizationID("coP")

        TableColumn("Dual") { flight in
            TimeCell(hours: flight.dualTime)
        }
        .width(min: 55, ideal: 60)
        .customizationID("dual")

        TableColumn("Sim") { flight in
            TimeCell(hours: flight.fstdTime)
        }
        .width(min: 55, ideal: 60)
        .customizationID("sim")

        TableColumn("Remarks", value: \Flight.remarks)
            .width(min: 100)
            .customizationID("remarks")
    }

    // MARK: - Editor (inspector, reused for add & edit)

    private func startNewFlight() {
        editorDraft = Flight()
        showEditor = true
    }

    private func openEditor(_ flight: Flight) {
        editorDraft = flight
        showEditor = true
    }

    private func closeEditor() {
        showEditor = false
        editorDraft = nil
    }

    // MARK: - Actions

    private func deleteSelected() {
        guard !showEditor else { return }
        let toDelete = store.flights.filter { selection.contains($0.id) }
        selection = []
        for flight in toDelete {
            Task { await store.delete(flight) }
        }
    }
}

// MARK: - Supporting Views

private struct TimeCell: View {
    let hours: Double
    var bold: Bool = false

    var body: some View {
        Text(hours > 0 ? hours.hoursMinutes : "—")
            .font(.system(.body, design: .monospaced).weight(bold ? .semibold : .regular))
            .foregroundStyle(hours > 0 ? .primary : .tertiary)
            .frame(maxWidth: .infinity, alignment: .trailing)
    }
}
