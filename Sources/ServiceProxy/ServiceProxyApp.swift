import SwiftUI
import AppKit

@main
struct ServiceProxyApp: App {
    @StateObject private var store = ServiceStore()

    init() {
        if CommandLine.arguments.contains("--list-services") {
            do {
                for service in try NetworkPreferences().services() {
                    print("\(service.name) [\(service.interface)] — \(service.configuration.summary) — proxies: \(service.supportsProxies)")
                }
                exit(0)
            } catch {
                fputs("\(error.localizedDescription)\n", stderr)
                exit(1)
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView(store: store)
                .frame(minWidth: 780, minHeight: 650)
                .onAppear { NSApp.setActivationPolicy(.regular); NSApp.activate(ignoringOtherApps: true) }
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: 900, height: 740)
        .commands {
            SidebarCommands()
            #if compiler(>=6.0)
            if #available(macOS 15, *) {
                FindServiceCommands()
            }
            #endif
            CommandGroup(replacing: .newItem) { }
        }

        Settings {
            DisplaySettings()
        }
    }
}

private struct FindServiceKey: FocusedValueKey {
    typealias Value = () -> Void
}

extension FocusedValues {
    var findService: (() -> Void)? {
        get { self[FindServiceKey.self] }
        set { self[FindServiceKey.self] = newValue }
    }
}

private struct FindServiceCommands: Commands {
    @FocusedValue(\.findService) private var findService

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            Button("Find Service…") { findService?() }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(findService == nil)
        }
    }
}

struct DisplaySettings: View {
    @AppStorage("showProxySummary") private var showProxySummary = true

    var body: some View {
        Form {
            Section("Sidebar") {
                Toggle("Show proxy summaries under service names", isOn: $showProxySummary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 420, height: 120)
    }
}
