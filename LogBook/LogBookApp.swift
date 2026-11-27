import SwiftUI

@main
struct LogBookApp: App {

    @StateObject private var store = FlightStore()
    @State private var showImport = false
    @State private var showExport = false

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .frame(minWidth: 1100, minHeight: 600)
                .sheet(isPresented: $showImport) {
                    ImportView().environmentObject(store)
                }
                .sheet(isPresented: $showExport) {
                    ExportView().environmentObject(store)
                }
        }
        .windowStyle(.titleBar)
        .commands {
            CommandGroup(after: .importExport) {
                Button("Import Logbook…") { showImport = true }
                    .keyboardShortcut("i", modifiers: [.command, .shift])
                Button("Export PDF…") { showExport = true }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
            }
            CommandGroup(after: .newItem) {
                Button("Sync Now") {
                    Task { await store.syncNow() }
                }
                .keyboardShortcut("r", modifiers: .command)
            }
        }

        Settings {
            SettingsView().environmentObject(store)
        }
    }
}
