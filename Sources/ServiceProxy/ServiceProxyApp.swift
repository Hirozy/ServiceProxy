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
            CommandGroup(replacing: .newItem) { }
        }
    }
}
