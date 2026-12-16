import KdeckKit
import SwiftUI

@main struct Entry {
    @MainActor static func main() async {
        if let folder = ProcessInfo.processInfo.environment["APP_SNAPSHOT"] {
            await PreviewRunner.render(folder)
            return
        }
        if CommandLine.arguments.contains("--selftest") {
            do { try await SelfTest.run() } catch {
                print("FAIL", error)
                exit(1)
            }
            return
        }
        KdeckApp.main()
    }
}
struct KdeckApp: App {
    @State private var space = Workspace()
    var body: some Scene {
        let commands = space.commands
        Window("kdeck", id: "main") {
            Root(space: space)
                .frame(minWidth: 1000, minHeight: 620)
                .task { if CommandLine.arguments.contains("--demo") { space.showDemo() } else { space.bootstrap() } }
                .onDisappear { space.reset() }
        }
        .defaultSize(width: 1260, height: 760)
        .windowToolbarStyle(.unified)
        .commands {
            SidebarCommands()
            ToolbarCommands()
            CommandGroup(after: .toolbar) {
                Divider()
                ForEach(Array(Page.allCases.enumerated()), id: \.element) { index, tab in
                    Button("Show " + tab.rawValue) { space.switchPage(tab) }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
                        .disabled(!commands.canSwitchPage)
                }
            }
            CommandGroup(replacing: .newItem) {
                Button("Connect to GKE…") { space.showGoogle = true }
                Button("Open Kubeconfig…") { space.openFile() }.keyboardShortcut("o")
                Button("Explore Sample Cluster") { space.showDemo() }
            }
            CommandMenu("Cluster") {
                Button("Show Nodes") { space.showingNodes = true }.keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(space.showingNodes || space.detailID != nil || (!space.demo && space.api == nil))
                Button("Choose Context") { space.showContext = true }.keyboardShortcut("k").disabled(
                    !commands.canChooseContext)
                Button("Choose Namespaces") { space.showNamespace = true }.keyboardShortcut(
                    "k", modifiers: [.shift, .command]
                ).disabled(!commands.canChooseNamespaces)
                Button("Refresh") { space.refresh() }.keyboardShortcut("r").disabled(!commands.canRefresh)
                Button("Back") { space.back() }.keyboardShortcut("[").disabled(!commands.canGoBack)
                Divider()
                Button("Show Logs") { if let w = space.selectedWorkload { space.open(w, tab: .logs) } }
                    .keyboardShortcut("l").disabled(!commands.canShowLogs)
                Button("Find") { space.focusFind = UUID() }.keyboardShortcut("f").disabled(!commands.canFind)
                Button("Filter Logs") { space.focusFilter = UUID() }.keyboardShortcut(
                    "f", modifiers: [.command, .shift]
                ).disabled(!commands.canFilter)
                Button("Find Next") { space.logs.step(1) }.keyboardShortcut("g").disabled(!commands.canStep)
                Button("Find Previous") { space.logs.step(-1) }.keyboardShortcut("g", modifiers: [.command, .shift])
                    .disabled(!commands.canStep)
                Divider()
                ForEach([Change.restart, .scale]) { action in
                    Button(action.rawValue + "…") {
                        if space.commands.allows(action) { space.action = action }
                    }
                    .disabled(!commands.allows(action))
                }
            }
        }
    }
}

struct Root: View {
    @Bindable var space: Workspace
    @State private var compact = false

