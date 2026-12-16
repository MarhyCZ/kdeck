import KdeckKit
import SwiftUI

struct StatefulRollouts: View {
    let space: Workspace
    let work: Workload
    var active = true
    let inspect: (String) -> Void
    @State private var records = [JSON]()
    @State private var notice = ""
    @State private var loading = false
    @State private var retry = 0

    private struct Request: Equatable {
        let epoch: UUID
        let workload: String
        let live: Bool
        let revision: String
        let attempt: Int
    }

    var body: some View {
        let request = Request(
            epoch: space.epoch, workload: work.id, live: active, revision: work.updateRevision, attempt: retry)
        let revisions = work.statefulRevisions(records)
        #if os(iOS)
            Section {
                summary.padding(.vertical, 4)
                ForEach(revisions) { revision in revisionRow(revision).padding(.vertical, 4) }
            } header: {
                Text("Rollouts")
            } footer: {
                historyHint(revisions)
            }
            .task(id: request) { await load() }
        #else
            LazyVStack(alignment: .leading, spacing: 16) {
                summary
                ForEach(revisions) { revision in
                    Divider()
                    revisionRow(revision)
                }
                historyHint(revisions)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .task(id: request) { await load() }
        #endif
    }

    private func load() async {
        loading = false
        guard active else { return }
        notice = ""
        records = []
        guard !space.demo, let api = space.api else { return }
        loading = true
        do {
            let (items, _) = try await api.list(API.path("controllerrevisions", work.namespace))
            try Task.checkCancellation()
            records = items.filter { $0.owner == work.raw.uid && $0.ns == work.namespace }
        } catch {
            guard !Task.isCancelled else { return }
            notice = "Retained history unavailable. " + error.localizedDescription
        }
        loading = false
    }

    private var strategy: some View {
        Group {
            Label(work.strategy, systemImage: "arrow.triangle.2.circlepath").font(.headline)
            if work.partition > 0 { Text("Partition \(work.partition)").foregroundStyle(.secondary) }
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                ViewThatFits(in: .horizontal) {
                    HStack { strategy }.fixedSize()
                    VStack(alignment: .leading, spacing: 4) { strategy }
                }
                Spacer(minLength: 0)
                if loading { ProgressView().controlSize(.small).accessibilityLabel("Loading revision history") }
            }
            Text(work.reason).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if !notice.isEmpty {
                Text(notice).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button {
                    retry += 1
                } label: {
                    Label("Retry History", systemImage: "arrow.clockwise")
                        #if os(iOS)
                            .frame(minHeight: 44).contentShape(Rectangle())
                        #endif
                }.buttonStyle(.borderless)
            }
            if !space.coverage(for: work) {
                Label("Pod inventory is incomplete.", systemImage: "exclamationmark.triangle")
            } else if work.pods.contains(where: { $0.revision.isEmpty }) {
                Text("Some Pods have no revision label. View all Pods to inspect them.").foregroundStyle(.secondary)
            }
        }
    }

    private func historyHint(_ revisions: [StatefulRevision]) -> some View {
        Text(
            revisions.isEmpty && !loading ? "No revision details available." : "Kubernetes may remove older revisions."
        )
        .font(.caption).foregroundStyle(.secondary)
    }

    private func revisionRow(_ revision: StatefulRevision) -> some View {
        let active = revision.pods.filter { !$0.isTerminating }
        let numbers = active.compactMap { work.ordinal(for: $0.name) }
        let label = revision.role + (revision.number.map { " · #\($0)" } ?? "")
        let heading = Text(label).font(.headline)
            .foregroundStyle(
                revision.role == "Update" ? Color.accentColor : revision.role == "Current" ? .primary : .secondary
            )
            .accessibilityAddTraits(.isHeader)
        return VStack(alignment: .leading, spacing: 8) {
            #if os(iOS)
                heading
            #else
                HStack {
                    heading
                    Spacer()
                    showPods(revision)
                }
            #endif
            Text(revision.id).font(.callout.monospaced()).textSelection(.enabled)
            if !revision.images.isEmpty {
                Text(revision.images).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if !active.isEmpty || space.coverage(for: work) {
                let ready = active.filter(\.ready).count
                let ordinals = numbers.prefix(12).map(String.init).joined(separator: ", ")
                let scope = numbers.count == 1 ? "Ordinal " : "Ordinals "
                let suffix = numbers.count > 12 ? " and \(numbers.count - 12) more" : ""
                let detail = numbers.isEmpty ? "" : " · " + scope + ordinals + suffix
                let count = active.isEmpty ? "No active Pods" : "\(ready) of \(active.count) ready"
                Text(count + detail)
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            if revision.pods.count > active.count {
                Text("\(revision.pods.count - active.count) terminating").foregroundStyle(.secondary)
            }
            #if os(iOS)
                showPods(revision)
            #endif
        }.fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func showPods(_ revision: StatefulRevision) -> some View {
        if !revision.pods.isEmpty {
            Button {
                inspect(revision.id)
            } label: {
                Text("Show Pods")
                    #if os(iOS)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    #endif
            }
            .accessibilityLabel("Show Pods for " + revision.id)
            #if os(iOS)
                .buttonStyle(.borderless)
            #endif
        }
    }
}
