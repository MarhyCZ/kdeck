import Charts
import KdeckKit
import SwiftUI

struct PhoneDetail: View {
    @Bindable var space: Workspace
    let work: Workload
    let active: Bool
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.verticalSizeClass) private var height
    @State private var revision: String?
    @State private var podSearch = ""
    @State private var attentionOnly = false
    private var context: String {
        [space.active?.displayName ?? space.connectionName, work.namespace, work.kind.rawValue].joined(separator: " / ")
    }

    var body: some View {
        VStack(spacing: 0) {
            if height != .compact && !type.isAccessibilitySize {
                identity.padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 12)
            }
            Divider()
            if !space.outcome.isEmpty {
                HStack {
                    ScrollView { Text(space.outcome).font(.callout).textSelection(.enabled) }.frame(maxHeight: 88)
                    Spacer()
                    Button {
                        space.outcome = ""
                    } label: {
                        Image(systemName: "xmark.circle").frame(width: 44, height: 44)
                    }.accessibilityLabel("Dismiss")
                }.padding(.horizontal, 12)
            }
            TabView(selection: Binding(get: { space.page }, set: { space.switchPage($0) })) {
                ForEach(Page.allCases) { page in
                    Tab(page.rawValue, systemImage: page.phoneSymbol, value: page) {
                        section(page)
                    }
                }
            }
        }
        .navigationTitle(work.name).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Actions") {
                    if work.kind == .statefulSet {
                        Text("StatefulSets are read-only.")
                    } else {
                    Button("Restart Rollout…", systemImage: "arrow.clockwise") { space.action = .restart }
                        .disabled(!space.commands.canRestart || !active)
                    Button("Scale…", systemImage: "plus.forwardslash.minus") { space.action = .scale }
                        .disabled(!space.commands.canScale || !active)
                    }
                    if space.demo {
                        Text("Sample data is read-only.")
                    } else {
                        Button("Refresh", systemImage: "arrow.triangle.2.circlepath") { space.refresh() }
                    }
                }
            }
        }
    }

    private var covered: Bool { space.coverage(for: work) }
    private var identity: some View {
        let layout =
            type.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            Text(context).foregroundStyle(.secondary).lineLimit(type.isAccessibilitySize ? nil : 2).truncationMode(
                .middle
            ).textSelection(.enabled)
            if !type.isAccessibilitySize { Spacer(minLength: 0) }
            Text("\(work.ready) / \(work.desired) replicas ready").monospacedDigit()
                .accessibilityLabel("\(work.ready) of \(work.desired) replicas ready")
                .layoutPriority(1)
        }.font(.footnote)
    }

    @ViewBuilder private func section(_ page: Page) -> some View {
        if page == .logs {
            // TabView can retain inactive tabs. Keep the stream lifetime tied to selection.
            if space.page == .logs {
                PhoneLogs(space: space, work: work, logs: space.logs, active: active)
            }
        } else {
            List {
                if height == .compact || type.isAccessibilitySize { identity }
                if space.stale || !covered || !space.warnings.isEmpty {
                    Section {
                        if space.stale { PhoneStatus(space: space) }
                        if !covered {
                            Label(
                                work.podAccessHint,
                                systemImage: "exclamationmark.triangle"
                            )
                            .font(.footnote).foregroundStyle(.primary)
                        }
                        PhoneWarnings(space: space)
                    }
                }
                switch page {
                case .health: health
                case .pods: pods
                case .rollouts:
                    if work.kind == .statefulSet {
                        StatefulRollouts(space: space, work: work, active: active && space.page == .rollouts) { name in
                            podSearch = ""
                            attentionOnly = false
                            revision = name
                            space.switchPage(.pods)
                        }
                    } else { revisions }
                case .events:
                    PhoneEvents(space: space, work: work, active: active && space.page == .events)
                        .id(work.eventUIDs).id(space.epoch)
                case .logs: EmptyView()
                }
            }
            .listSectionSpacing(.compact)
            .contentMargins(.top, 12, for: .scrollContent)
            .safeAreaPadding(.bottom, 12)
            .scrollDismissesKeyboard(.interactively)
            .refreshable { space.refresh() }
        }
    }

    private func header(_ title: String, kind: String? = nil) -> some View {
        PhoneSectionHeader(title: title) {
            if !space.stale { PhoneStatus(space: space, namespace: work.namespace, kind: kind ?? work.kind.resource) }
        }
    }

    private var rolloutTitle: some View {
        let layout =
            type >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            PhoneRollout(work: work).font(.headline)
            if !work.raw.revision.isEmpty {
                if type < .xxLarge { Spacer(minLength: 0) }
                Text("Revision " + work.raw.revision).font(.subheadline).foregroundStyle(.secondary)
            }
        }.frame(minHeight: 44)
    }

    @ViewBuilder private var rolloutSummary: some View {
        if work.reason == work.state.rawValue {
            rolloutTitle
        } else if work.state == .stalled {
            VStack(alignment: .leading, spacing: 4) {
                rolloutTitle
                Text(work.reason).font(.subheadline).textSelection(.enabled)
            }
        } else {
            DisclosureGroup {
                Text(work.reason).font(.subheadline).textSelection(.enabled)
            } label: {
                rolloutTitle
            }
        }
    }

    @ViewBuilder private var health: some View {
        Section {
            rolloutSummary
            if covered, let missing = work.missingReplicas {
                Label(missing, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            Group {
                let columns = type.isAccessibilitySize ? 1 : type >= .xLarge ? 2 : 4
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 4, alignment: .leading), count: columns),
                    alignment: .leading, spacing: 8
                ) {
                    stat("Updated", String(work.raw.status.updatedReplicas.int))
                    stat("Available", String(work.raw.status.availableReplicas.int))
                    stat("Desired", String(work.desired))
                    stat(
                        "Restarts", covered ? String(work.restarts) : "Partial", warning: !covered || work.restarts > 0)
                }
            }.padding(.vertical, 4)
        } header: {
            header("Health")
        }
        let concerns = work.matchingPods(attention: true).sorted { !$0.ready && $1.ready }
        if !concerns.isEmpty {
            Section("Unready or restarted · \(concerns.count)") {
                ForEach(concerns.prefix(2)) { pod in podRow(pod) }
                if concerns.count > 2 {
                    Button("View All Affected Pods") {
                        podSearch = ""
                        attentionOnly = true
                        revision = nil
                        space.switchPage(.pods)
                    }
                }
            }
        }
        PhoneResources(
            space: space, work: work, active: active && space.page == .health, covered: covered
        )
        .id(space.epoch)
        Section {
            WorkloadHistory(space: space, work: work, active: active && space.page == .health)
        }
        Section(work.kind.rawValue) {
            LabeledContent("Name", value: work.name).textSelection(.enabled)
            LabeledContent("Cluster / Namespace", value: context).textSelection(.enabled)
            LabeledContent("Strategy", value: work.strategy.or("—"))
            if work.kind == .statefulSet {
                LabeledContent("Governing Service", value: work.raw.spec.serviceName.text.or("—"))
                if !work.claimTemplates.isEmpty { LabeledContent("Claim templates", value: work.claimTemplates) }
            } else {
                LabeledContent("Revision", value: work.raw.revision.or("—"))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Images").font(.subheadline).foregroundStyle(.secondary)
                Text(work.images).font(.footnote.monospaced()).textSelection(.enabled)
            }
        }
    }
    private func stat(_ label: String, _ value: String, warning: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                Text(value).font(.headline).monospacedDigit()
                if warning {
                    Image(systemName: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                        .accessibilityHidden(true)
                }
            }
        }.accessibilityElement(children: .combine)
    }

    private func podRow(_ pod: Pod) -> some View {
        PhonePodRow(pod: pod, deployment: work.name) { name, previous in
            space.open(work, tab: .logs, pod: pod, container: name)
            space.logs.previous = previous
        }
    }

    @ViewBuilder private var pods: some View {
        let matches = work.matchingPods(revision: revision, search: podSearch)
        let affected = matches.filter(\.needsAttention)
        let items = attentionOnly ? affected : matches
        let terminating = items.filter(\.isTerminating).count
        Section {
            if let revision {
                let number = work.kind == .statefulSet ? revision : work.sets.first { $0.uid == revision }?.revision
                Button("Revision \(number ?? "removed") · Show All Pods", systemImage: "xmark.circle") {
                    podSearch = ""
                    attentionOnly = false
                    self.revision = nil
                }
            }
            if work.pods.count > 6 || !podSearch.isEmpty || !affected.isEmpty || attentionOnly {
                VStack(spacing: 8) {
                    if work.pods.count > 6 || !podSearch.isEmpty {
                        PhoneSearchField(prompt: "Pod or node", text: $podSearch)
                    }
                    PhoneScopePicker(
                        title: "Pod status", all: matches.count, subset: affected.count,
                        label: "Affected", filtered: $attentionOnly
                    )
                    .accessibilityHint("Affected includes unready or restarted Pods, excluding terminating Pods")
                    if terminating > 0 {
                        Text("\(terminating) terminating").font(.footnote).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            if items.isEmpty {
                Text(
                    !podSearch.isEmpty || attentionOnly
                        ? "No Pods match these filters."
                        : covered ? "No retained Pods in this selection." : "Waiting for Pod data."
                )
                .foregroundStyle(.secondary)
            }
            ForEach(items) { pod in podRow(pod) }
        } header: {
            header("Pods · \(items.count)", kind: "pods")
        }
    }

    @ViewBuilder private var revisions: some View {
        let counts = work.podCountsByRevision
        Section {
            rolloutSummary
        } header: {
            header("Rollouts", kind: "replicasets")
        }
        Section("Retained revisions · \(work.sets.count)") {
            if work.sets.isEmpty { Text("No ReplicaSets available.") }
            ForEach(work.sets, id: \.uid) { item in
                PhoneRevisionRow(
                    item: item, currentRevision: work.raw.revision,
                    images: work.images, counts: counts[item.uid, default: RevisionPodCounts()], covered: covered
                ) {
                    podSearch = ""
                    attentionOnly = false
                    revision = item.uid
                    space.switchPage(.pods)
                }
            }
        }
    }
}

private struct PhoneScopePicker: View {
    let title: String
    let all: Int
    let subset: Int
    let label: String
    @Binding var filtered: Bool
    @Environment(\.dynamicTypeSize) private var type

    private var picker: some View {
        Picker(title, selection: $filtered) {
            Text("All (\(all))").tag(false)
            Text("\(label) (\(subset))").tag(true)
        }
    }

    var body: some View {
        if type >= .xxLarge {
            picker.pickerStyle(.menu).frame(minHeight: 44)
        } else {
            picker.pickerStyle(.segmented).frame(minHeight: 44)
        }
    }
}

private struct PhoneDisclosureRow<Summary: View, Action: View, Details: View>: View {
    let name: String
    @ViewBuilder let summary: () -> Summary
    @ViewBuilder let action: () -> Action
    @ViewBuilder let details: () -> Details
    @State private var expanded = false
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func toggle() {
        withAnimation(reduceMotion ? nil : .snappy) { expanded.toggle() }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 0) {
                Button(action: toggle) {
                    summary().lineLimit(nil).fixedSize(horizontal: false, vertical: true).frame(
                        maxWidth: .infinity, minHeight: 44, alignment: .leading
                    ).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                .accessibilityHint("Toggle details for " + name)
                if type < .xxLarge {
                    action().buttonStyle(.borderless).fixedSize(horizontal: true, vertical: false).padding(.leading, 8)
                }
                Button(action: toggle) {
                    Image(systemName: "chevron.forward").font(.subheadline.bold()).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .frame(width: 44, height: 44, alignment: .trailing).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityHidden(true)
            }
            if type >= .xxLarge { action().buttonStyle(.borderless) }
            if expanded {
                Divider()
                details()
            }
        }
    }
}

private struct PhoneRevisionRow: View {
    let item: JSON
    let currentRevision: String
    let images: String
    let counts: RevisionPodCounts
    var covered = true
    let showPods: () -> Void
    var body: some View {
        let current = !item.revision.isEmpty && item.revision == currentRevision
        PhoneDisclosureRow(name: item.title) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Revision " + item.revision.or("—") + (current ? " · Current" : "")).font(.headline)
                Text("\(item.status.readyReplicas.int) ready · \(item.spec.replicas.int) desired")
                    .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                if !covered {
                    Text("Partial Pod data").font(.footnote).foregroundStyle(.secondary)
                } else if counts.terminating > 0 || counts.finished > 0 || counts.total != item.spec.replicas.int {
                    let parts = [
                        "\(counts.active) active",
                        counts.terminating > 0 ? "\(counts.terminating) terminating" : nil,
                        counts.finished > 0 ? "\(counts.finished) finished" : nil,
                    ]
                    Text(parts.compactMap { $0 }.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary)
                }
                if !item.imageNames.isEmpty && item.imageNames != images {
                    Text(item.imageNames).font(.caption.monospaced()).lineLimit(1).truncationMode(.middle)
                }
            }
        } action: {
            if counts.total > 0 {
                Button(action: showPods) {
                    Text(counts.total == 1 ? "1 Pod" : "\(counts.total) Pods").font(.subheadline.weight(.medium))
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }.accessibilityLabel("Show \(counts.total) Pods for revision \(item.revision)")
            }
        } details: {
            Text(item.title).font(.subheadline).textSelection(.enabled)
            Text(item.imageNames).font(.footnote.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
        }
    }
}

struct PhonePodState: View {
    let pod: Pod
    private var state: (String, String, Color) {
        if pod.isTerminating { return ("Terminating", "minus.circle", .secondary) }
        if pod.ready { return ("Ready", "checkmark.circle.fill", .green) }
        switch pod.reason {
        case "ContainerCreating", "PodInitializing": return ("Starting", "clock", .blue)
        case "Pending": return ("Pending", "clock", .blue)
        case "Succeeded", "Completed": return ("Completed", "checkmark.circle", .secondary)
        default: return ("Not ready · " + pod.reason, "exclamationmark.triangle.fill", .orange)
        }
    }
    var body: some View {
        let (text, symbol, tint) = state
        HStack(spacing: 4) {
            Image(systemName: symbol).foregroundStyle(tint).accessibilityHidden(true)
            Text(text)
        }
    }
}

private struct PhonePodSummary: View {
    let pod: Pod
    let deployment: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Workload.podLabel(pod.name, deployment: deployment))
                .font(.subheadline.weight(.semibold)).accessibilityLabel(pod.name)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { state }
                VStack(alignment: .leading, spacing: 4) { state }
            }.font(.footnote)
            ForEach(pod.containers.filter { $0.restarts > 0 && $0.exit != "—" }) { c in
                Text("Last exit · " + (pod.containers.count > 1 ? c.name + " · " : "") + c.exit)
                    .font(.footnote).foregroundStyle(.primary)
            }
        }.accessibilityElement(children: .combine)
    }
    @ViewBuilder private var state: some View {
        PhonePodState(pod: pod)
        if pod.restarts > 0 { PhoneRestarts(count: pod.restarts) }
    }
}

