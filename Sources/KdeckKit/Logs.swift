import Foundation

public struct LogEntry: Identifiable, Sendable, Hashable {
    public let id = UUID()
    public let timestamp, pod, container, message, original, severity: String
    public let sourceUID: String?
    // Kubernetes timestamps are UTC with optional fractional seconds. Drop
    // the suffix so the whole second sorts before its fractional parts.
    public let timeKey: Substring
    private static func sortKey(_ timestamp: String) -> Substring {
        var key = timestamp[...]
        if key.last == "Z" { key = key.dropLast() }
        if key.utf8.count > 19, key.contains(".") {
            while key.last == "0" { key = key.dropLast() }
            if key.last == "." { key = key.dropLast() }
        }
        return key
    }
    public var clock: String { timestamp.count > 19 ? String(timestamp.dropFirst(11).prefix(8)) : timestamp }
    public init(
        timestamp: String, pod: String, container: String, message: String, original: String? = nil,
        severity: String = "", sourceUID: String? = nil
    ) {
        self.sourceUID = sourceUID
        self.timestamp = timestamp
        timeKey = Self.sortKey(timestamp)
        self.pod = pod
        self.container = container
        self.message = message
        self.original = original ?? message
        self.severity = severity
    }
    public init(cloud entry: JSON) {
        let labels = entry.resource.labels
        self.init(
            timestamp: entry.timestamp.text, pod: labels.pod_name.text, container: labels.container_name.text,
            message: entry.textPayload.text.or(entry.jsonPayload.message.text).or(entry.jsonPayload.pretty),
            original: entry.pretty, severity: entry.severity.text)
    }
    public static func live(_ line: String, pod: String, container: String, sourceUID: String? = nil) -> Self {
        let parts = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
        let timed = parts.count == 2 && parts[0].contains("T")
        let raw = timed ? String(parts[1]) : line
        let json = raw.first == "{" ? try? JSON.parse(Data(raw.utf8)) : nil
        return Self(
            timestamp: timed ? String(parts[0]) : "", pod: pod, container: container,
            message: json?.message.text.or(raw) ?? raw, original: raw, severity: json?.severity.text ?? "", sourceUID: sourceUID)
    }
    public var cost: Int {
        original.utf8.count + message.utf8.count + pod.utf8.count + container.utf8.count + timestamp.utf8.count
    }
}

public struct LogBuffer: Sendable {
    public private(set) var rows = ArraySlice<LogEntry>()
    public private(set) var dropped = 0, bytes = 0
    public init() {}
    public mutating func append(contentsOf batch: ArraySlice<LogEntry>, onEvict: (UUID) -> Void = { _ in }) {
        for row in batch { append(row, onEvict: onEvict) }
    }
    public mutating func append(_ item: LogEntry, onEvict: (UUID) -> Void = { _ in }) {
        bytes += item.cost
        rows.append(item)
        while rows.count > 20_000 || bytes > 32 * 1024 * 1024 {
            if let first = rows.popFirst() {
                onEvict(first.id)
                bytes -= first.cost
                dropped += 1
            }
        }
        if rows.startIndex >= 4096 { rows = ArraySlice(Array(rows)) }
    }
}

public struct CloudBinding: Codable, Hashable, Sendable {
    public var account, project, location, cluster: String
    public init(account: String = "", project: String = "", location: String = "", cluster: String = "") {
        self.account = account
        self.project = project
        self.location = location
        self.cluster = cluster
    }
    public var valid: Bool {
        account.contains("@") && !account.contains(where: \.isWhitespace)
            && [project, location, cluster].allSatisfy {
                $0.wholeMatch(of: /[a-z0-9][a-z0-9-]*/) != nil
            }
    }
}

