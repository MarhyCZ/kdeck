import Foundation

public struct CollectionState: Sendable {
    public var rows = [String: JSON]()
    public var version = ""
    public var warning = ""
    public var stale = false
    public var updated = Date()
    public init(_ list: [JSON], version: String) {
        rows = Dictionary(list.map { ($0.uid, $0) }, uniquingKeysWith: { _, latest in latest })
        self.version = version
    }
    public mutating func apply(_ event: JSON) throws {
        let obj = event["object"]
        switch event.type.text {
        case "ADDED", "MODIFIED": rows[obj.uid] = obj
        case "DELETED": rows.removeValue(forKey: obj.uid)
        case "BOOKMARK": break
        case "ERROR": throw Issue("The watch needs to reconnect.", code: obj.code.int)
        default: throw Issue("Unrecognized watch response.")
        }
        version = obj.metadata.resourceVersion.text.or(version)
        updated = Date()
    }
}

public actor Monitor {
    private let api: API
    private let path: String
    private var state = CollectionState([], version: "")
    private var pending: Task<Void, Never>?
    private let sink: @Sendable (CollectionState) async -> Void
    public init(api: API, path: String, sink: @escaping @Sendable (CollectionState) async -> Void) {
        self.api = api
        self.path = path
        self.sink = sink
    }
    func consume(_ line: String) throws {
        try state.apply(JSON.parse(Data(line.utf8)))
        if pending == nil {
            pending = Task {
                try? await Task.sleep(for: .milliseconds(150))
                if !Task.isCancelled { await publish() }
            }
        }
    }
    func publish() async {
        pending = nil
        await sink(state)
    }
    public func run() async {
        defer { pending?.cancel() }
        var delay = 1.0
        var reload = true
        while !Task.isCancelled {
            do {
                if reload {
                    let result = try await api.list(path)
                    try Task.checkCancellation()
                    state = CollectionState(result.0, version: result.1)
                    reload = false
                    await publish()
                }
                let params = [
                    "watch": "true", "allowWatchBookmarks": "true", "timeoutSeconds": "240",
                    "resourceVersion": state.version,
                ]
                try await api.stream(path, params) { line in try await self.consume(line) }
                delay = 1
                try await Task.sleep(for: .milliseconds(300))
            } catch {
                guard !Task.isCancelled else { return }
                let code = (error as? Issue)?.code
                if code == 410 { reload = true }
                let snapshot = code == 403 && !reload
                state.warning = snapshot ? "Snapshot only. Refresh to update." : error.localizedDescription
                if let network = error as? URLError,
                    [
                        .timedOut, .cannotConnectToHost, .cannotFindHost, .notConnectedToInternet,
                        .networkConnectionLost, .dnsLookupFailed,
                    ].contains(network.code)
                {
                    state.warning = "Cluster unreachable. Check the network, VPN and control plane access."
                }
                state.stale = true
                await publish()
                if code == 403 || code == 401 || code == 404 { return }
                reload = true
                try? await Task.sleep(for: .seconds(delay + Double.random(in: 0...0.5)))
                delay = min(delay * 2, 30)
            }
        }
    }
}

public struct Usage: Sendable {
    public var cores = 0.0, bytes = 0.0
    public static func quantity(_ value: String) -> Double? {
        let units: [String: Double] = [
            "n": 1e-9, "u": 1e-6, "m": 0.001, "k": 1e3, "M": 1e6, "G": 1e9, "T": 1e12, "Ki": 1024, "Mi": 1_048_576,
            "Gi": 1_073_741_824, "Ti": 1_099_511_627_776,
        ]
        if let n = Double(value) { return n }
        for (unit, factor) in units where value.hasSuffix(unit) {
            return Double(value.dropLast(unit.count)).map { $0 * factor }
        }
        return nil
    }
    public struct Sample: Sendable, Identifiable {
        public let id: String
        public let cores, bytes: Double
    }
    public private(set) var samples: [Sample] = []
    public var count: Int { samples.count }
    public var time = ""
    public init(_ metrics: [JSON], pods: [Pod]) {
        var names = Set(pods.map(\.name))
        let created = Dictionary(pods.compactMap { pod in
            metricDate(pod.created).map { (pod.name, $0) }
        }, uniquingKeysWith: max)
        for pod in metrics where names.contains(pod.title) {
            if let since = created[pod.title], let observed = metricDate(pod.timestamp.text), observed < since {
                continue
            }
            var cpu = 0.0
            var memory = 0.0
            let containers = pod.containers.list
            guard !containers.isEmpty,
                containers.allSatisfy({ container in
                    guard let c = Self.quantity(container.usage.cpu.text),
                        let m = Self.quantity(container.usage.memory.text),
                        c.isFinite, m.isFinite, c >= 0, m >= 0
                    else { return false }
                    cpu += c
                    memory += m
                    return true
                })
            else { continue }
            guard cpu.isFinite, memory.isFinite else { continue }
            names.remove(pod.title)
            samples.append(Sample(id: pod.title, cores: cpu, bytes: memory))
            time = max(time, pod.timestamp.text)
            cores += cpu
            bytes += memory
        }
        samples.sort { $0.id.compare($1.id, options: .numeric) == .orderedAscending }
    }
}