private struct PhonePodRow: View {
    let pod: Pod
    let deployment: String
    let open: (String, Bool) -> Void
    var body: some View {
        PhoneDisclosureRow(name: pod.name) {
            PhonePodSummary(pod: pod, deployment: deployment)
        } action: {
            Button {
                open("", false)
            } label: {
                Text("Logs").font(.subheadline.weight(.medium))
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }.accessibilityLabel("Show logs for \(pod.name)")
        } details: {
            LabeledContent("Pod status", value: pod.isTerminating ? "Terminating" : pod.reason)
            Text(pod.name).textSelection(.enabled)
            LabeledContent("Node", value: pod.node.or("Unassigned")).textSelection(.enabled)
            if !pod.revision.isEmpty { LabeledContent("Revision", value: pod.revision).textSelection(.enabled) }
            if !pod.claims.isEmpty { LabeledContent("Claims", value: pod.claims.joined(separator: ", ")).textSelection(.enabled) }
            ForEach(pod.containers) { c in
                Divider()
                Text(c.name + (c.isInit ? " · Init" : "") + " · " + c.state).fontWeight(.medium)
                Text(c.image).font(.footnote.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                if !c.exit.isEmpty { LabeledContent("Last exit", value: c.exit) }
                if c.restarts > 0 {
                    PhoneRestarts(count: c.restarts)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 20) { links(c) }
                    VStack(alignment: .leading) { links(c) }
                }.buttonStyle(.borderless)
            }
        }.font(.subheadline)
    }

