import KdeckKit
import SwiftUI

struct Pods: View {
    @Bindable var space: Workspace
    let work: Workload
    private func age(_ timestamp: String, at now: Date) -> String {
        guard let created = try? Date(timestamp, strategy: .iso8601) else { return "—" }
        let minutes = max(0, Int(now.timeIntervalSince(created) / 60))
        if minutes < 1 { return "<1 min" }
        if minutes < 60 { return "\(minutes) min" }
        if minutes < 1440 { return "\(minutes / 60) hr" }
        return "\(minutes / 1440) d"
    }
    var body: some View {
        let pods = work.matchingPods(revision: space.revisionID)
        VStack(spacing: 0) {
            if let revision = space.revisionID {
                HStack {
                    Text("Revision " + (work.sets.first { $0.uid == revision }?.revision ?? revision)).textSelection(
                        .enabled)
                    Button("Show All Pods") { space.revisionID = nil }
                }.padding(8)
            } else if space.coverage(for: work), let missing = work.missingReplicas {
                Label(missing, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).padding(8)
            }
            List(pods, selection: $space.podID) { p in
                HStack(spacing: Space.lg) {
                    if p.isTerminating {
                        Image(systemName: "minus.circle").foregroundStyle(.secondary).accessibilityLabel("Terminating")
                    } else {
                        Image(systemName: p.ready ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(p.ready ? Color.green : .orange)
                            .accessibilityLabel(p.ready ? "Ready" : "Unready")
                    }
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text(p.name).fontWeight(.medium).truncationMode(.middle).help(p.name)
                        Text(p.node.or("No node assigned")).font(.callout).foregroundStyle(.secondary).help(p.node)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Text(p.isTerminating ? "Terminating" : p.reason).foregroundStyle(
                        p.isTerminating ? Color.secondary : p.ready ? .primary : .orange
                    )
                    .frame(width: 144, alignment: .leading).help(p.isTerminating ? "Terminating" : p.reason)
                    Text(p.restarts == 1 ? "1 restart" : "\(p.restarts) restarts")
                        .monospacedDigit().frame(width: 84, alignment: .leading)
                    TimelineView(.everyMinute) { context in
                        let value = age(p.created, at: context.date)
                        Text(value).accessibilityLabel("Age " + value)
                    }.frame(width: 64, alignment: .trailing).foregroundStyle(.secondary).help(p.created)
                    Button("Show Logs", systemImage: "text.alignleft") { space.open(work, tab: .logs, pod: p) }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).pointerStyle(.link)
                        .accessibilityLabel("Show logs for " + p.name).help("Show logs for " + p.name)
                }.lineLimit(1).padding(.vertical, Space.xs)
            }.overlay {
                if pods.isEmpty {
                    ContentUnavailableView(
                        !space.coverage(for: work)
                            ? "Pod ownership unavailable"
                            : work.desired == 0 ? "No Pods at zero replicas" : "No matching Pods", systemImage: "cube")
                }
            }
            if let id = space.podID {
                Divider()
                if let p = pods.first(where: { $0.id == id }) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text(p.name).font(.headline).textSelection(.enabled)
                                Spacer()
                                Button("Close", systemImage: "xmark.circle") { space.podID = nil }.labelStyle(.iconOnly)
                                    .buttonStyle(.plain)
                            }
                            if !p.revision.isEmpty { Text("Revision · " + p.revision).textSelection(.enabled) }
                            if !p.claims.isEmpty {
                                Label(p.claims.joined(separator: ", "), systemImage: "externaldrive").textSelection(
                                    .enabled)
                            }
                            ForEach(p.containers) { c in
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text((c.isInit ? "Init · " : "") + c.name + " · " + c.state).bold()
                                        if !c.isInit || c.state != "Completed" {
                                            Label(
                                                c.ready ? "Ready" : "Unready",
                                                systemImage: c.ready
                                                    ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                                            )
                                            .foregroundStyle(c.ready ? Color.green : .orange)
                                        }
                                        Text(
                                            c.image + "    ·    Last exit " + c.exit + "    ·    \(c.restarts) restarts"
                                        ).foregroundStyle(.secondary).textSelection(.enabled)
                                    }
                                    Spacer()
                                    Button("Show Logs") { space.open(work, tab: .logs, pod: p, container: c.name) }
                                        .accessibilityLabel("Show logs for " + c.name + " in " + p.name)
                                }
                            }
                        }.padding(16)
                    }.frame(maxHeight: 168)
                } else {
                    Text("This Pod is no longer available.").padding()
                }
            }
        }.onExitCommand { space.podID = nil }
    }
}

