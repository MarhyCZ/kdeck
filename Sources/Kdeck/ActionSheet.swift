import KdeckKit
import SwiftUI

struct ActionSheet: View {
    let space: Workspace
    let work: Workload
    let api: API
    let action: Change
    @State private var review: Review?
    @State private var count = ""
    @State private var problem = ""
    private struct Submission: Equatable {
        let session, id: UUID
        let count: Int?
    }
    @State private var submission: Submission?
    private var submitting: Bool { submission != nil }
    @State private var zeroConfirmed = false
    var requested: Int? { Review.replicas(count) }
    private var validation: String? {
        if space.stale || (review != nil && review?.version != work.raw.metadata.resourceVersion.text) {
            return "The Deployment changed or data is stale. Cancel and review the current state."
        }
        if action == .scale {
            guard let requested else { return "Enter a whole number from 0 to 2,147,483,647." }
            if requested == work.desired { return "Choose a different replica count." }
        }
        return nil
    }
    var body: some View {
        #if os(iOS)
            ScrollView { reviewContent.padding(20) }.scrollDismissesKeyboard(.interactively)
        #else
            reviewContent.padding(24).frame(width: 500)
        #endif
    }
    private var reviewContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(action.rawValue + "?").font(.title2.bold())
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
                if let target = space.active?.native?.endpoint.target {
                    InfoRow("Project", target.project)
                    InfoRow("Location", target.location)
                    InfoRow("Cluster", target.name)
                } else {
                    InfoRow("Context", space.connectionName)
                }
                InfoRow("Server", space.active?.server ?? "")
                InfoRow("Identity", space.active?.account.or(space.active?.userName ?? "") ?? "")
                InfoRow("Credentials", space.active?.auth ?? "")
                InfoRow("Namespace", work.namespace)
                InfoRow("Deployment", work.name)
                InfoRow("Ready", "\(work.ready) of \(work.desired)")
            }.textSelection(.enabled)
            if action == .scale {
                HStack {
                    Text("Desired replicas")
                    TextField("Count", text: $count).frame(width: 92)
                        #if os(iOS)
                            .keyboardType(.numberPad).textFieldStyle(.roundedBorder)
                        #endif
                        .onChange(of: count) { zeroConfirmed = false }
                }
                .disabled(submitting)
                if let requested, requested != work.desired {
                    Text("Desired replicas · \(work.desired) → \(requested)").font(.headline).monospacedDigit()
                }
                if requested == 0 {
                    Toggle("Stop all replicas. No Pods will serve traffic.", isOn: $zeroConfirmed).foregroundStyle(
                        .orange
                    ).disabled(submitting)
                } else {
                    Text("A deployment controller may revert this change.").foregroundStyle(.secondary)
                }
            } else {
                Text(
                    "Kubernetes will replace the Pods using this Deployment’s rollout strategy. Availability may temporarily decrease."
                )
            }
            if !problem.isEmpty {
                Text(problem).foregroundStyle(.red).textSelection(.enabled)
            } else if !submitting, let validation {
                Text(validation).foregroundStyle(.secondary)
            } else if review == nil || submitting {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(submitting ? "Submitting…" : "Checking permissions and current state…")
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { space.action = nil }.keyboardShortcut(.cancelAction).disabled(submitting)
                Button(action.rawValue) {
                    submission = Submission(session: space.epoch, id: space.reviewID, count: requested)
                }.buttonStyle(.borderedProminent)
                    .disabled(
                        submitting || review == nil || validation != nil || !problem.isEmpty
                            || (action == .scale
                                && (requested == nil || requested == work.desired
                                    || (requested == 0 && !zeroConfirmed)))
                    )
            }
        }.interactiveDismissDisabled(submitting)
            .task {
                count = String(work.desired)
                do { review = try await Review.prepare(api, work, action) } catch {
                    problem = error.localizedDescription
                }
            }
            .task(id: submission) {
                guard let submission, let review else { return }
                await space.submit(
                    review, api: api, count: submission.count, session: submission.session, id: submission.id)
                if !Task.isCancelled { self.submission = nil }
            }
    }
}

struct InfoRow: View {
    let key: String, value: String
    init(_ key: String, _ value: String) {
        self.key = key
        self.value = value
    }
    var body: some View {
        #if os(iOS)
            VStack(alignment: .leading, spacing: 4) {
                Text(key).font(.caption).foregroundStyle(.secondary)
                Text(value.or("—")).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
        #else
            GridRow {
                Text(key).foregroundStyle(.secondary)
                Text(value.or("—")).fixedSize(horizontal: false, vertical: true)
            }
        #endif
    }
}
