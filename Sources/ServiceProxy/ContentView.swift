import SwiftUI

struct ContentView: View {
    @ObservedObject var store: ServiceStore
    @State private var pendingSelection: String?
    @State private var pendingRefresh = false
    @State private var pendingLocation: String?
    @State private var changingLocation = false
    @State private var confirmDiscard = false

    var body: some View {
        NavigationSplitView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Network Services").font(.headline)
                    Picker("Location", selection: Binding(get: { store.locationID }, set: requestLocation)) {
                        ForEach(store.locations) { location in
                            Text(location.label).tag(Optional(location.id))
                        }
                    }
                    .pickerStyle(.menu)
                    .help("Filter services by network location. This does not change the system’s active location.")
                }.padding()
                List(selection: Binding(get: { store.selection }, set: requestSelection)) {
                    ForEach(store.visibleServices) { service in
                        HStack(spacing: 10) {
                            Image(systemName: service.symbol)
                                .font(.system(size: 19)).foregroundStyle(.secondary).frame(width: 25)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(service.name).lineLimit(1)
                                Text(service.configuration.summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            if !service.enabled { Image(systemName: "pause.circle").foregroundStyle(.tertiary).help("This network service is disabled") }
                        }.padding(.vertical, 5).tag(service.id)
                    }
                }
                Divider()
                HStack {
                    Text("\(store.visibleServices.count) services").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(action: requestRefresh) { Image(systemName: "arrow.clockwise") }.buttonStyle(.borderless).help("Refresh network services")
                }.padding(14)
            }
            .background { Rectangle().fill(.regularMaterial).ignoresSafeArea() }
            .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 320)
        } detail: {
            Group {
                if let service = store.selected {
                    editor(service)
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "network").font(.system(size: 38)).foregroundStyle(.secondary)
                        Text(store.busy ? "Loading network services…" : "No services in this location").font(.title3)
                        Button("Refresh", action: requestRefresh)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background { Color(nsColor: .windowBackgroundColor).ignoresSafeArea() }
        }
        .toolbarBackground(.hidden, for: .windowToolbar)
        .disabled(store.busy)
        .toolbar {
            ToolbarItem(placement: .status) {
                ProgressView()
                    .controlSize(.small)
                    .opacity(store.busy ? 1 : 0)
                    .accessibilityHidden(!store.busy)
            }
        }
        .task { await store.refresh() }
        .alert("Unable to Complete Operation", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("OK", role: .cancel) { store.error = nil }
        } message: { Text(store.error ?? "") }
        .confirmationDialog("Discard unsaved changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard Changes", role: .destructive) {
                if pendingRefresh { Task { await store.refresh() } }
                else if changingLocation { store.selectLocation(pendingLocation) }
                else { store.select(pendingSelection) }
                changingLocation = false
                pendingRefresh = false
            }
            Button("Keep Editing", role: .cancel) { pendingRefresh = false }
        } message: { Text("Your proxy changes have not been applied.") }
    }

    private func requestSelection(_ id: String?) {
        guard id != store.selection else { return }
        if store.dirty { pendingSelection = id; changingLocation = false; pendingRefresh = false; confirmDiscard = true }
        else { store.select(id) }
    }

    private func requestLocation(_ id: String?) {
        guard id != store.locationID else { return }
        if store.dirty {
            pendingLocation = id
            changingLocation = true
            pendingRefresh = false
            confirmDiscard = true
        } else { store.selectLocation(id) }
    }

    private func requestRefresh() {
        if store.dirty { changingLocation = false; pendingRefresh = true; confirmDiscard = true }
        else { Task { await store.refresh() } }
    }

    private func editor(_ service: NetworkService) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(service.name).font(.title2.bold())
                    Text(service.location + " · " + service.interface + (service.enabled ? " · Network service" : " · Disabled"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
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
                } label: { Label("Copy From…", systemImage: "doc.on.doc") }
                .fixedSize()
                .disabled(!service.supportsProxies || store.services.filter { $0.id != service.id && $0.supportsProxies }.isEmpty)
                .help("Copy another service’s proxy settings into this draft")
            }.padding(24)
            Divider()
            if service.supportsProxies {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        Toggle("Use proxy settings for this service", isOn: $store.draft.protocolEnabled)
                        Group {
                            ProxySection(title: "Manual Proxies") {
                                EndpointRow(title: "HTTP", endpoint: $store.draft.http)
                                Divider()
                                EndpointRow(title: "HTTPS", endpoint: $store.draft.https)
                                Divider()
                                EndpointRow(title: "SOCKS", endpoint: $store.draft.socks)
                            }
                            ProxySection(title: "Automatic Proxies") {
                                Toggle("Automatic Proxy Configuration (PAC)", isOn: $store.draft.pacEnabled)
                                TextField("PAC URL", text: $store.draft.pacURL, prompt: Text("https://example.com/proxy.pac"))
                                    .textFieldStyle(.roundedBorder)
                                    .disabled(!store.draft.pacEnabled)
                                Divider()
                                Toggle("Auto Proxy Discovery", isOn: $store.draft.discoveryEnabled)
                            }
                            ProxySection(title: "Bypass These Addresses") {
                                TextEditor(text: $store.draft.bypass)
                                    .font(.body)
                                    .frame(height: 65)
                                    .accessibilityLabel("Hosts and domains that bypass proxies")
                                Toggle("Exclude simple hostnames", isOn: $store.draft.excludeSimpleHostnames)
                            }
                            Text("Separate hosts and domains with commas. Examples: localhost, 127.0.0.1, *.local.")
                                .font(.caption).foregroundStyle(.secondary)
                        }.disabled(!store.draft.protocolEnabled)
                        if service.requiresAuthentication {
                            Label("Existing proxy authentication is preserved. This app does not edit or copy Keychain credentials.", systemImage: "key")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.switch)
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 0, maxHeight: .infinity)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "network.badge.shield.half.filled").font(.largeTitle)
                    Text("Proxy settings are unavailable for this service").font(.headline)
                    Text("Services managed privately by a VPN app cannot be edited here unless they expose proxy settings to SystemConfiguration.")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 360)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(store.notice ?? (store.dirty ? "Unsaved changes" : "Changes take effect after you click Apply"))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    if store.dirty { Text("Saving may require administrator authorization").font(.caption2).foregroundStyle(.tertiary) }
                }
                Spacer(minLength: 8)
                Button("Revert", action: store.revert).disabled(!store.dirty)
                Button(store.needsApply && !store.dirty ? "Retry Apply" : "Apply") { Task { await store.apply() } }
                    .buttonStyle(.borderedProminent).disabled((!store.dirty && !store.needsApply) || !service.supportsProxies)
                    .keyboardShortcut("s", modifiers: .command)
            }.padding(20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ProxySection<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            VStack(alignment: .leading, spacing: 12, content: content)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        }
    }
}

private struct EndpointRow: View {
    let title: String
    @Binding var endpoint: ProxyEndpoint
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(title, isOn: $endpoint.enabled)
            HStack(spacing: 12) {
                TextField("Server", text: $endpoint.host, prompt: Text("Server"))
                TextField("Port", text: $endpoint.port, prompt: Text("Port")).frame(width: 90)
            }
            .textFieldStyle(.roundedBorder)
            .disabled(!endpoint.enabled)
        }.padding(.vertical, 2)
    }
}