    @ViewBuilder private func links(_ c: KdeckKit.Container) -> some View {
        Button {
            open(c.name, false)
        } label: {
            Text("Show Logs").frame(minHeight: 44).contentShape(Rectangle())
        }.accessibilityLabel("Show logs for \(c.name) in \(pod.name)")
        if c.restarts > 0 {
            Button {
                open(c.name, true)
            } label: {
                Text("Previous Logs").frame(minHeight: 44).contentShape(Rectangle())
            }.accessibilityLabel("Show previous logs for \(c.name) in \(pod.name)")
        }
    }
}

private struct PhoneResources: View {
    let space: Workspace
    let work: Workload
    let active: Bool
    let covered: Bool
    @Environment(\.dynamicTypeSize) private var type
    private struct Poll: Equatable {
        let enabled: Bool
        let replicas: [String]
    }
    private struct Sample: Identifiable {
        let id = UUID()
        let usage: Usage
        let podCount: Int
    }
    @State private var displayed: Sample?
    @State private var sample: Sample?
    @State private var problem = ""

    var body: some View {
        let canPoll = active && covered && !work.pods.isEmpty && !space.demo
        Section("Resource use") {
            if space.demo {
                if work.pods.isEmpty { Text("No Pods to measure.") }
                else { charts(Sample(usage: Demo.usage(work.pods), podCount: work.pods.count)) }
            } else if !active || !covered {
                Text("Waiting for fresh Pod data.")
            } else if work.pods.isEmpty {
                Text("No Pods to measure.")
            } else {
                if !problem.isEmpty {
                    DisclosureGroup(sample == nil ? "Metrics unavailable" : "Metrics may be out of date") {
                        Text(problem).textSelection(.enabled)
                    }
                }
                if let sample {
                    if sample.usage.count > 0 {
                        charts(sample)
                    } else {
                        Text("No measurements for these Pods.")
                    }
                } else if problem.isEmpty {
                    ProgressView("Checking metrics…")
                }
            }
        }
        .sheet(item: $displayed) { captured in
            PhoneUsageList(usage: captured.usage, podCount: captured.podCount)
        }
        .task(id: Poll(enabled: canPoll, replicas: work.kind == .statefulSet ? work.pods.map(\.id) : [])) {
            if work.kind == .statefulSet { sample = nil }
            guard canPoll, let api = space.api else {
                sample = nil
                problem = ""
                return
            }
            // Churn during a rollout must not restart polling on each watch event.
            // Match membership at response time and retain that denominator with the sample.
            while !Task.isCancelled {
                do {
                    let rows = try await api.list(API.path("metrics", work.namespace)).0
                    try Task.checkCancellation()
                    guard let current = space.selectedWorkload, current.id == work.id else { return }
                    let usage = await Self.measure(rows, pods: current.pods)
                    try Task.checkCancellation()
                    sample = Sample(usage: usage, podCount: current.pods.count)
                    problem = ""
                } catch {
                    guard !Task.isCancelled else { return }
                    problem = error.localizedDescription
                }
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    @concurrent nonisolated static func measure(_ rows: [JSON], pods: [Pod]) async -> Usage {
        Usage(rows, pods: pods)
    }

    @ViewBuilder private func charts(_ sample: Sample) -> some View {
        let usage = sample.usage
        let layout =
            type >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            : AnyLayout(HStackLayout(spacing: 16))
        VStack(alignment: .leading, spacing: 8) {
            if usage.count < sample.podCount {
                Label("Partial totals", systemImage: "chart.bar")
                    .font(.subheadline.weight(.medium))
            }
            layout {
                metric("CPU", Usage.cpuLabel(usage.cores), .blue, usage.samples) { $0.cores * 1000 }
                metric("Memory", Usage.memoryLabel(usage.bytes), .teal, usage.samples) { $0.bytes / 1_048_576 }
            }
            let metadata =
                type >= .xxLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: 8))
            metadata {
                Text("\(usage.count) of \(sample.podCount) Pods measured")
                if type < .xxLarge { Spacer(minLength: 0) }
                if let date = WorkloadEvent.timestamp(usage.time) {
                    Text(date, style: .relative)
                        .accessibilityLabel("Latest sample " + date.formatted())
                }
            }.font(.caption).foregroundStyle(.secondary)
            if sample.podCount == 1, let pod = usage.samples.first {
                Text(Workload.podLabel(pod.id, deployment: work.name))
                    .font(.caption).foregroundStyle(.secondary).accessibilityLabel("Pod " + pod.id)
            }
        }.padding(.vertical, 4)
        Button {
            displayed = sample
        } label: {
            Label("Usage by Pod", systemImage: "chart.bar")
        }
    }
    private func metric(
        _ name: String, _ amount: String, _ tint: Color, _ samples: [Usage.Sample],
        value: @escaping (Usage.Sample) -> Double
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Text(amount).font(.headline).monospacedDigit()
            if !samples.isEmpty {
                Chart(samples) { pod in
                    BarMark(
                        x: .value("Pod", pod.id), y: .value(name, value(pod)),
                        width: samples.count == 1 ? .fixed(24) : .ratio(0.7)
                    )
                    .cornerRadius(4).foregroundStyle(tint.gradient)
                }.chartXAxis(.hidden).chartYAxis(.hidden).frame(height: 52).accessibilityHidden(true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
}

private struct PhoneUsageList: View {
    let usage: Usage
    let podCount: Int
    @State private var order = "CPU"
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            let samples = self.samples
            List {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(usage.count) of \(podCount) Pods measured")
                    if let date = WorkloadEvent.timestamp(usage.time) {
                        Text("Snapshot · " + date.formatted(date: .abbreviated, time: .standard))
                    }
                }.font(.subheadline).foregroundStyle(.secondary)
                Picker("Sort by", selection: $order) {
                    ForEach(["CPU", "Memory", "Name"], id: \.self) { Text($0) }
                }.pickerStyle(.segmented)
                if samples.isEmpty { ContentUnavailableView.search(text: search) }
                ForEach(samples) { sample in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(sample.id).font(.subheadline.weight(.medium)).textSelection(.enabled)
                        Text(Usage.cpuLabel(sample.cores) + " · " + Usage.memoryLabel(sample.bytes))
                            .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }.navigationTitle("Usage by Pod").navigationBarTitleDisplayMode(.inline)
                .searchable(text: $search, prompt: "Pod name")
                .toolbar { Button("Done") { dismiss() } }
        }
    }
    private var samples: [Usage.Sample] {
        let rows = usage.samples.filter { search.isEmpty || $0.id.localizedCaseInsensitiveContains(search) }
        switch order {
        case "CPU": return rows.sorted { $0.cores > $1.cores }
        case "Memory": return rows.sorted { $0.bytes > $1.bytes }
        default: return rows
        }
    }
}

private struct PhoneEvents: View {
    let space: Workspace
    let work: Workload
    let active: Bool
    @State private var items: [WorkloadEvent]?
    @State private var updated: Date?
    @State private var problem = ""
    @State private var warningsOnly = false

    @concurrent nonisolated static func events(_ rows: [JSON], for work: Workload) async -> [WorkloadEvent] {
        WorkloadEvent.recent(rows, for: work)
    }

    var body: some View {
        Section {
            if space.demo {
                Text("Sample data · " + work.reason)
            } else if !active {
                Text("Waiting for a connection.")
            } else {
                if !problem.isEmpty {
                    DisclosureGroup(items == nil ? "Events unavailable" : "Events may be out of date") {
                        Text(problem).textSelection(.enabled)
                    }
                }
                if let items {
                    let warnings = items.filter(\.warning)
                    let visible = warningsOnly ? warnings : items
                    PhoneScopePicker(
                        title: "Event type", all: items.count, subset: warnings.count,
                        label: "Warnings", filtered: $warningsOnly)
                    if visible.isEmpty {
                        Text(warningsOnly ? "No recent warnings." : "No recent events.").foregroundStyle(.secondary)
                    }
                    ForEach(visible) { event in PhoneEventRow(event: event, deployment: work.name) }
                } else if problem.isEmpty {
                    ProgressView("Loading events…")
                }
            }
        } header: {
            PhoneSectionHeader(title: "Events") {
                if space.demo {
                    PhoneStatus(space: space)
                } else if let updated {
                    HStack(spacing: 4) {
                        Image(systemName: "clock").accessibilityHidden(true)
                        Text("Checked " + updated.formatted(date: .omitted, time: .shortened)).monospacedDigit()
                    }
                }
            }
        }.task(id: active) {
            guard active, let api = space.api else { return }
            while !Task.isCancelled {
                do {
                    let data = try await api.list(API.path("events", work.namespace)).0
                    try Task.checkCancellation()
                    // Use the latest ownership tree, even when Pods changed during the request.
                    guard let current = space.selectedWorkload, current.id == work.id else { return }
                    let events = await Self.events(data, for: current)
                    try Task.checkCancellation()
                    items = events
                    updated = Date()
                    problem = ""
                } catch {
                    guard !Task.isCancelled else { return }
                    problem = error.localizedDescription
                }
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }
}

private struct PhoneEventRow: View {
    let event: WorkloadEvent
    let deployment: String
    @State private var expanded = false
    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 8) {
                Text(event.target).font(.subheadline.weight(.medium))
                if !event.message.isEmpty { Text(event.message).font(.subheadline) }
                if let date = event.date { Text(date.formatted(date: .abbreviated, time: .standard)).font(.caption) }
            }.textSelection(.enabled)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if event.warning {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            .accessibilityLabel("Warning")
                    }
                    Text(event.reason).font(.headline)
                    if event.count > 1 {
                        Text("×\(event.count)").font(.caption.bold()).accessibilityLabel("\(event.count) occurrences")
                    }
                    Spacer(minLength: 0)
                    if let date = event.date { Text(date, style: .relative).font(.caption).foregroundStyle(.secondary) }
                }
                if !expanded {
                    Text(event.message).font(.subheadline).lineLimit(2)
                    Text(Workload.podLabel(event.target, deployment: deployment))
                        .font(.caption).foregroundStyle(.secondary).accessibilityLabel(event.target)
                }
            }.padding(.vertical, 4)
        }
    }
}

extension Page {
    fileprivate var phoneSymbol: String {
        switch self {
        case .health: "waveform.path.ecg"
        case .pods: "shippingbox"
        case .logs: "text.alignleft"
        case .rollouts: "arrow.triangle.2.circlepath"
        case .events: "clock"
        }
    }
}
