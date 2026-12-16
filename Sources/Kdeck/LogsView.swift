import KdeckKit
import SwiftUI

struct LogsView: View {
    let space: Workspace
    let work: Workload
    @Bindable var logs: LogModel
    @FocusState private var focus: Field?
    @State private var showingSources = false
    enum Field { case filter, find }
    var containers: [String] {
        let pods = work.pods.filter { logs.podID.isEmpty || logs.podID == $0.id }
        return Set(
            pods.flatMap { $0.containers.map(\.name) }
                + work.raw.spec.template.spec.containers.list.map { $0.name.text }
        ).sorted()
    }
    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Picker("Source", selection: $logs.history) {
                        Text("Live").tag(false)
                        Text("History").tag(true)
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 160)
                    if logs.history { historyControls } else { liveControls }
                }
                if logs.history, logs.config != nil { historyScope }
                if !logs.history || logs.config != nil {
                    HStack(spacing: 12) {
                        TextField(logs.history ? "Filter loaded messages" : "Filter live messages", text: $logs.filter)
                            .focused($focus, equals: .filter)
                            .onExitCommand { logs.filter = "" }
                        TextField("Find in results", text: $logs.find).focused($focus, equals: .find).onSubmit {
                            logs.step(1)
                        }.onExitCommand { logs.find = "" }
                        if !logs.find.isEmpty {
                            Text(logs.matchPosition).foregroundStyle(.secondary).monospacedDigit().accessibilityLabel(
                                "Find results · " + logs.matchPosition)
                            Button("Previous Match", systemImage: "chevron.up") { logs.step(-1) }.labelStyle(.iconOnly)
                                .disabled(!logs.hasMatches)
                            Button("Next Match", systemImage: "chevron.down") { logs.step(1) }.labelStyle(.iconOnly)
                                .disabled(!logs.hasMatches)
                        }
                        Toggle("Wrap", isOn: $logs.wrap).toggleStyle(.button)
                    }.textFieldStyle(.roundedBorder)
                }
            }.padding(.horizontal, 16).padding(.vertical, 12)
            if logs.history && logs.config == nil {
                ContentUnavailableView {
                    Label("Search retained GKE logs", systemImage: "clock.arrow.circlepath")
                } description: {
                    Text(
                        "Connect Cloud Logging using your Google Cloud CLI account. Kubernetes alone only exposes retained container output."
                    )
                } actions: {
                    Button("Connect Cloud Logging…") { logs.showingConfig = true }.disabled(space.demo)
                }
            } else {
                if logs.history && !logs.notice.isEmpty { Notice(text: logs.notice) { logs.notice = "" } }
                if !logs.history && logs.limited { coverage }
                if !logs.history && !logs.replacementNotice.isEmpty {
                    Text(logs.replacementNotice).font(.callout).foregroundStyle(.secondary)
                }
                if !logs.history && !logs.errors.isEmpty {
                    Notice(text: logs.errorSummary, retry: true) {
                        logs.clearSource()
                        logs.sync(work, space: space)
                    }
                }
                Divider()
                LogRows(logs: logs)
                    .overlay { if logs.visible.isEmpty { empty } }
                Divider()
                footer
            }
        }
        .task(id: logs.request(work)) {
            await Task.yield()
            guard !Task.isCancelled, space.page == .logs else { return }
            logs.sync(work, space: space)
        }
        .onDisappear {
            logs.stop()
            // Live reopens with a fresh snapshot. Avoid laying out stale rows while it connects.
            if !logs.history { logs.clearSource() }
        }
        .onChange(of: logs.phrase) { logs.resetHistory() }
        .onChange(of: logs.range) { logs.resetHistory() }
        .onChange(of: logs.from) { logs.resetHistory() }
        .onChange(of: logs.to) { logs.resetHistory() }
        .onChange(of: logs.filter) { logs.filterChanged() }
        .onChange(of: logs.find) { logs.refilter() }
        .onChange(of: space.focusFind) { focus = .find }
        .onChange(of: space.focusFilter) { focus = .filter }
        .sheet(isPresented: $logs.showingConfig) { LoggingSetup(space: space, logs: logs) }
        .sheet(item: $logs.inspected) { row in Payload(row: row, work: work) }
    }
    var podPicker: some View {
        Picker(
            "Pod",
            selection: Binding(
                get: { logs.podID },
                set: { id in
                    logs.choosePod(work.pods.first { $0.id == id })
                })
        ) {
            Text(logs.history ? "Select a Pod" : "All Pods").tag("")
            ForEach(work.pods) { p in Text(p.name).tag(p.id) }
            if !logs.podID.isEmpty && !work.pods.contains(where: { $0.id == logs.podID }) {
                Text(logs.pod + " (removed)").tag(logs.podID)
            }
        }.labelsHidden().frame(maxWidth: 260).help(logs.pod.or(logs.history ? "Select a Pod" : "All Pods"))
    }
    var containerPicker: some View {
        Picker("Container", selection: $logs.container) {
            Text("All containers").tag("")
            ForEach(containers, id: \.self) { Text($0).tag($0) }
            if !logs.container.isEmpty && !containers.contains(logs.container) {
                Text(logs.container + " (removed)").tag(logs.container)
            }
        }.labelsHidden().frame(minWidth: 136, maxWidth: 172).help(logs.container.or("All containers"))
    }
    @ViewBuilder var liveControls: some View {
        podPicker
        containerPicker
        Toggle("Previous", isOn: $logs.previous).toggleStyle(.button).disabled(
            logs.pod.isEmpty || logs.container.isEmpty
        )
        .help("Select a Pod and container to inspect its previous instance")
        Spacer()
        Button(
            logs.tail == .following ? "Pause" : "Resume",
            systemImage: logs.tail == .following ? "pause.fill" : "play.fill"
        ) {
            if logs.tail == .following { logs.pause() } else { logs.resume() }
        }.help(
            logs.tail == .following ? "Pause the display while logs keep arriving" : "Follow the latest matching line")
    }
    @ViewBuilder var historyControls: some View {
        if logs.config != nil {
            TextField("Search log messages", text: $logs.phrase).textFieldStyle(.roundedBorder).onSubmit {
                if !logs.needsHistoryPod && !logs.searching { logs.search(work, space: space) }
            }
            containerPicker
            Picker("Range", selection: $logs.range) {
                Text("15 Minutes").tag(15)
                Text("Last Hour").tag(60)
                Text("6 Hours").tag(360)
                Text("24 Hours").tag(1440)
                Text("Custom").tag(0)
            }.labelsHidden().frame(width: 124)
            if logs.searching {
                Button("Cancel") { logs.cancelSearch() }
            } else {
                Button {
                    logs.search(work, space: space)
                } label: {
                    ViewThatFits(in: .horizontal) {
                        Text("Search History").fixedSize()
                        Text("Search").fixedSize()
                    }
                }
                .buttonStyle(.borderedProminent).disabled(logs.needsHistoryPod)
                .accessibilityLabel("Search History").help("Search History")
            }
        }
    }
    @ViewBuilder var historyScope: some View {
        if let binding = logs.config {
            HStack {
                Button(binding.project + " / " + binding.location + " / " + binding.cluster) {
                    logs.showingConfig = true
                }
                .buttonStyle(.link).disabled(space.demo || space.active?.native != nil).help(binding.account)
                Text("·  " + work.namespace).lineLimit(1)
                Spacer()
                Picker("Scope", selection: $logs.scope) {
                    Text(work.kind == .statefulSet ? "StatefulSet" : "Workload labels").tag("Labels")
                    Text("One Pod").tag("Pod")
                    Text("Entire namespace").tag("Namespace")
                }.labelsHidden().frame(width: 172)
                if logs.scope == "Pod" { podPicker }
            }
            Text(binding.account).font(.caption).foregroundStyle(.secondary)
            if work.kind == .statefulSet && logs.scope != "Namespace" {
                Text(work.historyHint).foregroundStyle(.secondary).font(.callout)
            } else if logs.scope == "Labels" {
                let labels = logs.labels(work).map { $0.key + "=" + $0.value }.sorted().joined(separator: ", ")
                Text(
                    logs.unambiguous(work, space: space)
                        ? "Matching \(labels) · Shared or changed labels can affect history."
                        : "Labels are missing or ambiguous. Choose a Pod or explicitly select Entire namespace."
                )
                .foregroundStyle(.secondary).textSelection(.enabled).font(.callout)
            } else if logs.scope == "Namespace" {
                Text("Search includes every workload in \(work.namespace).").foregroundStyle(.orange)
            }
            if logs.range == 0 {
                HStack {
                    DatePicker("From", selection: $logs.from)
                    DatePicker("To", selection: $logs.to)
                }
            }
        }
    }
    private var coverage: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(
                "Live limit · \(logs.included.count) of \(logs.streamCount) sources selected. Choose a Pod or container to narrow the stream."
            )
            Spacer(minLength: Space.xs)
            Button("Included Sources") { showingSources = true }
                .popover(isPresented: $showingSources) {
                    VStack(alignment: .leading, spacing: Space.sm) {
                        Text("Selected live sources").font(.headline)
                        ForEach(logs.included, id: \.self) { source in
                            Text(source.label).lineLimit(1).truncationMode(.middle).help(source.label)
                        }
                    }.frame(maxWidth: 480, alignment: .leading).padding(Space.lg).textSelection(.enabled)
                }
        }.padding(.horizontal, Space.lg).padding(.vertical, Space.sm).background(.orange.opacity(0.09))
    }
    @ViewBuilder var empty: some View {
        if logs.searching {
            ProgressView("Searching Cloud Logging…")
        } else if !logs.history, let problem = logs.sourceProblem(work, covered: space.coverage(for: work)) {
            VStack(spacing: Space.md) {
                Text(problem).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if logs.followableReplacement(in: work) != nil {
                    Button("Follow Replacement") { logs.followReplacement(in: work) }
                }
                if !logs.podID.isEmpty || !logs.container.isEmpty {
                    Button("Show All Pods") { logs.choosePod(nil) }
                }
            }.padding(Space.lg)
        } else if logs.history && logs.needsHistoryPod {
            Text(
                work.pods.isEmpty
                    ? "No current Pods are available to select." : "Select a Pod above to search its history."
            )
            .foregroundStyle(.secondary)
        } else if !logs.filter.isEmpty {
            Text("No matching lines").foregroundStyle(.secondary)
        } else if logs.history {
            Text(
                logs.submitted == nil
                    ? "Enter a phrase or search the selected time range."
                    : !logs.next.isEmpty
                        ? "Search incomplete. Load older results."
                        : logs.notice.isEmpty
                            ? "No matches. Check the time range, labels and workload log collection."
                            : "History unavailable."
            ).foregroundStyle(.secondary)
        } else {
            Text(logs.previous ? "Waiting for previous logs…" : "Waiting for output…").foregroundStyle(.secondary)
        }
    }
    var footer: some View {
        HStack(spacing: 12) {
            Text("\(logs.visible.count) of \(logs.total) entries").monospacedDigit()
            if logs.history {
                if let q = logs.submitted {
                    Text(q.start.formatted() + " – " + q.end.formatted()).lineLimit(1).help(q.filter)
                }
                if !logs.next.isEmpty {
                    Button("Load Older") { logs.search(work, space: space, older: true) }.disabled(logs.searching)
                }
            } else {
                Text(
                    "\(max(0,logs.included.count-logs.errors.count)) of \(logs.streamCount) sources · "
                        + (logs.previous ? "Previous instance" : "Last 1,000 lines each + live"))
                if logs.tail != .following { Text("\(logs.unseen) new") }
                if logs.live.dropped + logs.dropped > 0 {
                    Text("\(logs.live.dropped+logs.dropped) evicted").foregroundStyle(.orange)
                }
            }
            Spacer()
            Button("Show Payload") { logs.inspected = logs.selected }.disabled(logs.selected == nil)
            Button("Copy") { if let selected = logs.selected { copyText(selected.original) } }.disabled(
                logs.selected == nil)
        }.font(.callout).padding(.horizontal, 16).frame(height: 40)
    }
}

func copyText(_ value: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(value, forType: .string)
}

struct Payload: View {
    let row: LogEntry, work: Workload
    @Environment(\.dismiss) var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(row.pod + " / " + row.container).font(.headline).textSelection(.enabled)
            Text(row.timestamp + "  " + row.severity).foregroundStyle(.secondary)
            if !work.pods.contains(where: { $0.name == row.pod }) {
                Text("This Pod is no longer listed.").foregroundStyle(.orange)
            }
            ScrollView {
                Text((try? JSON.parse(Data(row.original.utf8)).pretty) ?? row.original)
                    .font(.system(.body, design: .monospaced)).textSelection(.enabled).frame(
                        maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button("Copy Entry") { copyText(row.original) }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 640, height: 440)
    }
}