public struct HistoryQuery: Sendable {
    public let binding: CloudBinding
    public let filter: String
    public let start, end: Date
    private let stateful: StatefulHistoryScope?
    private let selectedPod: String
    private let selectedContainer: String
    public static func quote(_ s: String) -> String {
        String(decoding: (try? JSONEncoder().encode(s)) ?? Data(), as: UTF8.self).replacingOccurrences(
            of: "\\/", with: "/")
    }
    public init(
        _ binding: CloudBinding, namespace: String, labels: [String: String], allowNamespace: Bool = false,
        pod: String = "", container: String = "", phrase: String, start: Date, end: Date,
        stateful: StatefulHistoryScope? = nil
    ) throws {
        guard binding.valid, !namespace.isEmpty, start < end else {
            throw Issue("Check the cloud connection, namespace and time range.")
        }
        self.stateful = stateful
        selectedPod = pod
        selectedContainer = container
        let start = max(start, stateful?.created ?? start)
        if let stateful {
            guard stateful.valid, namespace == stateful.namespace, labels.isEmpty, !allowNamespace,
                pod.isEmpty || stateful.accepts(pod)
            else { throw Issue("Cannot establish StatefulSet scope. Refresh the workload and choose a Pod.") }
            guard start < end else { throw Issue("This period ends before the StatefulSet was created.") }
        }
        guard stateful != nil || !labels.isEmpty || !pod.isEmpty || allowNamespace else {
            throw Issue("No stable workload labels. Explicitly select a namespace search to continue.")
        }
        self.binding = binding
        self.start = start
        self.end = end
        let q = Self.quote
        var terms = [
            "resource.type=\"k8s_container\"", "resource.labels.project_id=" + q(binding.project),
            "resource.labels.location=" + q(binding.location), "resource.labels.cluster_name=" + q(binding.cluster),
            "resource.labels.namespace_name=" + q(namespace), "timestamp>=" + q(start.ISO8601Format()),
            "timestamp<" + q(end.ISO8601Format()),
        ]
        for (key, value) in labels.sorted(by: { $0.key < $1.key }) {
            let original = "labels." + q("k8s-pod/" + key) + "=" + q(value)
            let normalized = "labels." + q("k8s-pod/" + key.replacingOccurrences(of: ".", with: "_")) + "=" + q(value)
            terms.append(original == normalized ? original : "(" + original + " OR " + normalized + ")")
        }
        if let stateful, pod.isEmpty {
            terms.append("resource.labels.pod_name =~ " + q(stateful.namePattern))
        }
        if !pod.isEmpty { terms.append("resource.labels.pod_name=" + q(pod)) }
        if !container.isEmpty { terms.append("resource.labels.container_name=" + q(container)) }
        if !phrase.isEmpty { terms.append("(textPayload:" + q(phrase) + " OR jsonPayload.message:" + q(phrase) + ")") }
        filter = terms.joined(separator: "\nAND ")
    }
    public func page(token: String, accessToken: String) async throws -> ([LogEntry], String) {
        try await page(token: token, accessToken: accessToken, send: GoogleHTTP.send)
    }
    func page(token: String, accessToken: String, send: Response) async throws -> ([LogEntry], String) {
        var req = URLRequest(url: URL(string: "https://logging.googleapis.com/v2/entries:list")!)
        req.httpMethod = "POST"
        req.setValue("Bearer " + accessToken, forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(binding.project, forHTTPHeaderField: "X-Goog-User-Project")
        var body: [String: Any] = [
            "resourceNames": ["projects/" + binding.project], "filter": filter, "orderBy": "timestamp desc",
            "pageSize": 150,
        ]
        if !token.isEmpty { body["pageToken"] = token }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        try Task.checkCancellation()
        let result: JSON
        do { result = try await send(req) } catch let err as Issue where err.code == 403 {
            throw Issue(
                "Cloud Logging denied access. Check Logs Viewer, API enablement and quota project permissions for \(binding.project)."
            )
        }
        let entries = result.entries.list.filter { row in
            guard let stateful else { return true }
            let labels = row.resource.labels
            guard row.resource.type.text == "k8s_container",
                labels.project_id.text == binding.project, labels.cluster_name.text == binding.cluster,
                labels.location.text == binding.location, labels.namespace_name.text == stateful.namespace,
                selectedPod.isEmpty || labels.pod_name.text == selectedPod,
                selectedContainer.isEmpty || labels.container_name.text == selectedContainer,
                stateful.accepts(labels.pod_name.text), let timestamp = metricDate(row.timestamp.text)
            else { return false }
            return timestamp >= start && timestamp < end
        }
        return (entries.map(LogEntry.init(cloud:)), result.nextPageToken.text)
    }
}