    var body: some View {
        NavigationSplitView {
            ConnectionsSidebar(space: space)
                .navigationSplitViewColumnWidth(min: 192, ideal: 232, max: 320)
        } detail: {
            WorkspaceContent(space: space)
                .onGeometryChange(for: Bool.self) {
                    $0.size.width < 980
                } action: {
                    compact = $0
                }
                .navigationTitle(space.showingNodes ? "Nodes" : space.detailID == nil ? "Workloads" : space.selectedWorkload?.name ?? "Workload")
                .navigationSubtitle(space.detailID == nil ? "" : space.selectedWorkload?.namespace ?? "")
                .toolbar {
                    if space.detailID != nil || space.showingNodes {
                        ToolbarItem(placement: .navigation) {
                            Button("Back", systemImage: "chevron.left") { space.back() }
                                .help("Return to Workloads (⌘[)")
                        }
                    }
                    if space.detailID != nil, space.selectedWorkload != nil {
                        ToolbarItem(placement: .principal) {
                            WorkloadTabs(space: space, compact: compact)
                        }
                        .sharedBackgroundVisibility(.hidden)
                    }
                    if !space.connectionName.isEmpty {
                        ToolbarItem(placement: .primaryAction) {
                            if space.showingNodes {
                                Label(space.active?.displayName ?? space.connectionName, systemImage: "server.rack")
                            } else {
                                ScopeBar(space: space, compact: compact && space.detailID != nil)
                            }
                        }
                        if !space.demo {
                            ToolbarSpacer(.fixed, placement: .primaryAction)
                            ToolbarItem(placement: .primaryAction) {
                                Button("Refresh", systemImage: "arrow.clockwise") { space.refresh() }
                                    .disabled(!space.commands.canRefresh).help("Refresh workloads (⌘R)")
                            }
                        }
                    }
                }
        }
        .background(WindowActivation())
        .overlay { if GridOverlay.enabled { GridOverlay() } }
        .sheet(isPresented: $space.showGoogle) { GoogleConnect(space: space) }
        .sheet(item: $space.pending) { context in TrustSheet(space: space, context: context) }
        .sheet(isPresented: $space.showContext) { ContextSheet(space: space) }
        .sheet(item: $space.action) { action in
            if let w = space.selectedWorkload, let api = space.api {
                ActionSheet(space: space, work: w, api: api, action: action)
            }
        }
    }
}

// Handle activation only for a direct click in this window. Background watch
// updates and clicks in sheets, popovers or other apps must never take focus.
private struct WindowActivation: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { ActivationView() }
    func updateNSView(_ view: NSView, context: Context) {}
    final class ActivationView: NSView {
        private var monitor: Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
            guard let window else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak window] event in
                guard let window, event.window === window, !event.modifierFlags.contains(.command),
                    window.attachedSheet == nil, NSApp.modalWindow == nil
                else { return event }
                if !NSApp.isActive { NSApp.activate() }
                if !window.isKeyWindow { window.makeKeyAndOrderFront(nil) }
                return event
            }
        }
    }
}

struct ConnectionsSidebar: View {
    @Bindable var space: Workspace
    var preview = false
    private enum Item: Hashable {
        case context(String)
        case native, sample
    }
    private var selection: Binding<Item?> {
        Binding {
            // The offscreen renderer cannot composite an AppKit sidebar selection material.
            if preview { return nil }
            if space.active?.native != nil { return .native }
            return space.demo ? .sample : space.active.map { .context($0.name) }
        } set: { choice in
            guard case .context(let name) = choice, space.active?.native != nil || name != space.active?.name,
                let context = space.connections.first(where: { $0.name == name })
            else { return }
            space.choose(context)
        }
    }