struct Revisions: View {
    let space: Workspace
    let work: Workload
    var body: some View {
        ScrollView {
            if work.kind == .statefulSet {
                StatefulRollouts(space: space, work: work) { revision in
                    space.revisionID = revision
                    space.podID = nil
                    space.page = .pods
                }.padding(Space.margin)
            } else {
                LazyVStack(alignment: .leading, spacing: Space.lg) {
                    Label("Current rollout", systemImage: "arrow.triangle.2.circlepath").font(.title3.weight(.semibold))
                    Text(work.reason).textSelection(.enabled)
                    Text(
                        "\(work.raw.spec.strategy.type.text)  ·  \(work.raw.status.updatedReplicas.int) updated  ·  \(work.raw.status.availableReplicas.int) available"
                    )
                    .foregroundStyle(.secondary)
                    Divider()
                    Label("Retained revisions", systemImage: "clock.arrow.circlepath").font(.title3.weight(.semibold))
                    if work.sets.isEmpty { Text("No retained ReplicaSets available.").foregroundStyle(.secondary) }
                    ForEach(work.sets, id: \.uid) { set in
                        HStack(spacing: 20) {
                            Text(set.revision.isEmpty ? "—" : "#" + set.revision).font(.title3.bold()).monospacedDigit()
                                .frame(minWidth: 48)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(set.imageNames).font(.system(.body, design: .monospaced))
                                        .lineLimit(1).truncationMode(.middle).help(set.imageNames).textSelection(
                                            .enabled)
                                    if !set.revision.isEmpty && set.revision == work.raw.revision {
                                        Text("Current").font(.callout.weight(.medium)).foregroundStyle(.tint)
                                            .fixedSize()
                                            .padding(.horizontal, Space.sm).padding(.vertical, Space.xs)
                                            .background(.tint.opacity(0.10), in: Capsule())
                                    }
                                }
                                Text(set.title + " · " + readableTime(set.metadata.creationTimestamp.text)).font(
                                    .callout
                                )
                                .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(set.status.readyReplicas.int) ready").fixedSize()
                            Button("Show Pods") {
                                space.revisionID = set.uid
                                space.podID = nil
                                space.page = .pods
                            }
                        }
                        Divider()
                    }
                    Text("Older revisions may have been removed by Kubernetes.").foregroundStyle(.secondary)
                }.padding(Space.margin).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

struct Events: View {
    let space: Workspace
    let work: Workload
    @State private var events = [JSON]()
    @State private var problem: String?
    @State private var loaded = false

    var body: some View {
        let uids = work.eventUIDs
        VStack(alignment: .leading, spacing: Space.md) {
            HStack {
                Label("Recent events", systemImage: "clock").font(.title3.weight(.semibold))
                Spacer()
                Text("Kubernetes keeps events for a limited time.").foregroundStyle(.secondary)
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).textSelection(.enabled)
            }
            if space.demo {
                eventRow(
                    work.state.rawValue, resource: work.name, warning: work.state == .stalled,
                    message: work.reason, time: "Sample event")
                Spacer()
            } else if events.isEmpty {
                if !loaded && problem == nil {
                    ProgressView("Loading events…").frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView(
                        problem == nil ? "No recent events" : "Events unavailable",
                        systemImage: "calendar.badge.clock")
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(events, id: \.uid) { event in
                            let repeats = max(event.series.count.int, event.count.int)
                            eventRow(
                                event.reason.text, resource: event.involvedObject.name.text,
                                warning: event.type.text == "Warning", message: event.message.text,
                                time: readableTime(Self.time(event)) + (repeats > 1 ? " · ×\(repeats)" : ""))
                            Divider()
                        }
                    }
                }
            }
        }.padding(Space.margin)
            .task(id: uids) {
                guard !space.demo, let api = space.api else { return }
                while !Task.isCancelled {
                    do {
                        let result = try await Self.fetch(api, namespace: work.namespace, uids: uids)
                        try Task.checkCancellation()
                        events = result
                        problem = nil
                        loaded = true
                    } catch {
                        guard !Task.isCancelled else { return }
                        problem = error.localizedDescription
                    }
                    try? await Task.sleep(for: .seconds(30))
                }
            }
    }

    private func eventRow(_ reason: String, resource: String, warning: Bool, message: String, time: String) -> some View
    {
        HStack(alignment: .top, spacing: Space.md) {
            Image(systemName: warning ? "exclamationmark.triangle.fill" : "info.circle")
                .foregroundStyle(warning ? Color.orange : .accentColor)
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack {
                    Text(reason).fontWeight(.semibold)
                    Text(resource).lineLimit(1).truncationMode(.middle).help(resource)
                    Spacer()
                    Text(time).foregroundStyle(.secondary).monospacedDigit()
                }
                Text(message).textSelection(.enabled)
            }
        }.padding(.vertical, Space.md)
    }

    @concurrent nonisolated static func fetch(_ api: API, namespace: String, uids: Set<String>) async throws -> [JSON] {
        let all = try await api.list(API.path("events", namespace)).0
        try Task.checkCancellation()
        return all.filter { uids.contains($0.involvedObject["uid"].text) }.sorted { time($0) > time($1) }
    }
    nonisolated static func time(_ event: JSON) -> String {
        event.series.lastObservedTime.text.or(event.lastTimestamp.text).or(event.eventTime.text).or(
            event.metadata.creationTimestamp.text)
    }
}
