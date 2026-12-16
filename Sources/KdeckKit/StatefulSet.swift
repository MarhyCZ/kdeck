import Foundation

public enum WorkloadKind: String, Sendable, CaseIterable {
    case deployment = "Deployment"
    case statefulSet = "StatefulSet"

    public var resource: String { rawValue.lowercased() + "s" }
    public var plural: String { rawValue + "s" }
}

extension Workload {
    public var claimTemplates: String {
        raw.spec.volumeClaimTemplates.list.map(\.title).filter { !$0.isEmpty }.joined(separator: ", ")
    }
    public var strategy: String {
        kind == .statefulSet ? raw.spec.updateStrategy.type.text.or("RollingUpdate") : raw.spec.strategy.type.text
    }
    public var partition: Int { raw.spec.updateStrategy.rollingUpdate.partition.int }
    public var firstOrdinal: Int { max(0, min(Int(Int32.max), raw.spec.ordinals.start.int)) }
    public var currentRevision: String { raw.status.currentRevision.text }
    public var updateRevision: String { raw.status.updateRevision.text }
    public var podAccessHint: String {
        kind == .statefulSet ? "Check access to Pods." : "Check access to Pods and ReplicaSets."
    }
    public var unready: Int { pods.lazy.filter { !$0.isTerminating && !$0.ready }.count }
    public var needsAttention: Bool { state == .stalled || unready > 0 }

    // Report gaps only after the caller has established that Pod inventory is complete.
    public var missingReplicas: String? {
        guard kind == .statefulSet, desired > 0, desired <= Int32.max else { return nil }
        let observed = Set(pods.compactMap { ordinal(for: $0.name) })
        let range = firstOrdinal..<(firstOrdinal + desired)
        let count = desired - observed.filter(range.contains).count
        guard count > 0 else { return nil }
        let names = range.lazy.filter { !observed.contains($0) }.prefix(3).map { "\(name)-\($0)" }
        return "Missing Pods · " + names.joined(separator: ", ") + (count > 3 ? " and \(count - 3) more" : "")
    }

    public func ordinal(for pod: String) -> Int? {
        guard pod.hasPrefix(name + "-") else { return nil }
        let suffix = pod.dropFirst(name.count + 1)
        guard let n = Int(suffix), n >= 0, String(n) == suffix else { return nil }
        return n
    }

    var statefulRollout: Rollout {
        let s = raw.status
        guard s.observedGeneration != .null else { return .unknown }
        guard s.observedGeneration.int >= raw.metadata.generation.int else { return .updating }
        if desired == 0 { return s.replicas.int == 0 && pods.isEmpty ? .zero : .updating }
        guard strategy == "RollingUpdate" || strategy == "OnDelete" else { return .unknown }
        guard !pods.contains(where: { !$0.ready || $0.isTerminating }),
            ready == desired, s.replicas.int == desired,
            s.availableReplicas == .null || s.availableReplicas.int == desired
        else { return .updating }
        guard !updateRevision.isEmpty else { return .unknown }
        let old = pods.filter { !$0.revision.isEmpty && $0.revision != updateRevision && !$0.isTerminating }
        if strategy == "OnDelete" {
            return s.updatedReplicas.int == desired && old.isEmpty ? .complete : .onDelete
        }
        if partition > 0 {
            let protectedCount = min(partition, desired)
            guard s.updatedReplicas.int >= desired - protectedCount,
                !old.contains(where: { (ordinal(for: $0.name) ?? Int.max) >= firstOrdinal + protectedCount })
            else { return .updating }
            return .partitioned
        }
        return currentRevision == updateRevision && s.updatedReplicas.int == desired && old.isEmpty
            ? .complete : .updating
    }

    var statefulReason: String {
        switch state {
        case .onDelete: return "OnDelete waits for Pods to be replaced before applying the new revision."
        case .partitioned:
            return
                "Partition \(partition) keeps the first \(min(desired, partition)) replicas on their existing revision."
        case .complete: return "All replicas are ready and on the update revision."
        case .unknown: return "Waiting for revision details · " + strategy
        default:
            if let pod = pods.last(where: { !$0.ready && !$0.isTerminating }) {
                return pod.name + " · " + pod.reason
            }
            if let pod = pods.last(where: \.isTerminating) { return pod.name + " · Terminating" }
            return "\(strategy) · \(raw.status.updatedReplicas.int) of \(desired) updated"
        }
    }
}

public struct StatefulRevision: Identifiable, Sendable {
    public let id: String
    public let number: Int?
    public let images: String
    public let pods: [Pod]
    public let role: String
}

extension Workload {
    public func statefulRevisions(_ records: [JSON]) -> [StatefulRevision] {
        let retained = Dictionary(
            records.filter { $0.owner == raw.uid && $0.ns == namespace && !$0.title.isEmpty }
                .map { ($0.title, $0) }, uniquingKeysWith: { _, latest in latest })
        let groups = Dictionary(grouping: pods, by: \.revision)
        let names = Set(retained.keys).union(groups.keys).union([currentRevision, updateRevision]).subtracting([""])
        return names.map { name in
            let record = retained[name]
            let members = groups[name] ?? []
            let role =
                name == updateRevision
                ? (name == currentRevision ? "Current" : "Update")
                : (name == currentRevision ? "Current" : "Earlier")
            let images = record?.data.imageNames ?? ""
            return StatefulRevision(
                id: name, number: record?["revision"].int,
                images: images.or(name == updateRevision ? self.images : ""), pods: members, role: role)
        }.sorted { lhs, rhs in
            if lhs.role != rhs.role {
                return lhs.role == "Update" || rhs.role == "Earlier"
            }
            if lhs.number != rhs.number { return (lhs.number ?? 0) > (rhs.number ?? 0) }
            return lhs.id < rhs.id
        }
    }
}

/// Cloud container resources identify a stable name, not a particular Pod UID.
public struct StatefulHistoryScope: Sendable, Hashable {
    public let name: String
    public let namespace: String
    public let uid: String
    public let created: Date?
    public let conflicts: Set<String>

    public init?(_ work: Workload) {
        guard work.kind == .statefulSet else { return nil }
        name = work.name
        namespace = work.namespace
        uid = work.raw.uid
        created = metricDate(work.raw.metadata.creationTimestamp.text)
        conflicts = work.conflictingPods
    }

    var valid: Bool {
        Namespaces.valid(namespace) && !uid.isEmpty && name.utf8.count <= 253
            && name.wholeMatch(of: /[a-z0-9][a-z0-9.-]*/) != nil
    }
    var namePattern: String {
        "^" + name.replacingOccurrences(of: ".", with: "\\.") + "-(0|[1-9][0-9]*)$"
    }
    func accepts(_ pod: String) -> Bool {
        guard pod.hasPrefix(name + "-"), !conflicts.contains(pod) else { return false }
        let suffix = pod.dropFirst(name.count + 1)
        guard let n = Int(suffix), n >= 0 else { return false }
        return String(n) == suffix
    }
}

extension Workload {
    public var historyHint: String {
        var hint = "Pod names can span replacements."
        if metricDate(raw.metadata.creationTimestamp.text) == nil {
            hint += " Creation time unavailable. Earlier sets may be included."
        }
        if !conflictingPods.isEmpty { hint += " Conflicting Pod names excluded." }
        return hint
    }
}
