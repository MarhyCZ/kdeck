import KdeckKit
import Network
import SwiftUI

@main struct KdeckPhone: App {
    @State private var space = Workspace()
    var body: some Scene {
        WindowGroup { PhoneRoot(space: space) }
    }
}

struct PhoneRoot: View {
    @Bindable var space: Workspace
    @Environment(\.scenePhase) private var phase
    @State private var suspended = false
    @State private var offline = false
    private var showingDetail: Binding<Bool> {
        Binding(get: { space.detailID != nil }, set: { if !$0 { space.back() } })
    }
    var body: some View {
        NavigationStack {
            Group {
                if space.api != nil || space.demo { PhoneWorkloads(space: space) } else { welcome }
            }
            .navigationTitle(space.api == nil && !space.demo ? "kdeck" : "Workloads")
            .navigationDestination(isPresented: $space.showingNodes) {
                NodesView(space: space, active: !suspended && (!offline || space.demo))
            }
            .navigationDestination(isPresented: showingDetail) {
                if let work = space.selectedWorkload {
                    PhoneDetail(space: space, work: work, active: !suspended && (!offline || space.demo))
                        .id(work.id)
                } else {
                    ContentUnavailableView(
                        "Workload unavailable", systemImage: "square.dashed",
                        description: Text("Return to Workloads and check the connection."))
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if offline && !space.demo && space.api != nil {
                Label("Offline · Check your network or VPN.", systemImage: "wifi.slash")
                    .frame(maxWidth: .infinity).padding(12).background(.bar)
            }
        }
        .sheet(isPresented: $space.showGoogle) { GoogleConnect(space: space) }
        .sheet(isPresented: $space.showNamespace) { PhoneNamespaces(space: space) }
        .sheet(item: $space.action) { action in
            if let work = space.selectedWorkload, let api = space.api {
                ActionSheet(space: space, work: work, api: api, action: action)
            }
        }
        .onChange(of: phase) { _, next in
            if next == .background {
                suspended = true
                space.suspend()
            } else if next == .active && suspended {
                suspended = false
                if !offline { space.refresh() }
            }
        }
        .task(id: suspended) {
            guard !suspended else { return }
            let paths = NWPathMonitor()
            defer { paths.cancel() }
            var last: NWPath?
            for await path in paths {
                guard !Task.isCancelled else { break }
                let changed = last != nil && last != path
                last = path
                let wasOffline = offline
                offline = path.status != .satisfied
                if !space.demo && space.api != nil {
                    if offline { space.suspend() } else if changed || wasOffline { space.refresh() }
                }
            }
        }
    }

    private var welcome: some View {
        ScrollView {
            VStack(spacing: 24) {
                Image(systemName: "square.3.layers.3d").font(.system(size: 64)).foregroundStyle(.tint)
                Text("Choose a Cluster").font(.title2.bold())
                Text("Check workloads, follow logs and review changes directly from your iPhone.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary)
                Button {
                    space.showGoogle = true
                } label: {
                    Label("Connect to GKE", systemImage: "cloud").frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).controlSize(.large)
                Button("Explore Sample Cluster") { space.showDemo() }
                Divider()
                Label(
                    "Private clusters may need a VPN. A localhost address on this phone can’t reach your Mac.",
                    systemImage: "network"
                )
                .font(.footnote).foregroundStyle(.secondary)
            }.padding(24)
        }
    }
}

struct PhoneSectionHeader<Status: View>: View {
    let title: String
    @ViewBuilder let status: () -> Status
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                heading
                Spacer(minLength: 0)
                status()
            }
            VStack(alignment: .leading, spacing: 4) {
                heading
                status()
            }
        }
        .font(.caption)
        .foregroundStyle(Color(uiColor: .secondaryLabel))
        .textCase(nil)
    }

    private var heading: some View {
        Text(title).font(.headline).accessibilityAddTraits(.isHeader)
    }
}

