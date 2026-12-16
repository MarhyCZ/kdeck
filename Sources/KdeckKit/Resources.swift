import Foundation

public struct Issue: LocalizedError, Sendable {
    public let message: String
    public let code: Int
    public init(_ message: String, code: Int = 0) {
        self.message = message
        self.code = code
    }
    public var errorDescription: String? { message }
}

// Read only fields used by the UI. Preserve unknown fields for structured log payloads.
@dynamicMemberLookup
public enum JSON: Sendable, Codable, Equatable {
    case object([String: JSON])
    case array([JSON])
    case string(String)
    case number(Double)
    case bool(Bool)
    case null
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let s = try? c.decode(String.self) {
            self = .string(s)
        } else if let b = try? c.decode(Bool.self) {
            self = .bool(b)
        } else if let n = try? c.decode(Double.self) {
            self = .number(n)
        } else if let a = try? c.decode([JSON].self) {
            self = .array(a)
        } else {
            self = .object(try c.decode([String: JSON].self))
        }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .string(let s): try c.encode(s)
        case .number(let n): try c.encode(n)
        case .bool(let b): try c.encode(b)
        case .object(let o): try c.encode(o)
        case .array(let a): try c.encode(a)
        }
    }
    public static func parse(_ data: Data) throws -> JSON { try JSONDecoder().decode(Self.self, from: data) }
    public subscript(dynamicMember key: String) -> JSON { self[key] }
    public subscript(_ key: String) -> JSON { fields[key] ?? .null }
    public var fields: [String: JSON] {
        if case .object(let o) = self { return o }
        return [:]
    }
    public var list: [JSON] {
        if case .array(let a) = self { return a }
        return []
    }
    public var text: String {
        if case .string(let s) = self { return s }
        return ""
    }
    public var int: Int {
        if case .number(let n) = self { return Int(exactly: n) ?? 0 }
        return Int(text) ?? 0
    }
    public var yes: Bool { self == .bool(true) }
    public var pretty: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? String(decoding: encoder.encode(self), as: UTF8.self)) ?? ""
    }
    public var uid: String { self.metadata["uid"].text }
    public var title: String { self.metadata.name.text }
    public var ns: String { self.metadata.namespace.text }
    public var owner: String { self.metadata.ownerReferences.list.first { $0.controller.yes }?["uid"].text ?? "" }
    public var imageNames: String {
        self.spec.template.spec.containers.list.map { $0.image.text }.joined(separator: ", ")
    }
    public var revision: String { self.metadata.annotations["deployment.kubernetes.io/revision"].text }
}

public enum Namespaces {
    public static let prefixes = ["kube-", "gke-", "gmp-", "openshift-"]
    public static func system(_ name: String) -> Bool { prefixes.contains(where: name.hasPrefix) }
    public static func sorted(_ names: [String], search: String = "") -> [String] {
        names.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }.sorted {
            system($0) == system($1) ? $0 < $1 : !system($0)
        }
    }
    public static func valid(_ name: String) -> Bool {
        name.count <= 63 && name.wholeMatch(of: /[a-z0-9](?:[-a-z0-9]*[a-z0-9])?/) != nil
    }
}

public enum Rollout: String, Sendable, CaseIterable {
    case stalled = "Stalled"
    case updating = "Updating"
    case partitioned = "Partitioned"
    case onDelete = "OnDelete"
    case paused = "Paused"
    case zero = "Scaled to Zero"
    case complete = "Complete"
    case unknown = "Unknown"
    public var rank: Int { Self.allCases.firstIndex(of: self) ?? 5 }
}

public struct Container: Identifiable, Hashable, Sendable {
    public let name, image, state, exit: String
    public let restarts: Int
    public let isInit, ready: Bool
    public var id: String { name }
    init(_ spec: JSON, status: JSON, isInit: Bool) {
        name = spec.name.text
        image = spec.image.text
        self.isInit = isInit
        restarts = status.restartCount.int
        ready = status.ready.yes
        let current = status.state
        state = current.waiting.reason.text.or(current.terminated.reason.text).or(
            current.running == .null ? "Waiting" : "Running")
        let last = status.lastState.terminated == .null ? current.terminated : status.lastState.terminated
        exit = last == .null ? "—" : "\(last.reason.text) (\(last.exitCode.int))"
    }
}

public struct Pod: Identifiable, Sendable {
    public let id, name, owner, node, phase, created: String
    public let revision: String
    public let readinessReason: String
    public let claims: [String]
    public let containers: [Container]
    public let ready: Bool
    public let isTerminating: Bool
    public var needsAttention: Bool { !isTerminating && (!ready || restarts > 0) }
    public var restarts: Int { containers.reduce(0) { $0 + $1.restarts } }
    public var reason: String {
        containers.first { !$0.ready && !["Running", "Completed"].contains($0.state) }?.state
            ?? (ready ? "Ready" : readinessReason.or(phase == "Running" ? "Running · Unready" : phase.or("Pending")))
    }
    public init(_ raw: JSON) {
        id = raw.uid
        owner = raw.owner
        revision = raw.metadata.labels["controller-revision-hash"].text
        claims = raw.spec.volumes.list.map { $0.persistentVolumeClaim.claimName.text }.filter { !$0.isEmpty }
        name = raw.title
        node = raw.spec.nodeName.text
        phase = raw.status.phase.text
        created = raw.metadata.creationTimestamp.text
        isTerminating = !raw.metadata.deletionTimestamp.text.isEmpty
        let condition = raw.status.conditions.list.first { $0.type.text == "Ready" }
        ready = condition?.status.text == "True"
        readinessReason = condition?.reason.text ?? ""
        let statuses = raw.status.containerStatuses.list + raw.status.initContainerStatuses.list
        containers = [false, true].flatMap { initial in
            (initial ? raw.spec.initContainers : raw.spec.containers).list.map { item in
                Container(item, status: statuses.first { $0.name == item.name } ?? .null, isInit: initial)
            }
        }
    }
}

