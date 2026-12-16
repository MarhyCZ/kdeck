import Foundation

/// Counts observed Pods independently of a ReplicaSet's desired and ready replicas.
public struct RevisionPodCounts: Sendable {
    public private(set) var total = 0
    public private(set) var terminating = 0
    public private(set) var finished = 0
    public var active: Int { total - terminating - finished }

    public init() {}

    fileprivate mutating func record(_ pod: Pod) {
        total += 1
        if pod.isTerminating {
            terminating += 1
        } else if pod.phase == "Failed" || pod.phase == "Succeeded" {
            finished += 1
        }
    }
}

extension Workload {
    /// Keyed by ReplicaSet UID, like the revision filter in matchingPods.
    public var podCountsByRevision: [String: RevisionPodCounts] {
        pods.reduce(into: [:]) { counts, pod in
            counts[pod.owner, default: RevisionPodCounts()].record(pod)
        }
    }

    // The Deployment name is already in the navigation title. Keep both generated
    // suffixes so that two revisions or two Pods can still be distinguished.
    public static func podLabel(_ name: String, deployment: String) -> String {
        let prefix = deployment + "-"
        guard !deployment.isEmpty, name.hasPrefix(prefix), name.count > 22 else { return name }
        let suffix = name.dropFirst(prefix.count)
        guard suffix.contains("-") else { return name }
        return "…" + suffix
    }

    /// Only tint a controller green when its reported replicas and observed Pods agree.
    public var readinessConfirmed: Bool {
        ready == desired && pods.count == desired && pods.allSatisfy { $0.ready && !$0.isTerminating }
    }

    public var eventUIDs: Set<String> { Set([raw.uid] + pods.map(\.id) + sets.map(\.uid)) }

    public func matchingPods(revision: String? = nil, search: String = "", attention: Bool = false) -> [Pod] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return pods.filter { pod in
            (revision == nil || (kind == .statefulSet ? pod.revision : pod.owner) == revision)
                && (!attention || pod.needsAttention)
                && (term.isEmpty || pod.name.localizedCaseInsensitiveContains(term)
                    || pod.node.localizedCaseInsensitiveContains(term))
        }
    }
}

extension Usage {
    public static func cpuLabel(_ cores: Double) -> String {
        guard (cores * 10_000).rounded() >= 10_000 else { return amount(cores * 1000, unit: "m") }
        let rounded = (cores * 10).rounded() / 10
        return amount(rounded, unit: rounded == 1 ? "core" : "cores")
    }

    public static func memoryLabel(_ bytes: Double) -> String {
        let mib = bytes / 1_048_576
        return (mib * 10).rounded() >= 10_240 ? amount(mib / 1024, unit: "GiB") : amount(mib, unit: "MiB")
    }

    private static func amount(_ value: Double, unit: String) -> String {
        let number =
            value > 0 && value < 0.1
            ? "<" + 0.1.formatted() : value.formatted(.number.precision(.fractionLength(0...1)))
        return number + " " + unit
    }
}

public struct WorkloadEvent: Sendable, Identifiable {
    public let id, reason, message, target: String
    public let warning: Bool
    public let count: Int
    public let date: Date?

    public static func timestamp(_ value: String) -> Date? {
        guard !value.isEmpty else { return nil }
        return (try? Date(value, strategy: .iso8601))
            ?? (try? Date(value, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
    }

    private init(_ row: JSON) {
        id = row.uid
        warning = row.type.text == "Warning"
        reason = row.reason.text.or(row.type.text).or("Event")
        message = row.message.text
        target = row.involvedObject.name.text
        count = max(1, row.series.count.int, row.count.int)
        date =
            Self.timestamp(row.series.lastObservedTime.text) ?? Self.timestamp(row.lastTimestamp.text)
            ?? Self.timestamp(row.eventTime.text) ?? Self.timestamp(row.metadata.creationTimestamp.text)
    }

    public static func recent(_ rows: [JSON], for work: Workload) -> [Self] {
        let ids = work.eventUIDs
        return rows.compactMap { row -> Self? in
            guard !row.uid.isEmpty, ids.contains(row.involvedObject["uid"].text) else { return nil }
            return Self(row)
        }.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }
}

public struct WorkloadSummary: Sendable {
    public let workloads, replicas, attention, unready: String
    public let allReady, hasIssues, hasUnready: Bool

    public init(_ rows: [Workload], fresh: Bool, podsAvailable: Bool) {
        let countsKnown = fresh && !rows.contains { $0.raw.status == .null }
        let complete = countsKnown && podsAvailable
        let ready = rows.reduce(0) { $0 + $1.ready }
        let desired = rows.reduce(0) { $0 + $1.desired }
        let affected = rows.filter(\.needsAttention).count
        let failures = rows.reduce(0) { $0 + $1.unready }
        workloads = fresh ? "\(rows.count)" : "\(rows.count) visible"
        replicas = countsKnown ? "\(ready) of \(desired)" : "—"
        attention = complete ? "\(affected)" : (affected == 0 ? "—" : "\(affected)+")
        unready = complete ? "\(failures)" : "—"
        allReady = complete && desired > 0 && rows.allSatisfy(\.readinessConfirmed)
        hasIssues = affected > 0
        hasUnready = failures > 0
    }
}