struct PhoneStatus: View {
    let space: Workspace
    var namespace: String? = nil
    var kind: String? = nil
    var body: some View {
        Group {
            if space.demo {
                Label("Sample data", systemImage: "play.circle")
                    .accessibilityLabel("Sample data, no cluster connected")
            } else if space.loading && space.workloads.isEmpty {
                Label("Connecting…", systemImage: "arrow.triangle.2.circlepath")
            } else if space.stale {
                Label("Stale · Waiting for fresh data", systemImage: "clock").foregroundStyle(.primary)
            } else if let date = space.lastActivity(in: namespace, kind: kind) {
                HStack(spacing: 4) {
                    Image(systemName: "clock").accessibilityHidden(true)
                    Text("Updated " + date.formatted(date: .omitted, time: .shortened)).monospacedDigit()
                }
            }
        }.font(.caption).foregroundStyle(Color(uiColor: .secondaryLabel))
    }
}

struct PhoneSearchField: View {
    let prompt: String
    @Binding var text: String
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(prompt, text: $text, prompt: Text(prompt).foregroundStyle(Color(uiColor: .secondaryLabel)))
                .textFieldStyle(.plain).focused($focused)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            if !text.isEmpty {
                Button {
                    text = ""
                    focused = true
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Clear " + prompt)
            }
        }
        .font(.subheadline)
        .padding(.leading, 12).frame(minHeight: 44)
        .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle()).onTapGesture { focused = true }
        .onDisappear { focused = false }
    }
}

struct PhoneWarnings: View {
    let space: Workspace
    var body: some View {
        if !space.warnings.isEmpty {
            DisclosureGroup {
                Text(space.warnings.joined(separator: "\n")).font(.footnote).textSelection(.enabled)
            } label: {
                Label("Connection details", systemImage: "exclamationmark.triangle")
                    .font(.subheadline).foregroundStyle(.primary)
            }
        }
    }
}

struct PhoneWorkloads: View {
    @Bindable var space: Workspace
    private var results: [Workload] {
        space.workloads.filter {
            space.filter.isEmpty || ($0.name + " " + $0.namespace).localizedCaseInsensitiveContains(space.filter)
        }
        .sorted(using: space.workloadSort)
    }
    var body: some View {
        let deployments = results
        List {
            Section {
                Button {
                    space.showGoogle = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: space.demo ? "play.circle" : "cloud").foregroundStyle(.tint).frame(width: 24)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(space.active?.displayName ?? space.connectionName).font(.headline)
                            if let b = space.binding {
                                Text(b.project + " · " + b.location).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.forward").font(.caption.bold()).foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityHint("Choose a cluster")
                Button {
                    space.showNamespace = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "square.3.layers.3d").foregroundStyle(.tint).frame(width: 24)
                        LabeledContent("Namespaces", value: space.scope.summary)
                        Image(systemName: "chevron.up.chevron.down").font(.caption.bold()).foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                Button { space.showingNodes = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "server.rack").foregroundStyle(.tint).frame(width: 24)
                        Text("Nodes")
                        Spacer()
                        Image(systemName: "chevron.forward").font(.caption.bold()).foregroundStyle(.secondary)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
                PhoneWarnings(space: space)
            }
            Section {
                if space.loading && space.workloads.isEmpty {
                    ProgressView("Loading workloads…")
                } else if deployments.isEmpty {
                    if !space.filter.isEmpty {
                        ContentUnavailableView.search(text: space.filter)
                    } else if space.stale {
                        Text("Check connection details or choose another namespace.")
                    } else {
                        Text("No Deployments in the selected namespaces.")
                    }
                }
                ForEach(deployments) { work in
                    Button {
                        space.open(work)
                    } label: {
                        PhoneWorkloadRow(work: work, covered: space.coverage(in: work.namespace))
                    }.buttonStyle(.plain).accessibilityHint("Show workload details")
                }
            } header: {
                PhoneSectionHeader(title: "Deployments · \(deployments.count)") {
                    PhoneStatus(space: space, kind: "deployments")
                }
            }
        }
        .listSectionSpacing(.compact)
        .searchable(text: $space.filter, prompt: "Workload or namespace")
        .refreshable { space.refresh() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Connections", systemImage: "ellipsis.circle") {
                    Button("Connect to GKE", systemImage: "cloud") { space.showGoogle = true }
                    if space.demo {
                        Button("Leave Sample") {
                            space.reset()
                            space.demo = false
                        }
                    } else {
                        Button("Refresh", systemImage: "arrow.clockwise") { space.refresh() }
                        Button("Disconnect", systemImage: "xmark.circle") {
                            space.reset()
                            space.api = nil
                            space.active = nil
                        }
                    }
                }
            }
        }
    }
}

