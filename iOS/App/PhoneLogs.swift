import KdeckKit
import SwiftUI

struct PhoneLogs: View {
    let space: Workspace
    let work: Workload
    @Bindable var logs: LogModel
    let active: Bool
    private struct Input: Equatable {
        let active: Bool
        let request: LogModel.StreamRequest
        let epoch: UUID
    }
    @State private var reconnect = false

    // Only observe stream identity here. Rendering a new batch must not rebuild
    // the source list for every Pod in the deployment.
    var body: some View {
        let request = logs.request(work)
        let problem =
            request.history || !request.sources.isEmpty
            ? nil
            : logs.sourceProblem(work, covered: space.coverage(for: work))
        PhoneLogPanel(
            space: space, work: work, logs: logs, active: active,
            sourceProblem: problem, reconnect: reconnect
        )
        .task(id: Input(active: active, request: request, epoch: space.epoch)) {
            guard active else {
                logs.stop()
                reconnect = true
                return
            }
            if !logs.initialized { logs.select(work, binding: space.binding) }
            guard !Task.isCancelled else { return }
            logs.sync(work, space: space)
        }
        .onDisappear {
            logs.stop()
            if !logs.history { logs.clearSource() }
        }
        .onChange(of: request) { old, new in
            if old.history != new.history || old.previous != new.previous || old.podID != new.podID
                || old.container != new.container
            {
                reconnect = false
            }
        }
    }
}

