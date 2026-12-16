import KdeckKit
import SwiftUI

extension Rollout {
    var tint: Color {
        switch self {
        case .stalled: .red
        case .updating: .blue
        case .complete: .green
        case .paused: .orange
        default: .secondary
        }
    }
    var symbol: String {
        switch self {
        case .stalled: "exclamationmark.triangle.fill"
        case .updating: "arrow.triangle.2.circlepath"
        case .complete: "checkmark.circle.fill"
        case .paused: "pause.circle.fill"
        case .zero: "minus.circle"
        case .unknown: "questionmark.circle"
        }
    }
}

extension Workload {

    var shortImage: String {
        raw.spec.template.spec.containers.list.map {
            String($0.image.text.split(separator: "/").last ?? "")
        }.joined(separator: ", ").or("—")
    }
}

struct RolloutLabel: View {
    let state: Rollout
    var body: some View {
        Label {
            Text(state.rawValue).lineLimit(1)
        } icon: {
            Image(systemName: state.symbol).foregroundStyle(state.tint)
        }
        .fontWeight(.medium)
    }
}

private struct Stat: View {
    let title: String, value: String, icon: String
    var color = Color.accentColor
    var body: some View {
        HStack(spacing: Space.md) {
            Image(systemName: icon).font(.title2).foregroundStyle(color)
                .frame(width: 36, height: 36).background(color.opacity(0.10), in: .circle)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(title).foregroundStyle(.secondary).font(.callout.weight(.medium))
                Text(value).font(.title2.weight(.semibold)).monospacedDigit()
            }.lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
}

@Observable private final class WorkloadHover { var id: String? }

struct Overview: View {
    @Bindable var space: Workspace
    @State private var hovered = WorkloadHover()
    @State private var compact = false
    @FocusState private var focus: Bool
    private var filtered: [Workload] {
        space.workloads.filter { w in
            (space.filter.isEmpty
                || [w.name, w.images, w.namespace].contains { $0.localizedCaseInsensitiveContains(space.filter) })
                && (space.status == "All rollouts" || space.status == w.state.rawValue)
        }.sorted(using: space.workloadSort)
    }
    private var summary: some View {
        let all = space.workloads
        let stalled = all.filter { $0.state == .stalled }.count
        let unready = all.flatMap(\.pods).filter { !$0.ready }.count
        let ready = all.reduce(0) { $0 + $1.ready }
        let desired = all.reduce(0) { $0 + $1.desired }
        return HStack(spacing: Space.lg) {
            Stat(
                title: "Deployments", value: space.stale ? "\(all.count) visible" : "\(all.count)",
                icon: "square.3.layers.3d")
            Stat(
                title: "Replicas ready", value: "\(ready) of \(desired)", icon: "square.stack.3d.up",
                color: ready == desired && desired > 0 ? .green : .secondary)
            Stat(
                title: "Stalled rollouts", value: "\(stalled)", icon: "exclamationmark.triangle",
                color: stalled == 0 ? .secondary : .red)
            Stat(
                title: "Unready Pods", value: space.coverage ? "\(unready)" : "—", icon: "cube",
                color: unready == 0 ? .secondary : .orange)
        }
    }
    var body: some View {
        let rows = filtered
        let all = space.workloads
        VStack(spacing: 0) {
            VStack(spacing: Space.xl) {
                summary.gridProbe("summary", area: "overview")
                HStack(spacing: Space.md) {
                    HStack(spacing: Space.sm) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Filter workloads", text: $space.filter).textFieldStyle(.plain).focused($focus)
                            .onExitCommand {
                                space.filter = ""
                                focus = false
                            }
                        if !space.filter.isEmpty {
                            Button("Clear Filter", systemImage: "xmark.circle.fill") { space.filter = "" }
                                .labelStyle(.iconOnly).buttonStyle(.plain).help("Clear the workload filter (Esc)")
                        }
                    }.padding(Space.sm).background(.quaternary.opacity(0.55), in: .rect(cornerRadius: 8)).frame(
                        maxWidth: 360)
                    Picker("Rollout", selection: $space.status) {
                        Text("All rollouts").tag("All rollouts")
                        ForEach(Rollout.allCases, id: \.self) { state in Text(state.rawValue).tag(state.rawValue) }
                    }.labelsHidden().frame(width: 152)
                    Spacer(minLength: Space.xs)
                    Text("\(rows.count) of \(all.count)").foregroundStyle(.secondary).monospacedDigit()
                    Button("Nodes", systemImage: "server.rack") { space.showingNodes = true }
                        .help("Show usage across all nodes (⇧⌘N)")
                    Button("Show Logs", systemImage: "text.alignleft") {
                        if let w = space.selectedWorkload { space.open(w, tab: .logs) }
                    }
                    .disabled(space.selectedWorkload == nil || !rows.contains { $0.id == space.selected })
                    .help("Show logs for the selected workload (⌘L)")
                }.gridProbe("filters", area: "overview")
            }.padding(.horizontal, Space.margin).padding(.top, Space.margin).padding(.bottom, Space.md)
                .gridArea("overview")
            ScrollViewReader { reader in
                Table(of: Workload.self, selection: $space.selected, sortOrder: $space.workloadSort) {
                    TableColumn("Name", value: \.name) { w in
                        cell(w) {
                            HStack(spacing: Space.sm) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(w.name).fontWeight(.semibold).lineLimit(1)
                                        .foregroundStyle(
                                            hovered.id == w.id && space.selected != w.id ? Color.accentColor : .primary)
                                    if space.scope.showsNamespaces {
                                        Text(w.namespace).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                                    .opacity(hovered.id == w.id ? 1 : 0)
                            }
                        }.help("Open \(w.namespace) / \(w.name)\n\(w.images)")
                    }.width(min: 128, ideal: 200)
                    TableColumn("Ready", value: \.ready) { w in
                        cell(w) {
                            HStack(spacing: Space.sm) {
                                ProgressView(value: min(Double(w.ready) / Double(max(w.desired, 1)), 1))
                                    .progressViewStyle(.linear).tint(w.ready >= w.desired ? .green : .orange)
                                    .frame(maxWidth: 72)
                                Text("\(w.ready) / \(w.desired)").monospacedDigit().lineLimit(1)
                            }
                        }
                    }.width(min: 96, ideal: 136)
                    TableColumn("Rollout", value: \.rank) { w in
                        cell(w) { RolloutLabel(state: w.state) }.help(w.reason)
                    }.width(min: 116, ideal: 140)
                    TableColumn("Restarts", value: \.restarts) { w in
                        cell(w) {
                            Text(space.coverage(in: w.namespace) ? "\(w.restarts)" : "—")
                                .monospacedDigit().foregroundStyle(w.restarts > 2 ? Color.orange : .secondary)
                        }
                    }.width(72)
                    if !compact {
                        TableColumn("Image", value: \.images) { w in
                            cell(w) {
                                Text(w.shortImage).font(.system(.callout, design: .monospaced)).lineLimit(1)
                                    .truncationMode(
                                        .middle)
                            }.help(w.images)
                        }.width(min: 88, ideal: 188)
                    }
                    TableColumn("Logs") { w in
                        Button("Show Logs", systemImage: "text.alignleft") { space.open(w, tab: .logs) }
                            .buttonStyle(.borderless).labelStyle(.iconOnly).accessibilityLabel(
                                "Show logs for " + w.namespace + " / " + w.name
                            ).help("Show logs for " + w.name)
                            .pointerStyle(.link)
                    }.width(44)
                } rows: {
                    ForEach(rows) { w in
                        TableRow(w).onHover { inside in
                            if inside { hovered.id = w.id } else if hovered.id == w.id { hovered.id = nil }
                        }
                    }
                }
                .allowsWindowActivationEvents()
                .tableStyle(.inset(alternatesRowBackgrounds: false))

                .contextMenu(forSelectionType: String.self) { ids in
                    if let w = rows.first(where: { ids.contains($0.id) }) {
                        Button("Show Health") { space.open(w) }
                        Button("Show Logs") { space.open(w, tab: .logs) }
                        Button("Show Pods") { space.open(w, tab: .pods) }
                    }
                } primaryAction: { ids in
                    if let w = rows.first(where: { ids.contains($0.id) }) { space.open(w) }
                }
                .onAppear { if let id = space.selected { reader.scrollTo(id) } }
                .onKeyPress(.return) {
                    if let w = rows.first(where: { $0.id == space.selected }) { space.open(w) }
                    return .handled
                }
                .overlay {
                    if rows.isEmpty {
                        ContentUnavailableView {
                            Label(
                                space.stale
                                    ? "Workloads unavailable"
                                    : all.isEmpty
                                        ? (space.scope.showsNamespaces
                                            ? "No Deployments in these namespaces" : "No Deployments in this namespace")
                                        : "No matches",
                                systemImage: "square.stack.3d.up.slash")
                        } actions: {
                            if all.isEmpty {
                                Button("Choose Namespaces") { space.showNamespace = true }
                            } else {
                                Button("Clear Filter") {
                                    space.filter = ""
                                    space.status = "All rollouts"
                                }
                            }
                        }
                    }
                }
            }
        }
        .onGeometryChange(for: Bool.self) {
            $0.size.width < 768
        } action: {
            compact = $0
        }
        .onChange(of: space.focusFind) { focus = true }
        .onChange(of: rows.map(\.id)) {
            if let selected = space.selected, !rows.contains(where: { $0.id == selected }) {
                space.selected = nil
            }
        }
    }
    private func cell<V: View>(_ work: Workload, @ViewBuilder label: () -> V) -> some View {
        Button {
            space.open(work)
        } label: {
            label().frame(maxWidth: .infinity, minHeight: 40, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain).pointerStyle(.link).allowsWindowActivationEvents()
            .accessibilityHint("Show health for " + work.name)
    }
}

struct Detail: View {
    @Bindable var space: Workspace
    let work: Workload
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.lg) {
                ViewThatFits(in: .horizontal) {
                    Label(work.namespace + " / Deployment", systemImage: "square.3.layers.3d").fixedSize()
                    Label(work.namespace, systemImage: "square.3.layers.3d").lineLimit(1).truncationMode(.middle)
                }.layoutPriority(1).help(work.namespace + " / " + work.name)
                Divider().frame(height: 16)
                RolloutLabel(state: work.state)
                Text("\(work.ready) of \(work.desired) ready").monospacedDigit().fixedSize()
                Divider().frame(height: 16)
                Label(work.shortImage, systemImage: "shippingbox").foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).help(work.images)
                Spacer(minLength: 0)
                Menu("Actions") {
                    Button("Restart Rollout…") { space.action = .restart }.disabled(
                        !work.restartable)
                    Button("Scale…") { space.action = .scale }
                }.fixedSize().disabled(space.stale || space.demo).help(
                    space.demo ? "Sample data is read-only" : "Review a rollout restart or scale change")
            }.gridProbe("identity", area: "detail").padding(.horizontal, Space.margin).padding(.vertical, Space.md)
                .gridArea("detail")
            if !space.outcome.isEmpty { Notice(text: space.outcome) { space.outcome = "" } }
            Divider()
            WorkloadPage(space: space, work: work).id(work.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

private struct WorkloadPage: View {
    let space: Workspace
    let work: Workload
    @State private var presented: Page?
    @State private var visitedPods = false
    var body: some View {
        ZStack(alignment: .topLeading) {
            // Keep the native selection list and its scroll position for this Deployment.
            if visitedPods {
                Pods(space: space, work: work)
                    .opacity(presented == .pods ? 1 : 0)
                    .allowsHitTesting(presented == .pods)
                    .accessibilityHidden(presented != .pods)
            }
            switch presented {
            case .health: Health(space: space, work: work)
            case .pods: EmptyView()
            case .logs: LogsView(space: space, work: work, logs: space.logs)
            case .rollouts: Revisions(space: space, work: work)
            case .events: Events(space: space, work: work)
            case nil: ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .overlay {
            PageLoader(space: space) { target in
                if target == .pods { visitedPods = true }
                presented = target
            }
        }
    }
}

// Observe the requested tab separately, without invalidating the outgoing page.
private struct PageLoader: View {
    let space: Workspace
    let present: (Page) -> Void
    var body: some View {
        let target = space.page
        Color.clear.allowsHitTesting(false).task(id: target) {
            // Let the toolbar commit its new selection before constructing a table or log list.
            await Task.yield()
            guard !Task.isCancelled, target == space.page else { return }
            present(target)
        }
    }
}