    var body: some View {
        List(selection: selection) {
            if let native = space.active?.native {
                Section("Google Account") {
                    let target = native.endpoint.target
                    cluster(target.name, icon: "cloud.fill", project: target.project, location: target.location)
                        .tag(Item.native).help(native.session.identity.email)
                }
            }
            ForEach([false, true], id: \.self) { google in
                let contexts = space.connections.filter { $0.google == google }
                if !contexts.isEmpty {
                    Section(google ? "Google Kubernetes Engine" : "Kubeconfig") {
                        ForEach(contexts) { context in
                            let parts = context.gkeParts
                            cluster(
                                context.displayName, icon: google ? "cloud" : "square.3.layers.3d",
                                project: parts?[1], location: parts?[2]
                            )
                            .tag(Item.context(context.name))
                            .help(context.name)
                            .contextMenu {
                                Button("Review Connection…") { space.choose(context) }
                                Button("Copy Context Name") { copyText(context.name) }
                            }
                        }
                    }
                }
            }
            if space.demo {
                Section("Sample data") {
                    cluster(
                        space.connectionName, icon: "cloud", project: Demo.binding.project,
                        location: Demo.binding.location
                    ).tag(Item.sample)
                }
            }
        }
        .listStyle(.sidebar).allowsWindowActivationEvents()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: Space.md) {
                Button("Connect to GKE…", systemImage: "cloud") { space.showGoogle = true }
                    .buttonStyle(.borderless).help("Choose a Google account, project and cluster")
                HStack(spacing: Space.sm) {
                    Button("Open Kubeconfig…", systemImage: "plus.circle") { space.openFile() }
                        .lineLimit(1).buttonStyle(.borderless).help("Open a kubeconfig file (⌘O)")
                    Spacer(minLength: 0)
                    Menu("More", systemImage: "ellipsis.circle") {
                        if space.demo {
                            Button("Leave Sample", systemImage: "xmark.circle") { space.bootstrap() }
                        } else {
                            Button("Explore Sample Cluster", systemImage: "play.circle") { space.showDemo() }
                        }
                        Button("Choose Context…", systemImage: "list.bullet") { space.showContext = true }.disabled(
                            space.connections.isEmpty)
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).labelStyle(.iconOnly).fixedSize()
                        .help("Choose a context or explore sample data")
                }
            }.padding(Space.lg)
        }
    }

    private func cluster(_ name: String, icon: String, project: String?, location: String?) -> some View {
        Label {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(name).fontWeight(.semibold)
                if let project, let location {
                    ViewThatFits(in: .horizontal) {
                        Text(project + " · " + location).fixedSize()
                        VStack(alignment: .leading, spacing: 2) {
                            Text(project).help(project)
                            Text(location).help(location)
                        }
                    }.font(.callout).foregroundStyle(.secondary)
                }
            }.lineLimit(1).truncationMode(.middle).padding(.vertical, Space.xs)
        } icon: {
            Image(systemName: icon)
        }
    }
}

struct ScopeBar: View {
    @Bindable var space: Workspace
    var compact = false
    var body: some View {
        HStack(spacing: Space.sm) {
            Button {
                space.showCluster.toggle()
            } label: {
                HStack(spacing: Space.xs) {
                    Image(
                        systemName: space.demo
                            ? "play.circle" : space.active?.google == true ? "cloud" : "square.3.layers.3d")
                    if !compact {
                        Text(space.active?.displayName ?? space.connectionName).lineLimit(1)
                            .truncationMode(.middle).frame(maxWidth: 140)
                    }
                }
            }.accessibilityLabel("Cluster " + space.connectionName)
                .help("Show cluster details · " + space.connectionName).popover(isPresented: $space.showCluster) {
                    ClusterInfo(space: space)
                }
            Divider().frame(height: 16)
            Button {
                space.showNamespace.toggle()
            } label: {
                HStack(spacing: Space.xs) {
                    if compact {
                        Image(systemName: "square.stack.3d.up")
                        if !space.scope.isAll { Text(String(space.scope.targets.count)).monospacedDigit() }
                    } else if space.scope.showsNamespaces {
                        Text(space.scope.label).fixedSize()
                    } else {
                        Text(space.scope.label).lineLimit(1).truncationMode(.middle).frame(maxWidth: 160)
                    }
                    Image(systemName: "chevron.down").font(.caption)
                }
            }.disabled(!space.commands.canChooseNamespaces).accessibilityLabel("Namespaces " + space.scope.summary)
                .popover(isPresented: $space.showNamespace) {
                    NamespacePicker(space: space)
                }.help(space.scope.summary + "\nChoose Namespaces (⇧⌘K)")
        }.fixedSize().allowsWindowActivationEvents()
    }
}
struct WorkspaceContent: View {
    @Bindable var space: Workspace
    var body: some View {
        VStack(spacing: 0) {
            if !space.problem.isEmpty {
                Notice(text: space.problem) { space.problem = "" }
            }
            if space.showingNodes {
                NodesView(space: space)
            } else if space.loading && space.workloads.isEmpty {
                ProgressView("Loading cluster…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if space.api == nil && !space.demo {
                ContentUnavailableView {
                    Label("Choose a Cluster", systemImage: "square.3.layers.3d")
                } description: {
                    Text(
                        space.connections.isEmpty
                            ? "Sign in with Google or open a trusted kubeconfig to inspect workloads and logs."
                            : "Choose a context to review the server and credentials before connecting.")
                } actions: {
                    if !space.connections.isEmpty {
                        Button("Choose Context") { space.showContext = true }.buttonStyle(.borderedProminent)
                    }
                    Button("Connect to GKE…") { space.showGoogle = true }
                    Button("Open Kubeconfig…") { space.openFile() }
                    Button("Explore Sample Cluster") { space.showDemo() }
                }
            } else {
                if !space.warnings.isEmpty {
                    Notice(text: space.warnings.joined(separator: "\n"), retry: true) { space.refresh() }
                }
                if space.detailID == nil {
                    Overview(space: space)
                } else if let w = space.selectedWorkload {
                    Detail(space: space, work: w)
                } else {
                    ContentUnavailableView(
                        "This workload no longer exists", systemImage: "square.dashed",
                        description: Text("Return to Workloads to choose another workload."))
                }
                Divider()
                HStack(spacing: 8) {
                    let sync = space.lastSync
                    let waiting = space.stale || sync == nil
                    Circle().fill(space.demo ? Color.secondary : waiting ? .orange : .green).frame(
                        width: 8, height: 8)
                    if space.demo {
                        Text("Sample data · No cluster connected")
                    } else if let sync {
                        Text(space.partial ? "Partial · Last sync" : space.stale ? "Stale · Last sync" : "Last sync")
                        Text(sync, style: .time)
                    } else {
                        Text(space.detailID != nil && space.page == .pods ? "Waiting for fresh Pod data" : "Waiting for fresh data")
                    }
                    Spacer()
                    if space.detailID == nil, let w = space.selectedWorkload {
                        Text(w.reason).lineLimit(1)
                        Button("Show Pods") { space.open(w, tab: .pods) }.buttonStyle(.link)
                    }
                }.font(.callout).foregroundStyle(.secondary).padding(.horizontal, 20).frame(height: 36)
            }
        }
    }
}

struct Notice: View {
    let text: String
    var retry = false
    var close: () -> Void
    var body: some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            ViewThatFits(in: .vertical) {
                Text(text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    Text(text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 92)
            }.frame(maxHeight: 92).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button(retry ? "Retry" : "Dismiss", action: close)
        }.padding(12).background(.orange.opacity(0.09))
    }
}