private struct PhoneLogPanel: View {
    let space: Workspace
    let work: Workload
    @Bindable var logs: LogModel
    let active: Bool
    let sourceProblem: String?
    let reconnect: Bool
    @State private var filters = false
    @State private var issuesExpanded = false
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.verticalSizeClass) private var height

    private var compact: Bool { type >= .xxLarge || height == .compact }
    private var mode: some View {
        Menu {
            Picker(
                "Log source",
                selection: Binding(
                    get: { logs.history ? "History" : logs.previous ? "Previous" : "Live" },
                    set: { choice in
                        logs.history = choice == "History"
                        logs.previous = choice == "Previous"
                    }
                )
            ) {
                Text("Live").tag("Live")
                if logs.previous
                    || (!logs.podID.isEmpty && !logs.container.isEmpty && (logs.included.first?.restarts ?? 0) > 0)
                {
                    Text("Previous").tag("Previous")
                }
                Text("History").tag("History")
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: logs.history ? "clock" : logs.previous ? "backward.end" : "waveform")
                Text(logs.history ? "History" : logs.previous ? "Previous" : "Live")
                Image(systemName: "chevron.down").font(.caption.bold())
            }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
        }.accessibilityHint("Choose live or historical logs")
    }

    var body: some View {
        VStack(spacing: 0) {
            if height != .compact && !type.isAccessibilitySize {
                PhoneSectionHeader(title: "Logs") { entryCount }
                    .padding(.horizontal, 36).padding(.top, 16).padding(.bottom, 8)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    mode.layoutPriority(1)
                    Spacer(minLength: 0)
                    sourceButton
                    if !logs.history && !logs.previous {
                        if logs.tail == .paused {
                            Text("Paused").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                                .frame(minHeight: 44)
                        } else {
                            Button {
                                logs.pause()
                            } label: {
                                Image(systemName: "pause.fill")
                                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                            }
                            .accessibilityLabel("Pause live logs")
                            .disabled(!active || sourceProblem != nil)
                        }
                    } else if logs.history && compact {
                        searchButton
                    }
                }
                if !compact { fields }
                ViewThatFits(in: .vertical) {
                    status.fixedSize(horizontal: false, vertical: true)
                    ScrollView { status }
                }
                .frame(maxHeight: height == .compact ? 60 : 100)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, compact ? 4 : 12)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 24))
            .padding(.horizontal, 16).padding(.vertical, 4)
            PhoneLogRows(
                space: space, work: work, logs: logs, active: active,
                emptyMessage: emptyMessage
            )
            .id(logs.history)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if active && !logs.history && !logs.previous && logs.tail != .following {
                    followButton
                }
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .sheet(isPresented: $filters) { options }
        .sheet(item: $logs.inspected) { row in
            NavigationStack {
                List {
                    Section("Source") {
                        LabeledContent("Cluster", value: space.active?.displayName ?? space.connectionName)
                        LabeledContent("Namespace", value: work.namespace)
                        Text(row.timestamp)
                        Text(row.pod + " / " + row.container)
                        if !row.severity.isEmpty { Text(row.severity) }
                    }
                    Section("Message") {
                        Text(row.message).font(.body.monospaced())
                        Button("Copy Message", systemImage: "doc.on.doc") { UIPasteboard.general.string = row.message }
                    }
                    if row.original != row.message {
                        Section("Payload") {
                            Text(row.original).font(.footnote.monospaced())
                            Button("Copy Payload") { UIPasteboard.general.string = row.original }
                        }
                    }
                }.textSelection(.enabled).navigationTitle("Log Entry")
                    .toolbar { Button("Done") { logs.inspected = nil } }
            }
        }
        .onChange(of: logs.included) { issuesExpanded = false }
        .onChange(of: logs.filter) { logs.filterChanged() }
        .onChange(of: logs.phrase) { logs.resetHistory() }
        .onChange(of: logs.range) { logs.resetHistory() }
        .onChange(of: logs.from) { logs.resetHistory() }
        .onChange(of: logs.to) { logs.resetHistory() }
    }

    @ViewBuilder private var fields: some View {
        if logs.history {
            HStack {
                PhoneSearchField(prompt: "Search Cloud Logging", text: $logs.phrase).submitLabel(.search)
                    .onSubmit { search() }
                searchButton.buttonStyle(.borderless)
            }
        }
        PhoneSearchField(prompt: "Filter loaded messages", text: $logs.filter)
    }
    private var searchButton: some View {
        Button {
            if logs.searching { logs.cancelSearch() } else { search() }
        } label: {
            Group {
                if compact {
                    Image(systemName: logs.searching ? "xmark" : "magnifyingglass")
                } else {
                    Text(logs.searching ? "Cancel" : "Search")
                }
            }.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                .accessibilityLabel(logs.searching ? "Cancel" : "Search")
        }.disabled(!logs.searching && !canSearch)
    }

    private var canSearch: Bool {
        active && !logs.needsHistoryPod && logs.config != nil
            && (logs.scope != "Labels" || logs.unambiguous(work, space: space))
    }
    private func search() {
        guard canSearch && !logs.searching else { return }
        logs.search(work, space: space)
        filters = false
    }

    private var entryCount: some View {
        let count = logs.visible.count
        let reading = !logs.history && !logs.previous && logs.tail == .reading
        let stats = logs.filter.isEmpty ? "\(count) entries" : "\(count) of \(logs.total)"
        return Text((reading ? "Reading · " : "") + stats + " · UTC").font(.caption).monospacedDigit()
    }

    private var sourceName: String {
        if logs.history { return "Filters" }
        if logs.limited { return "\(logs.included.count) of \(logs.streamCount) sources" }
        if !logs.pod.isEmpty {
            return Workload.podLabel(logs.pod, deployment: work.name)
        }
        if !logs.container.isEmpty { return logs.container }
        if logs.included.isEmpty { return "Sources" }
        return logs.included.count == 1 ? "1 source" : "\(logs.included.count) sources"
    }

    private var sourceButton: some View {
        Button {
            filters = true
        } label: {
            HStack(spacing: 4) {
                if logs.limited && !logs.history {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                if !type.isAccessibilitySize {
                    if logs.limited && !logs.history {
                        ViewThatFits(in: .horizontal) {
                            Text(sourceName)
                            Text("\(logs.included.count) / \(logs.streamCount)")
                        }.font(.footnote.weight(.medium)).monospacedDigit()
                    } else {
                        Text(sourceName).font(.footnote.weight(.medium)).lineLimit(1).truncationMode(.middle)
                    }
                }
                Image(
                    systemName: logs.filter.isEmpty
                        ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
            }.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Log filters")
        .accessibilityValue(
            logs.history || logs.pod.isEmpty ? sourceName : logs.pod + " / " + logs.container.or("All containers")
        )
        .accessibilityHint("Choose sources and inspect coverage")
    }

    private var followButton: some View {
        let paused = logs.tail == .paused
        let action = paused ? "Resume" : "Jump to latest"
        let count = logs.filter.isEmpty ? "\(logs.unseen) new" : "\(logs.unseen) received"
        let label = logs.unseen > 0 ? action + " · " + count : action
        return Button {
            logs.resume()
        } label: {
            ViewThatFits(in: .horizontal) {
                Label(label, systemImage: paused ? "play.fill" : "arrow.down")
                Text(action)
            }
            .font(.subheadline.weight(.semibold))
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .accessibilityLabel(label)
        .accessibilityHint(paused ? "Resume paused logs" : "Stop reading earlier entries and follow live logs")
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: 4) {
            if height == .compact || type.isAccessibilitySize { entryCount }
            if compact {
                Text([space.active?.displayName ?? space.connectionName, work.namespace, work.kind.rawValue].joined(separator: " / "))
                if !logs.filter.isEmpty { Text("Filter · " + logs.filter) }
            }
            if space.demo || space.stale { PhoneStatus(space: space) }
            if !space.coverage(for: work) { Text("Partial Pod data") }
            if logs.history {
                Text(scopeLabel + " · " + logs.container.or("All containers")).foregroundStyle(.primary)
                if work.kind == .statefulSet && logs.scope != "Namespace" { Text(work.historyHint) }
                if let query = logs.submitted {
                    Text("Local · " + query.start.formatted() + " – " + query.end.formatted())
                } else {
                    Text(logs.range == 0 ? "Custom interval" : "Last \(logs.range) min")
                }
                if logs.config == nil {
                    Text("Connect to GKE to search Cloud Logging.")
                } else if logs.needsHistoryPod {
                    Text("Choose a Pod in Filters.")
                } else if logs.scope == "Labels" && !logs.unambiguous(work, space: space) {
                    Text("No unique labels. Choose a Pod or namespace in Filters.")
                }
                if logs.searching { ProgressView("Searching…") }
                if !logs.notice.isEmpty { Text(logs.notice) }
            } else {
                if type.isAccessibilitySize {
                    Text(sourceName).foregroundStyle(.primary)
                }
                if logs.limited && !logs.pod.isEmpty {
                    Text(Workload.podLabel(logs.pod, deployment: work.name)).accessibilityLabel(logs.pod)
                }
                if !logs.container.isEmpty && (!logs.pod.isEmpty || logs.limited) {
                    Text("Container · " + logs.container).foregroundStyle(.primary)
                }
                if !logs.replacementNotice.isEmpty { Text(logs.replacementNotice) }
                if let problem = sourceProblem {
                    Text(problem)
                    if logs.followableReplacement(in: work) != nil {
                        Button { logs.followReplacement(in: work) } label: {
                            Text("Follow Replacement").frame(minHeight: 44).contentShape(Rectangle())
                        }
                    }
                }
                if !logs.errors.isEmpty {
                    DisclosureGroup("Stream issues", isExpanded: $issuesExpanded) {
                        Text(logs.errorSummary).textSelection(.enabled)
                    }
                }
                let skipped = logs.dropped + logs.live.dropped
                if skipped > 0 { Text("\(skipped) older entries discarded") }
                if reconnect && active && !space.demo && !logs.previous && !logs.included.isEmpty {
                    Text("New session after reconnect. Earlier lines may be missing.")
                }
            }
        }.font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyMessage: String? {
        guard logs.visible.isEmpty, !logs.searching, logs.next.isEmpty, active else { return nil }
        if logs.history {
            guard logs.notice.isEmpty, canSearch else { return nil }
            if logs.submitted == nil { return "Search to load history." }
            return logs.total == 0 ? "No entries in this interval." : "No matching entries."
        }
        guard !logs.included.isEmpty, logs.errors.isEmpty else { return nil }
        if logs.tail == .paused { return "Paused. Resume to follow new entries." }
        if logs.total > 0 { return "No matching entries." }
        if logs.previous { return "No previous entries loaded." }
        return "Waiting for log entries…"
    }
    private var scopeLabel: String {
        switch logs.scope {
        case "Labels": work.kind == .statefulSet ? "StatefulSet" : "Workload labels"
        case "Pod": logs.pod.or("One Pod")
        default: "Entire namespace"
        }
    }
    private var containers: [String] {
        let pods = work.pods.filter { logs.podID.isEmpty || $0.id == logs.podID }
        return Set(
            pods.flatMap { $0.containers.map(\.name) }
                + work.raw.spec.template.spec.containers.list.map { $0.name.text }
        ).sorted()
    }
    private var options: some View {
        NavigationStack {
            Form {
                if compact { Section("Search and filter") { fields } }
                if logs.history {
                    Section("Cloud Logging") {
                        if let config = logs.config {
                            Text(
                                [config.account, config.project, config.location, config.cluster, work.namespace]
                                    .joined(separator: " / "))
                        }
                        Picker("Scope", selection: $logs.scope) {
                            Text(work.kind == .statefulSet ? "StatefulSet" : "Workload labels").tag("Labels")
                            Text("One Pod").tag("Pod")
                            Text("Entire namespace").tag("Namespace")
                        }
                        if work.kind == .statefulSet && logs.scope != "Namespace" {
                            Text(work.historyHint)
                        } else if logs.scope == "Labels" {
                            Text(
                                logs.unambiguous(work, space: space)
                                    ? "Shared or changed labels may affect results."
                                    : "Choose One Pod or Entire namespace. Workload labels are unavailable or ambiguous."
                            )
                        }
                        Picker("Time", selection: $logs.range) {
                            Text("15 minutes").tag(15)
                            Text("1 hour").tag(60)
                            Text("6 hours").tag(360)
                            Text("24 hours").tag(1440)
                            Text("Custom").tag(0)
                        }
                        if logs.range == 0 {
                            DatePicker("Start", selection: $logs.from)
                            DatePicker("End", selection: $logs.to)
                        }
                    }
                }
                Section("Source") {
                    LabeledContent("Cluster", value: space.active?.displayName ?? space.connectionName)
                    LabeledContent("Namespace", value: work.namespace)
                    if !logs.history || logs.scope == "Pod" {
                        NavigationLink {
                            PhoneSourcePicker(work: work, logs: logs)
                        } label: {
                            let name = Workload.podLabel(logs.pod, deployment: work.name)
                            let removed = !logs.podID.isEmpty && !work.pods.contains { $0.id == logs.podID }
                            LabeledContent(
                                "Pod",
                                value: name.isEmpty
                                    ? (logs.history ? "Choose a Pod" : "All Pods")
                                    : name + (removed ? " (removed)" : ""))
                        }
                    }
                    Picker("Container", selection: $logs.container) {
                        Text("All containers").tag("")
                        if !logs.container.isEmpty && !containers.contains(logs.container) {
                            Text(logs.container + " (removed)").tag(logs.container)
                        }
                        ForEach(containers, id: \.self) { Text($0).tag($0) }
                    }
                    if !logs.history {
                        Toggle("Previous instance", isOn: $logs.previous)
                            .disabled(
                                !logs.previous
                                    && (logs.podID.isEmpty || logs.container.isEmpty
                                        || (logs.sources(work).first?.restarts ?? 0) == 0)
                            )
                    }
                }
                if !logs.history && !logs.included.isEmpty {
                    Section {
                        if logs.limited {
                            Label(
                                "Live logs include the first \(LogModel.sourceLimit) of \(logs.streamCount) sources. Choose a Pod above or use History for a wider search.",
                                systemImage: "exclamationmark.triangle")
                        }
                        if !logs.previous { Text("Last 1,000 lines per source, then live updates.").font(.footnote) }
                        ForEach(logs.included, id: \.self) { source in Text(source.label).font(.footnote) }
                    } header: {
                        Text("Included sources")
                    }
                }
            }.navigationTitle("Log Filters").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { filters = false } }
        }
    }
}

private struct PhoneLogRows: View {
    let space: Workspace
    let work: Workload
    let logs: LogModel
    let active: Bool
    let emptyMessage: String?
    @State private var gestureStart: (y: CGFloat, request: UUID?)?

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(logs.visible) { row in
                        VStack(spacing: 0) {
                            Button {
                                logs.inspected = row
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    let stamp =
                                        logs.history && row.timestamp.count > 19
                                        ? String(row.timestamp.prefix(10)) + " " + row.clock : row.clock
                                    let name =
                                        logs.history ? row.pod : Workload.podLabel(row.pod, deployment: work.name)
                                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                                        Text(stamp).monospacedDigit().layoutPriority(1)
                                        Text(
                                            !logs.history && logs.pod == row.pod
                                                ? row.container : name + " / " + row.container
                                        )
                                        .lineLimit(1).truncationMode(.middle)
                                        .accessibilityLabel(row.pod + " / " + row.container)
                                    }.font(.caption).foregroundStyle(.secondary)
                                    Text(row.message).font(.footnote.monospaced()).lineLimit(5)
                                }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12).contentShape(
                                    Rectangle())
                            }.buttonStyle(.plain)
                            Divider()
                        }.id(row.id)
                    }
                    if logs.history && !logs.next.isEmpty {
                        Button("Load Older") { logs.search(work, space: space, older: true) }
                            .disabled(logs.searching || !active).padding()
                    }
                }.padding(.horizontal, 16)
            }.safeAreaPadding(.bottom, 12).scrollDismissesKeyboard(.interactively)
                .onChange(of: logs.included) { gestureStart = nil }
                .onChange(of: logs.previous) { gestureStart = nil }
                .onScrollPhaseChange { _, phase, context in
                    guard !logs.history, !logs.previous else { return }
                    let geometry = context.geometry
                    if phase == .interacting {
                        gestureStart = (geometry.contentOffset.y, logs.scrollRequest?.token)
                    } else if phase == .idle, let start = gestureStart {
                        gestureStart = nil
                        logs.scrolled(
                            start: start.y, end: geometry.contentOffset.y,
                            distanceToBottom: geometry.contentSize.height - geometry.visibleRect.maxY)
                        if logs.tail == .following, start.request != logs.scrollRequest?.token,
                            let last = logs.visible.last
                        {
                            reader.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
                .onChange(of: logs.scrollRequest) { _, target in
                    if let target, gestureStart == nil, logs.tail == .following {
                        reader.scrollTo(target.row, anchor: target.anchor)
                    }
                }
                .overlay {
                    if let emptyMessage {
                        Text(emptyMessage).multilineTextAlignment(.center).foregroundStyle(.secondary).padding()
                    }
                }
        }
    }
}