public struct Workload: Identifiable, Sendable {
    public let raw: JSON
    public let sets: [JSON]
    public let pods: [Pod]
    public let kind: WorkloadKind
    public let id: String
    public let name, namespace, images: String
    public let desired, ready, restarts: Int
    public let conflictingPods: Set<String>
    public private(set) var state = Rollout.unknown

    private init(raw: JSON, sets: [JSON], pods: [Pod], kind: WorkloadKind, conflicts: Set<String> = []) {
        self.raw = raw
        self.sets = sets
        self.pods = pods
        self.kind = kind
        self.name = raw.title
        self.namespace = raw.ns
        self.id = kind.rawValue + "/" + namespace + "/" + raw.uid
        self.images = raw.imageNames
        self.desired = raw.spec.replicas == .null ? 1 : raw.spec.replicas.int
        self.ready = raw.status.readyReplicas.int
        self.restarts = pods.reduce(0) { $0 + $1.restarts }
        self.conflictingPods = conflicts
        // Compute once per inventory rebuild, never inside each comparison when sorting the table.
        self.state = rolloutState
    }
    public var restartable: Bool { kind == .deployment && desired > 0 && !raw.spec.paused.yes }
    public var progress: JSON { raw.status.conditions.list.first { $0.type.text == "Progressing" } ?? .null }
    private var rolloutState: Rollout {
        let s = raw.status
        if s == .null { return .unknown }
        if kind == .statefulSet { return statefulRollout }
        if raw.spec.paused.yes { return .paused }
        if s.observedGeneration.int < raw.metadata.generation.int { return .updating }
        if desired == 0 {
            return s.replicas.int == 0 && s.terminatingReplicas.int == 0 && pods.isEmpty ? .zero : .updating
        }
        if progress.status.text == "False" { return .stalled }
        return s.updatedReplicas.int == desired && s.replicas.int == desired && s.availableReplicas.int == desired
            && ready == desired ? .complete : .updating
    }
    public var rank: Int { state.rank }
    public var reason: String {
        if raw.status.observedGeneration.int < raw.metadata.generation.int { return "Waiting for the controller" }
        if state == .zero { return "No replicas requested" }
        if kind == .statefulSet { return statefulReason }
        return progress.message.text.or(progress.reason.text).or(state.rawValue)
    }
    public static func join(
        _ deployments: [JSON], _ replicas: [JSON], _ pods: [JSON], statefulSets: [JSON] = []
    ) -> [Self] {
        let byDeployment = Dictionary(grouping: replicas, by: \.owner)
        let bySet = Dictionary(grouping: pods.filter { !$0.uid.isEmpty }, by: \.owner)
        // Index only names that can collide with an ordinal. Never use a name to establish ownership.
        var candidates = [String: [JSON]]()
        if !statefulSets.isEmpty {
            for pod in pods {
                guard let dash = pod.title.lastIndex(of: "-"), Int(pod.title[pod.title.index(after: dash)...]) != nil
                else { continue }
                candidates[pod.ns + "/" + pod.title[..<dash], default: []].append(pod)
            }
        }
        let stateful = statefulSets.filter {
            !$0.uid.isEmpty && ($0.kind.text.isEmpty || $0.kind.text == "StatefulSet")
        }.map { set in
            let owned = (bySet[set.uid] ?? []).filter { $0.ns == set.ns }
            let conflicts = (candidates[set.ns + "/" + set.title] ?? []).filter { $0.owner != set.uid }
            return Self(
                raw: set, sets: [],
                pods: owned.map(Pod.init).sorted {
                    $0.name.compare($1.name, options: .numeric) == .orderedAscending
                }, kind: .statefulSet, conflicts: Set(conflicts.map(\.title)))
        }
        return deployments.filter { !$0.uid.isEmpty && ($0.kind.text.isEmpty || $0.kind.text == "Deployment") }.map {
            deployment in
            let sets = (byDeployment[deployment.uid] ?? []).filter { $0.ns == deployment.ns && !$0.uid.isEmpty }
                .sorted { Int($0.revision) ?? 0 > Int($1.revision) ?? 0 }
            let children = sets.flatMap { bySet[$0.uid] ?? [] }.filter { $0.ns == deployment.ns }
            return Self(
                raw: deployment, sets: sets, pods: children.map(Pod.init).sorted { $0.name < $1.name },
                kind: .deployment)
        } + stateful
    }
}
extension String {
    public func or(_ fallback: String) -> String { isEmpty ? fallback : self }
}