struct PhoneWorkloadRow: View {
    let work: Workload
    let covered: Bool
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        let layout =
            type >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        HStack(spacing: 8) {
            layout {
                VStack(alignment: .leading, spacing: 4) {
                    Text(work.name).font(.headline).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                    Text(work.namespace).font(.subheadline).foregroundStyle(.secondary)
                    if !covered {
                        Text("Partial Pod data").font(.footnote)
                    } else if work.restarts > 0 {
                        PhoneRestarts(count: work.restarts).font(.footnote)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: type >= .xxLarge ? .leading : .trailing, spacing: 4) {
                    Text("\(work.ready) / \(work.desired) ready").monospacedDigit()
                        .accessibilityLabel("\(work.ready) of \(work.desired) ready")
                    PhoneRollout(work: work)
                }.font(.subheadline).layoutPriority(1)
            }
            Image(systemName: "chevron.forward").font(.caption.bold()).foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }.padding(.vertical, 4).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}

struct PhoneRestarts: View {
    let count: Int
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "arrow.clockwise").foregroundStyle(.orange).accessibilityHidden(true)
            Text(count == 1 ? "1 restart" : "\(count) restarts")
        }
    }
}

struct PhoneRollout: View {
    let work: Workload
    var body: some View {
        let (symbol, color): (String, Color) =
            switch work.state {
            case .complete: ("checkmark.circle.fill", .green)
            case .stalled: ("exclamationmark.triangle.fill", .red)
            case .updating: ("arrow.triangle.2.circlepath", .blue)
            case .paused: ("pause.circle.fill", .orange)
            case .zero: ("minus.circle", .secondary)
            case .unknown: ("questionmark.circle", .secondary)
            }
        HStack(spacing: 4) {
            Image(systemName: symbol).foregroundStyle(color).accessibilityHidden(true)
            Text(work.state.rawValue)
        }
    }
}

struct PhoneNamespaces: View {
    let space: Workspace
    @State private var draft: NamespaceDraft
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss
    init(space: Workspace) {
        self.space = space
        _draft = State(initialValue: NamespaceDraft(space.scope))
    }
    var body: some View {
        let manual = space.namespaces.isEmpty
        let available = Set(space.namespaces).union(space.scope.isAll ? [] : space.scope.targets).union(draft.names)
        let names = Namespaces.sorted(Array(available), search: manual ? "" : search)
        NavigationStack {
            List {
                if !manual {
                    TextField("Search namespaces", text: $search).textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                if manual {
                    Section("Namespace discovery unavailable") {
                        TextField("Enter a namespace", text: $search).autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        Button("Add Namespace") {
                            draft.toggle(search)
                            search = ""
                        }
                        .disabled(!Namespaces.valid(search) || draft.names.contains(search))
                    }
                }
                if space.allAllowed || draft.all { row("") }
                ForEach([false, true], id: \.self) { system in
                    let group = names.filter { Namespaces.system($0) == system }
                    if !group.isEmpty {
                        Section(system ? "System" : "Namespaces") {
                            ForEach(group, id: \.self) { row($0) }
                        }
                    }
                }
            }
            .navigationTitle("Namespaces").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") { if let next = draft.scope { space.switchScope(next) } }
                        .disabled(draft.scope == nil)
                }
            }
        }
    }
    private func row(_ value: String) -> some View {
        let selected = value.isEmpty ? draft.all : draft.names.contains(value)
        return Button {
            draft.toggle(value)
        } label: {
            HStack {
                Text(value.isEmpty ? "All Namespaces" : value).foregroundStyle(.primary)
                Spacer()
                if selected { Image(systemName: "checkmark") }
            }.contentShape(Rectangle())
        }.accessibilityAddTraits(selected ? .isSelected : [])
    }
}