struct WorkloadTabs: View {
    let space: Workspace
    var compact = false
    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovered: Page?
    @FocusState private var focused: Page?

    var body: some View {
        let current = space.page
        HStack(spacing: 0) {
            ForEach(Page.allCases) { tab in
                Button {
                    space.switchPage(tab)
                } label: {
                    Text(tab.rawValue)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                        .foregroundStyle(.primary)
                        .frame(width: compact ? 60 : 68, height: 28)
                        .gridProbe("tab-\(tab.rawValue)", area: "workload-tabs", edge: nil)
                        .background {
                            if current == tab {
                                Capsule().fill(.primary.opacity(contrast == .increased ? 0.24 : 0.13))
                                    .matchedGeometryEffect(id: "selection", in: selection)
                            } else if hovered == tab {
                                Capsule().fill(.primary.opacity(0.06))
                            }
                        }
                        .padding(Space.xs)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focused($focused, equals: tab)
                .onKeyPress(keys: [.leftArrow, .rightArrow]) { key in
                    let pages = Page.allCases
                    guard key.modifiers.isEmpty, let index = pages.firstIndex(of: tab) else { return .ignored }
                    let next = index + (key.key == .leftArrow ? -1 : 1)
                    guard pages.indices.contains(next) else { return .ignored }
                    focused = pages[next]
                    space.switchPage(pages[next])
                    return .handled
                }
                .onHover { inside in
                    if inside { hovered = tab } else if hovered == tab { hovered = nil }
                }
            }
        }
        // Keep the entire cell clickable, with the same inset on all four sides of the selection.
        .fixedSize()
        .gridArea("workload-tabs", inset: Space.xs)
        .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: current)
        .background {
            Color.clear.glassEffect(.regular, in: .capsule)
                .background(.primary.opacity(0.08), in: Capsule())
        }
        .accessibilityRepresentation {
            Picker("Workload view", selection: Binding(get: { space.page }, set: space.switchPage)) {
                ForEach(Page.allCases) { tab in Text(tab.rawValue).tag(tab) }
            }.pickerStyle(.segmented)
        }
        .allowsWindowActivationEvents()
        .help("Switch workload views (⌘1–⌘5)")
    }
}
