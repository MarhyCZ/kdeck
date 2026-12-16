import Foundation

public struct CloudMonitoring: MetricsHistoryProvider {
    private let binding: CloudBinding
    private let token: Token
    private let send: Response

    public init(binding: CloudBinding, token: @escaping Token, transport: Response? = nil) {
        self.binding = binding
        self.token = token
        send = transport ?? GoogleHTTP.send
    }

    private func metric(_ kind: ResourceSeries, nodes: Bool) -> String {
        let path =
            switch kind {
            case .cpu: "cpu/core_usage_time"
            case .memory: "memory/used_bytes"
            case .cpuRequest: "cpu/request_cores"
            case .memoryRequest: "memory/request_bytes"
            case .cpuLimit: "cpu/limit_cores"
            case .memoryLimit: "memory/limit_bytes"
            }
        return "kubernetes.io/" + (nodes ? "node/" : "container/") + path
    }

    private func filter(_ target: MetricsTarget) throws -> String {
        guard binding.valid else { throw Issue("Check the Cloud Monitoring connection.") }
        let quote = HistoryQuery.quote
        let type = target == .nodes ? "k8s_node" : "k8s_container"
        var terms = [
            "resource.type = " + quote(type), "resource.labels.project_id = " + quote(binding.project),
            "resource.labels.location = " + quote(binding.location),
            "resource.labels.cluster_name = " + quote(binding.cluster),
        ]
        if case .statefulSet(let set) = target {
            guard set.valid else { throw Issue("Cannot establish StatefulSet scope. Refresh the workload.") }
            terms.append("resource.labels.namespace_name = " + quote(set.namespace))
            terms.append("resource.labels.pod_name = starts_with(" + quote(set.name + "-") + ")")
        }
        if case .deployment(let namespace, _, _, let revisions) = target {
            guard Namespaces.valid(namespace), !revisions.isEmpty, revisions.allSatisfy({ !$0.name.isEmpty }) else {
                throw Issue("No owned ReplicaSets available. Check access to ReplicaSets and refresh.")
            }
            terms.append("resource.labels.namespace_name = " + quote(namespace))
            // Keep the server filter small even for Deployments with many revisions.
            // Locally require an owned ReplicaSet before admitting any returned Pod.
            let prefix = revisions.dropFirst().reduce(revisions[0].podPrefix) { prefix, revision in
                prefix.commonPrefix(with: revision.podPrefix)
            }
            guard !prefix.isEmpty else { throw Issue("The retained ReplicaSets have no shared Pod name prefix.") }
            terms.append("resource.labels.pod_name = starts_with(" + quote(prefix) + ")")
        }
        return terms.joined(separator: " AND ")
    }

    private struct ResultSet: Sendable {
        let kind: ResourceSeries
        var sources = [String: MetricsHistory.Buckets]()
        var partial = false
        var error: String?
        var code = 0
    }

    public func history(_ query: MetricsQuery) async throws -> MetricsHistory {
        let scope = try filter(query.target)
        if case .statefulSet(let set) = query.target, let created = set.created, created >= query.end {
            throw Issue("This period ends before the StatefulSet was created.")
        }
        try Task.checkCancellation()
        let access = try await token()
        try Task.checkCancellation()
        let kinds: [ResourceSeries] = query.target == .nodes ? [.cpu, .memory] : ResourceSeries.allCases
        let results = try await withThrowingTaskGroup(of: ResultSet.self) { group in
            for kind in kinds {
                group.addTask {
                    do { return try await self.read(kind, query, scope, access) } catch {
                        try Task.checkCancellation()
                        if let issue = error as? Issue, issue.code == 403 {
                            return ResultSet(
                                kind: kind,
                                error:
                                    "Cloud Monitoring denied access. Check Monitoring Viewer, API enablement and quota project permissions for \(binding.project).",
                                code: 403)
                        }
                        if error is CancellationError { throw error }
                        let code = (error as? Issue)?.code ?? 0
                        let message =
                            code == 400
                            ? "Cloud Monitoring rejected the metrics query. Try a shorter period or refresh the cluster."
                            : error.localizedDescription
                        return ResultSet(kind: kind, error: message, code: code)
                    }
                }
            }
            var all = [ResultSet]()
            for try await result in group { all.append(result) }
            return all
        }
        try Task.checkCancellation()
        var sources = [String: MetricsHistory.Series]()
        var warnings = Set<String>()
        for result in results {
            if result.partial {
                warnings.insert("Cloud Monitoring returned incomplete data. Totals cover reported samples only.")
            }
            for (name, buckets) in result.sources { sources[name, default: [:]][result.kind] = buckets }
        }
        let failures = results.filter { $0.error != nil }.sorted { $0.kind.rawValue < $1.kind.rawValue }
        if sources.isEmpty {
            if let failure = failures.first(where: { $0.code == 403 }) ?? failures.first, let message = failure.error {
                throw Issue(message, code: failure.code)
            }
            if let error = warnings.sorted().first { throw Issue(error) }
        }
        // An unavailable reference line must not make valid usage look unreliable.
        for (reason, failed) in Dictionary(grouping: failures, by: { $0.error ?? "" }) {
            let names = failed.map { failure in
                switch failure.kind {
                case .cpu: "CPU usage"
                case .memory: "memory usage"
                case .cpuLimit: "CPU limit"
                case .memoryLimit: "memory limit"
                case .cpuRequest: "CPU request"
                case .memoryRequest: "memory request"
                }
            }
            warnings.insert("Missing \(names.formatted(.list(type: .and))). \(reason)")
        }
        if case .statefulSet(let set) = query.target {
            if set.created == nil { warnings.insert("Creation time unavailable. Earlier sets may be included.") }
            if !set.conflicts.isEmpty { warnings.insert("Conflicting Pod names excluded.") }
        }
        if query.target.revisions.contains(where: { $0.name.count >= 58 }) {
            warnings.insert("Long ReplicaSet names limit history to Pods with a known owner.")
        }
        return MetricsHistory(query: query, sources: sources, warnings: warnings.sorted())
    }

