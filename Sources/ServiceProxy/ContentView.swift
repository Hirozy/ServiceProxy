import SwiftUI

struct ContentView: View {
    @ObservedObject var store: ServiceStore
    @AppStorage("showProxySummary") private var showProxySummary = true
    @AppStorage("sidebarVisible") private var sidebarVisible = true
    @State private var search = ""
    @FocusState private var searchFocused: Bool
    @State private var pendingAction: NavigationAction?
    @State private var confirmDiscard = false

    private enum NavigationAction {
        case service(String)
        case location(String)
        case refresh
    }

    private var columns: Binding<NavigationSplitViewVisibility> {
        Binding(get: { sidebarVisible ? .all : .detailOnly },
                set: { sidebarVisible = $0 != .detailOnly })
    }

    var body: some View {
        NavigationSplitView(columnVisibility: columns) {
            searchableSidebar
                .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 320)
        } detail: {
            detail
                .navigationTitle(store.selected?.name ?? "Network Services")
                .navigationSubtitle(subtitle)
        }
        .focusedSceneValue(\.findService, findService)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(action: requestRefresh) {
                    if store.busy {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                }
                .help("Refresh network services")
                .keyboardShortcut("r", modifiers: .command)
                .disabled(store.busy)
            }
            if let service = store.selected, service.supportsProxies {
                ToolbarItem(placement: .primaryAction) {
                    copyMenu(for: service)
                }
                #if compiler(>=6.2)
                if #available(macOS 26, *) {
                    ToolbarSpacer(.fixed, placement: .primaryAction)
                }
                #endif
                ToolbarItem(placement: .primaryAction) {
                    Button("Revert", action: store.revert)
                        .disabled(store.busy || !store.dirty)
                }
                ToolbarItem(placement: .primaryAction) {
                    applyButton
                }
            }
        }
        .disabled(store.busy)
        .task { await store.refresh() }
        .alert("Unable to Complete Operation", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("OK", role: .cancel) { store.error = nil }
        } message: { Text(store.error ?? "") }
        .confirmationDialog("Discard unsaved changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard Changes", role: .destructive) {
                if let pendingAction { perform(pendingAction) }
                pendingAction = nil
            }
            Button("Keep Editing", role: .cancel) { pendingAction = nil }
        } message: { Text("Your proxy changes have not been applied.") }
    }

    private func requestSelection(_ id: String?) {
        // Filtering the list can hide the selected row. Keep its draft until
        // the user explicitly selects another service.
        guard let id, id != store.selection else { return }
        request(.service(id))
    }

    private func requestLocation(_ id: String?) {
        guard let id, id != store.locationID else { return }
        request(.location(id))
    }

    private func requestRefresh() { request(.refresh) }

    private func request(_ action: NavigationAction) {
        guard !store.busy else { return }
        if store.dirty {
            pendingAction = action
            confirmDiscard = true
        } else { perform(action) }
    }

    private func perform(_ action: NavigationAction) {
        switch action {
        case .service(let id): store.select(id)
        case .location(let id):
            search = ""
            store.selectLocation(id)
        case .refresh: Task { await store.refresh() }
        }
    }

    private var matches: [NetworkService] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return store.visibleServices }
        return store.visibleServices.filter {
            $0.name.localizedStandardContains(query) || $0.interface.localizedStandardContains(query)
        }
    }

    private var findService: (() -> Void)? {
        #if compiler(>=6.0)
        if #available(macOS 15, *), !store.busy {
            return {
                sidebarVisible = true
                searchFocused = true
            }
        }
        #endif
        return nil
    }

    @ViewBuilder private var searchableSidebar: some View {
        let list = sidebar.searchable(text: $search, placement: .sidebar, prompt: "Search services")
        #if compiler(>=6.0)
        if #available(macOS 15, *) {
            list.searchFocused($searchFocused)
        } else {
            list
        }
        #else
        list
        #endif
    }

    private var sidebar: some View {
        let results = matches
        let selection = Binding<String?>(
            get: { results.contains { $0.id == store.selection } ? store.selection : nil },
            set: requestSelection
        )
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Location").font(.subheadline.bold()).foregroundStyle(.secondary)
                Picker("Location", selection: Binding(get: { store.locationID }, set: requestLocation)) {
                    ForEach(store.locations) { location in
                        Text(location.label).tag(Optional(location.id))
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .help("Filter services without changing the system’s active location.")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            List(selection: selection) {
                Section("Network Services") {
                    ForEach(results) { service in
                        Label {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 4) {
                                    Text(service.name).lineLimit(1)
                                    if !service.enabled {
                                        Image(systemName: "pause.circle")
                                            .help("This network service is disabled")
                                    }
                                }
                                if showProxySummary {
                                    Text(service.configuration.summary)
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        } icon: {
                            Image(systemName: service.symbol)
                        }
                        .padding(.vertical, 4)
                        .help(service.name)
                        .tag(service.id)
                    }
                }
            }
            .listStyle(.sidebar)
            .overlay {
                if results.isEmpty && !search.isEmpty {
                    Text("No matching services").foregroundStyle(.secondary)
                }
            }
            Text(results.count == 1 ? "1 service" : "\(results.count) services")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(16)
        }
    }

    private var subtitle: String {
        guard let service = store.selected else { return "" }
        return service.location + " · " + service.interface + (service.enabled ? "" : " · Disabled")
    }

    private func copyMenu(for service: NetworkService) -> some View {
        Menu {
            ForEach(store.locations) { location in
                let sources = location.services(in: store.services).filter { $0.id != service.id && $0.supportsProxies }
                if !sources.isEmpty {
                    Section(location.label) {
                        ForEach(sources) { source in
                            Button(source.name) { store.copy(from: source) }
                        }
                    }
                }
            }
        } label: {
            Label("Copy From…", systemImage: "doc.on.doc")
                .labelStyle(.titleAndIcon)
        }
        .disabled(store.busy || !store.services.contains { $0.id != service.id && $0.supportsProxies })
        .help("Copy another service’s proxy settings into this draft")
    }

    @ViewBuilder private var detail: some View {
        if let service = store.selected {
            if service.supportsProxies {
                editor(for: service)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "network.badge.shield.half.filled").font(.largeTitle)
                    Text("Proxy settings are unavailable for this service").font(.headline)
                    Text("Services managed privately by a VPN app cannot be edited here unless they expose proxy settings to SystemConfiguration.")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 360)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            VStack(spacing: 12) {
                Image(systemName: "network").font(.system(size: 38)).foregroundStyle(.secondary)
                Text(store.busy ? "Loading network services…" : "No services in this location").font(.title3)
                Button("Refresh", action: requestRefresh)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func editor(for service: NetworkService) -> some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Toggle("Use proxy settings for this service", isOn: $store.draft.protocolEnabled)
                }
                Section("Manual Proxies") {
                    EndpointRow(title: "HTTP", endpoint: $store.draft.http)
                    EndpointRow(title: "HTTPS", endpoint: $store.draft.https)
                    EndpointRow(title: "SOCKS", endpoint: $store.draft.socks)
                }
                .disabled(!store.draft.protocolEnabled)

                Section("Automatic Proxies") {
                    Toggle("Automatic Proxy Configuration (PAC)", isOn: $store.draft.pacEnabled)
                    TextField("PAC URL", text: $store.draft.pacURL, prompt: Text(verbatim: "https://example.com/proxy.pac"))
                        .disabled(!store.draft.pacEnabled)
                    Toggle("Auto Proxy Discovery", isOn: $store.draft.discoveryEnabled)
                }
                .disabled(!store.draft.protocolEnabled)

                Section {
                    TextEditor(text: $store.draft.bypass)
                        .font(.body)
                        .scrollContentBackground(.hidden)
                        .frame(height: 65)
                        .accessibilityLabel("Hosts and domains that bypass proxies")
                    Toggle("Exclude simple hostnames", isOn: $store.draft.excludeSimpleHostnames)
                } header: {
                    Text("Bypass These Addresses")
                } footer: {
                    Text("Separate hosts and domains with commas. Examples: localhost, 127.0.0.1, *.local.")
                }
                .disabled(!store.draft.protocolEnabled)

                if service.requiresAuthentication {
                    Label("Existing proxy authentication is preserved. This app does not edit or copy Keychain credentials.", systemImage: "key")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .toggleStyle(.switch)
            .frame(minHeight: 0, maxHeight: .infinity)
            if store.notice != nil || store.dirty {
                status
            }
        }
    }

    @ViewBuilder private var applyButton: some View {
        let button = Button(store.needsApply && !store.dirty ? "Retry Apply" : "Apply") {
            Task { await store.apply() }
        }
        .disabled(store.busy || (!store.dirty && !store.needsApply))
        .keyboardShortcut("s", modifiers: .command)

        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            button.buttonStyle(.glassProminent)
        } else {
            button.buttonStyle(.borderedProminent)
        }
        #else
        button.buttonStyle(.borderedProminent)
        #endif
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let notice = store.notice {
                Text(notice).lineLimit(3).help(notice)
            } else if store.dirty {
                Text("Unsaved changes")
            }
            if store.dirty {
                Text("Saving may require administrator authorization").foregroundStyle(.secondary)
            }
        }
        .font(.caption)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background)
    }
}

private struct EndpointRow: View {
    let title: String
    @Binding var endpoint: ProxyEndpoint
    var body: some View {
        HStack(spacing: 12) {
            Text(title).frame(width: 52, alignment: .leading)
            HStack(spacing: 10) {
                TextField("Server", text: $endpoint.host, prompt: Text("Server"))
                    .accessibilityLabel("\(title) server")
                TextField("Port", text: $endpoint.port, prompt: Text("Port"))
                    .accessibilityLabel("\(title) port")
                    .frame(width: 74)
            }
            .textFieldStyle(.roundedBorder)
            .labelsHidden()
            .disabled(!endpoint.enabled)
            Toggle(title, isOn: $endpoint.enabled).labelsHidden()
        }.padding(.vertical, 2)
    }
}