private struct PhoneSourcePicker: View {
    let work: Workload
    let logs: LogModel
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        let pods = work.matchingPods(search: search)
        List {
            option(nil)
            if !logs.podID.isEmpty && !work.pods.contains(where: { $0.id == logs.podID }) {
                Label(logs.pod + " (removed)", systemImage: "checkmark").foregroundStyle(.secondary)
            }
            if pods.isEmpty {
                if search.isEmpty { Text("No Pods available.") } else { ContentUnavailableView.search(text: search) }
            }
            ForEach(pods) { pod in option(pod) }
        }.navigationTitle("Choose a Pod").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: "Pod or node")
            .textInputAutocapitalization(.never).autocorrectionDisabled()
    }

    private func option(_ pod: Pod?) -> some View {
        let selected = logs.podID == (pod?.id ?? "")
        return Button {
            if !selected { logs.choosePod(pod) }
            dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    if let pod {
                        Text(Workload.podLabel(pod.name, deployment: work.name)).accessibilityLabel(pod.name)
                        PhonePodState(pod: pod).font(.footnote)
                        if !pod.node.isEmpty { Text(pod.node).font(.caption).foregroundStyle(.secondary) }
                    } else {
                        Text(logs.history ? "Clear Pod selection" : "All Pods")
                    }
                }
                Spacer()
                if selected { Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityHidden(true) }
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}