    private func read(
        _ kind: ResourceSeries, _ query: MetricsQuery, _ scope: String, _ access: String
    ) async throws -> ResultSet {
        let nodes = query.target == .nodes
        let label = nodes ? "node_name" : "pod_name"
        let type = metric(kind, nodes: nodes)
        let endpoint = URL(string: "https://monitoring.googleapis.com/v3/projects/\(binding.project)/timeSeries")!
        // Sum container and memory_type series once per Pod or node, after converting counters to rates.
        var start = query.start
        if case .statefulSet(let set) = query.target, let created = set.created { start = max(start, created) }
        let params = [
            "filter": "metric.type = " + HistoryQuery.quote(type) + " AND " + scope,
            "interval.startTime": start.ISO8601Format(),
            "interval.endTime": query.end.ISO8601Format(),
            "aggregation.alignmentPeriod": "\(query.step)s",
            "aggregation.perSeriesAligner": kind == .cpu ? "ALIGN_RATE" : "ALIGN_MEAN",
            "aggregation.crossSeriesReducer": "REDUCE_SUM",
            "aggregation.groupByFields": "resource.label." + label,
            "view": "FULL", "pageSize": "10000",
        ]
        let revisions = query.target.revisions
        var result = ResultSet(kind: kind)
        var pages = Set<String>()
        var cursor = ""
        repeat {
            try Task.checkCancellation()
            var items = params.map { URLQueryItem(name: $0.key, value: $0.value) }
            if !cursor.isEmpty { items.append(URLQueryItem(name: "pageToken", value: cursor)) }
            var request = URLRequest(url: endpoint.appending(queryItems: items))
            request.setValue("Bearer " + access, forHTTPHeaderField: "Authorization")
            request.setValue(binding.project, forHTTPHeaderField: "X-Goog-User-Project")
            let page = try await send(request)
            try Task.checkCancellation()
            if !page.executionErrors.list.isEmpty || !page.unreachable.list.isEmpty { result.partial = true }
            for row in page.timeSeries.list {
                let name = row.resource.labels[label].text
                let labels = row.resource.labels
                // Reduction can drop constant labels. Reject any conflicting scope the API does include.
                guard !name.isEmpty, labels.project_id.text.or(binding.project) == binding.project,
                    labels.location.text.or(binding.location) == binding.location,
                    labels.cluster_name.text.or(binding.cluster) == binding.cluster,
                    row.metric.type.text.or(type) == type
                else {
                    result.partial = true
                    continue
                }
                if case .deployment(let namespace, _, _, _) = query.target,
                    labels.namespace_name.text.or(namespace) != namespace
                {
                    result.partial = true
                    continue
                }
                var earliest = start
                if case .statefulSet(let set) = query.target {
                    guard labels.namespace_name.text.or(set.namespace) == set.namespace,
                        row.resource.type.text.or("k8s_container") == "k8s_container"
                    else { result.partial = true; continue }
                    guard set.accepts(name) else { continue }
                } else if !nodes {
                    guard let revision = revisions.first(where: { $0.accepts(name) }) else {
                        // Sibling Deployments can share the server prefix. They are outside
                        // this query, not evidence that the requested series is incomplete.
                        continue
                    }
                    earliest = max(earliest, revision.created ?? earliest, revision.longNamePods[name] ?? earliest)
                }
                for point in row.points.list {
                    guard let time = metricDate(point.interval.endTime.text) else {
                        result.partial = true
                        continue
                    }
                    guard time > earliest, time <= query.end else { continue }
                    let value: Double?
                    if case .number(let n) = point.value.doubleValue {
                        value = n
                    } else {
                        value = Double(point.value.int64Value.text)
                    }
                    guard let value, value.isFinite, value >= 0 else {
                        result.partial = true
                        continue
                    }
                    result.sources[name, default: [:]][time] = value
                }
            }
            cursor = page.nextPageToken.text
            if !cursor.isEmpty, !pages.insert(cursor).inserted || pages.count >= 32 {
                throw Issue("Too many monitoring results. Choose a shorter time range.")
            }
        } while !cursor.isEmpty
        return result
    }
}
