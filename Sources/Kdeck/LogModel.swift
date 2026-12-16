import KdeckKit
import SwiftUI

struct Source: Hashable {
    let uid, pod, container: String
    let restarts: Int
    var label: String { pod + " / " + container }
}
actor Inbox {
    private var buffer = LogBuffer()
    private var changes = false
    func push(_ row: LogEntry) {
        buffer.append(row)
        changes = true
    }
    func drain() -> LogBuffer? {
        guard changes else { return nil }
        changes = false
        let result = buffer
        buffer = LogBuffer()
        return result
    }
}

@Observable final class LogModel {
    var history = false {
        didSet {
            guard oldValue != history else { return }
            // Explicit Pod shortcuts can change mode while Logs is unmounted.
            stop()
            previous = false
            clearSource()
            inspected = nil
            selection = nil
            filter = ""
            find = ""
            visible = []
            matches = []
            scrollRequest = nil
        }
    }
    private(set) var replacementNotice = ""
    var previous = false {
        didSet { if oldValue != previous { clearSource() } }
    }
    enum Tail { case following, reading, paused }
    private(set) var tail = Tail.following
    struct ScrollRequest: Equatable {
        let row: UUID
        let anchor: UnitPoint
        // Resume must be observable even when no new line matched.
        let token = UUID()
    }
    var wrap = false
    // Live and History share source controls. Invalidate retained results even
    // when the tab is unmounted and no SwiftUI onChange handler can run.
    private(set) var pod = ""
    private(set) var podID = ""
    var container = "" {
        didSet {
            if oldValue != container {
                previous = false
                resetHistory()
                clearSource()
            }
        }
    }

    func choosePod(_ selection: Pod?, container name: String = "") {
        let uid = selection?.id ?? ""
        guard podID != uid || container != name else { return }
        if scope == "Pod" { resetHistory() }
        previous = false
        podID = uid
        pod = selection?.name ?? ""
        container = name
        clearSource()
    }

    struct StreamRequest: Equatable {
        let history, previous: Bool
        let podID, container: String
        let sources: [Source]
    }
    func request(_ work: Workload) -> StreamRequest {
        StreamRequest(
            history: history, previous: previous, podID: podID, container: container,
            sources: history ? [] : sources(work))
    }
    var live = LogBuffer()
    var errors = [Source: String]()
    static let sourceLimit = 8
    private(set) var included = [Source]()
    var streamCount = 0
    var limited: Bool { streamCount > Self.sourceLimit }
    var errorSummary: String {
        errors.map { $0.key.label + " · " + $0.value }.sorted().joined(separator: "\n")
    }
    var dropped = 0
    var unseen = 0
    var filter = ""
    var find = ""
    var phrase = ""
    var range = 60
    var from = Date().addingTimeInterval(-3600)
    var to = Date()
    var scope = "Labels" {
        didSet { if oldValue != scope { resetHistory() } }
    }
    var config: CloudBinding? {
        didSet { if oldValue != config { resetHistory() } }
    }
    var submitted: HistoryQuery?
    var results = [LogEntry]()
    var next = ""
    var notice = ""
    var searching = false
    var showingConfig = false
    var selection: UUID?
    var inspected: LogEntry?
    var visible = [LogEntry]()
    var matches = [UUID]() {
        didSet {
            if oldValue.isEmpty != matches.isEmpty { hasMatches = !matches.isEmpty }
        }
    }
    private(set) var hasMatches = false
    var findIndex = 0
    private(set) var scrollRequest: ScrollRequest?
    // Deltas only describe batches received after the current snapshot was taken.
    // A changed query, source or Resume always takes a fresh snapshot.
    @ObservationIgnored private var pendingCount = 0
    @ObservationIgnored private var evicted = Set<UUID>()
    @ObservationIgnored private var appliedFilter: String?
    @ObservationIgnored private var appliedFind = ""
    var initialized = false
    @ObservationIgnored var streams = [Source: Task<Void, Never>]()
    @ObservationIgnored var flushing: Task<Void, Never>?
    @ObservationIgnored var filtering: Task<Void, Never>?
    @ObservationIgnored var queryTask: Task<Void, Never>?
    @ObservationIgnored var inbox = Inbox()
    var total: Int { history ? results.count : live.rows.count }
    var selected: LogEntry? {
        guard let selection else { return nil }
        return visible.first { $0.id == selection }
    }

    func select(_ work: Workload, pod selected: Pod? = nil, container name: String = "", binding: CloudBinding?) {
        config = binding
        if !initialized {
            history = work.desired == 0 && binding != nil
            initialized = true
        }
        if let selected {
            history = false
            previous = false
            choosePod(selected, container: name)
        }
    }
    func sources(_ w: Workload) -> [Source] {
        w.pods.filter { podID.isEmpty || $0.id == podID }.flatMap { item in
            item.containers.filter { container.isEmpty ? !$0.isInit : $0.name == container }.map {
                Source(uid: item.id, pod: item.name, container: $0.name, restarts: $0.restarts)
            }
        }
    }
    func replacement(in work: Workload) -> Pod? {
        guard !podID.isEmpty else { return nil }
        return work.pods.first { $0.name == pod && $0.id != podID }
    }
    func followableReplacement(in work: Workload) -> Pod? {
        guard let next = replacement(in: work),
            container.isEmpty || next.containers.contains(where: { $0.name == container })
        else { return nil }
        return next
    }
    func followReplacement(in work: Workload) {
        guard let next = followableReplacement(in: work) else { return }
        choosePod(next, container: container)
    }
    func sourceProblem(_ work: Workload, covered: Bool) -> String? {
        guard sources(work).isEmpty else { return nil }
        if !covered { return "Pod ownership unavailable. " + work.podAccessHint }
        if !podID.isEmpty && !work.pods.contains(where: { $0.id == podID }) {
            if replacement(in: work) != nil {
                if followableReplacement(in: work) == nil {
                    return pod + " was replaced without " + container + ". Choose another container to continue."
                }
                return pod + " was replaced. Choose its new instance to continue."
            }
            return "This Pod is no longer listed. Choose another Pod or search History."
        }
        if work.pods.isEmpty { return "No active Pods. Live logs require a retained Pod." }
        return "No matching containers. Choose another container or Pod."
    }
    func stopLive() {
        streams.values.forEach { $0.cancel() }
        streams = [:]
        flushing?.cancel()
        flushing = nil
        inbox = Inbox()
    }
    func stop() {
        stopLive()
        cancelSearch()
        filtering?.cancel()
        filtering = nil
        appliedFilter = nil
    }
    func clearSource() {
        stopLive()
        appliedFilter = nil
        errors = [:]
        replacementNotice = ""
        included = []
        streamCount = 0
        live = LogBuffer()
        tail = .following
        unseen = 0
        dropped = 0
        if !history {
            filtering?.cancel()
            filtering = nil
            scrollRequest = nil
            visible = []
            matches = []
            selection = nil
        }
    }
    func sync(_ w: Workload, space: Workspace) {
        if !initialized { select(w, binding: space.binding) }
        guard !history else {
            stopLive()
            refilter()
            return
        }
        if !podID.isEmpty && !w.pods.contains(where: { $0.id == podID }) { previous = false }
        let eligible = sources(w)
        let chosen = Array(eligible.prefix(Self.sourceLimit))
        // A watched restart changes what "Previous" denotes. Never merge its
        // new snapshot with the last instance or data queued by its streams.
        if previous || !podID.isEmpty, !included.isEmpty, included != chosen {
            clearSource()
        }
        // A watch can deliver deletion and recreation in separate updates.
        if w.kind == .statefulSet && podID.isEmpty,
            included.contains(where: { !chosen.contains($0) })
        {
            replacementNotice = "Live sources changed. Output may have gaps."
        }
        streamCount = eligible.count
        included = chosen
        for key in Array(streams.keys) where !chosen.contains(key) {
            streams.removeValue(forKey: key)?.cancel()
            errors[key] = nil
        }
        if space.demo {
            var snapshot = LogBuffer()
            for item in Demo.lines(w, previous: previous)
            where chosen.contains(where: { $0.pod == item.pod && $0.container == item.container }) {
                snapshot.append(item)
            }
            live = snapshot
            refilter()
            return
        }
        guard let api = space.api else { return }
        if flushing == nil {
            // A new tail includes a fresh snapshot. Avoid replaying an older snapshot twice.
            live = LogBuffer()
            dropped = 0
            errors = [:]
            tail = .following
            unseen = 0
            flushing = Task { [weak self, inbox] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(160))
                    guard let self, !Task.isCancelled else { break }
                    if let batch = await inbox.drain(), !Task.isCancelled {
                        self.receive(batch)
                    }
                }
            }
        }
        for source in chosen where streams[source] == nil {
            let path = API.path("pods", w.namespace) + "/" + source.pod
            let last = previous
            streams[source] = Task { [weak self, inbox] in
                var retry = false
                while !Task.isCancelled {
                    do {
                        var params = ["container": source.container, "timestamps": "true", "tailLines": "1000"]
                        if last { params["previous"] = "true" } else { params["follow"] = "true" }
                        if retry { params["tailLines"] = "0" }
                        guard try await api.get(path).uid == source.uid else {
                            throw Issue("Pod replaced. Refresh the selection.", code: 404)
                        }
                        try await api.stream(path + "/log", params) { line in
                            try Task.checkCancellation()
                            await inbox.push(.live(line, pod: source.pod, container: source.container, sourceUID: source.uid))
                        }
                        if last || Task.isCancelled { return }
                        self?.errors[source] = "Stream closed. Reconnecting with possible gaps."
                    } catch {
                        guard !Task.isCancelled else { return }
                        self?.errors[source] =
                            last
                            ? "Previous logs unavailable. " + error.localizedDescription : error.localizedDescription
                        if last || [401, 403, 404].contains((error as? Issue)?.code ?? 0) { return }
                    }
                    try? await Task.sleep(for: .seconds(4))
                    if !Task.isCancelled { self?.errors[source] = nil }
                    retry = true
                }
            }
        }
        refilter()
    }
    func receive(_ batch: LogBuffer) {
        dropped += batch.dropped
        var removed = Set<UUID>()
        var accepted = 0
        for row in batch.rows {
            if let uid = row.sourceUID, !included.contains(where: { $0.uid == uid && $0.container == row.container }) {
                continue
            }
            live.append(row) { removed.insert($0) }
            accepted += 1
        }
        guard accepted > 0 else { return }
        if tail != .following { unseen += accepted }
        guard tail != .paused else { return }
        // Never cancel an in-flight pass just because another batch arrived.
        // On a busy stream that could starve the display indefinitely.
        pendingCount += accepted
        evicted.formUnion(removed)
        if filtering == nil { refilter(incremental: true) }
    }

    func pause() {
        tail = .paused
        appliedFilter = nil
        filtering?.cancel()
        filtering = nil
    }
    func resume() {
        tail = .following
        unseen = 0
        refilter(jumpToEnd: true)
    }
    func filterChanged() {
        if !history && tail == .reading { resume() } else { refilter(jumpToEnd: true) }
    }
    func scrolled(start: CGFloat, end: CGFloat, distanceToBottom: CGFloat) {
        guard !history, tail != .paused else { return }
        if distanceToBottom <= 4 {
            tail = .following
            unseen = 0
        } else if end < start - 4 {
            tail = .reading
        }
    }
    func reveal(_ id: UUID) {
        if !history && tail == .following { tail = .reading }
        scrollRequest = ScrollRequest(row: id, anchor: .center)
    }

    func refilter(jumpToEnd: Bool = false, incremental: Bool = false) {
        filtering?.cancel()
        let query = filter
        let needle = find
        let isLive = !history
        let reuse = incremental && isLive && appliedFilter == query && appliedFind == needle
        appliedFilter = nil
        filtering = Task {
            var forceScroll = jumpToEnd
            var useDelta = reuse
            repeat {
                guard !Task.isCancelled else { return }
                let rows = isLive ? live.rows : results[...]
                let count = pendingCount
                let removed = evicted
                pendingCount = 0
                evicted = []
                let delta = useDelta && count < rows.count
                let result = await Self.process(
                    delta ? rows.suffix(count) : rows, live: isLive, query: query, needle: needle,
                    prior: delta ? visible : nil, removed: delta ? removed : [])
                guard !Task.isCancelled else { return }
                if let (filtered, hits) = result {
                    let previousLast = visible.last?.id
                    visible = filtered
                    matches = hits
                    if findIndex >= hits.count { findIndex = 0 }
                    if isLive, tail == .following, let last = filtered.last,
                        forceScroll || last.id != previousLast
                    {
                        scrollRequest = ScrollRequest(row: last.id, anchor: .bottom)
                    }
                }
                forceScroll = false
                useDelta = true
            } while isLive && pendingCount > 0 && tail != .paused
            if isLive && tail != .paused {
                appliedFilter = query
                appliedFind = needle
            }
            filtering = nil
        }
    }

    @concurrent nonisolated private static func process(
        _ rows: ArraySlice<LogEntry>, live: Bool, query: String, needle: String,
        prior: [LogEntry]?, removed: Set<UUID>
    ) async -> ([LogEntry], [UUID])? {
        var filtered = [LogEntry]()
        for row in rows {
            if Task.isCancelled { return ([], []) }
            if query.isEmpty || row.message.range(of: query, options: [.caseInsensitive, .literal]) != nil {
                filtered.append(row)
            }
        }
        // Per-pod snapshots overlap and may arrive several batches apart.
        // Stable ordering retains arrival order for equal Kubernetes timestamps.
        if live {
            filtered.sort { $0.timeKey < $1.timeKey }
            if let prior {
                // In the usual case neither a new match nor an eviction affects the visible list.
                if filtered.isEmpty && (removed.isEmpty || !prior.contains { removed.contains($0.id) }) {
                    return nil
                }
                var merged = [LogEntry]()
                merged.reserveCapacity(prior.count + filtered.count)
                var index = 0
                for item in prior where !removed.contains(item.id) {
                    while index < filtered.count, filtered[index].timeKey < item.timeKey {
                        merged.append(filtered[index])
                        index += 1
                    }
                    merged.append(item)
                }
                merged.append(contentsOf: filtered[index...])
                filtered = merged
            }
        }
        let hits: [UUID] =
            needle.isEmpty
            ? []
            : filtered.compactMap {
                $0.message.range(of: needle, options: [.caseInsensitive, .literal]) != nil ? $0.id : nil
            }
        return (filtered, hits)
    }
    var matchPosition: String {
        if let selection, let index = matches.firstIndex(of: selection) {
            return "\(index + 1) of \(matches.count)"
        }
        return matches.count == 1 ? "1 match" : "\(matches.count) matches"
    }

    func step(_ delta: Int) {
        guard !matches.isEmpty else { return }
        if let selection, let index = matches.firstIndex(of: selection) {
            findIndex = (index + delta + matches.count) % matches.count
        } else {
            findIndex = delta < 0 ? matches.count - 1 : 0
        }
        selection = matches[findIndex]
        reveal(matches[findIndex])
    }
    func labels(_ w: Workload) -> [String: String] {
        w.raw.spec.selector.matchLabels.fields.mapValues(\.text)
    }
    func unambiguous(_ w: Workload, space: Workspace) -> Bool {
        if w.kind == .statefulSet { return StatefulHistoryScope(w) != nil }
        let terms = labels(w)
        return !terms.isEmpty && w.raw.spec.selector.matchExpressions.list.isEmpty
            && !space.workloads.contains { other in
                other.id != w.id && other.namespace == w.namespace
                    && terms.allSatisfy {
                        other.raw.spec.template.metadata.labels[$0.key].text == $0.value
                            || labels(other)[$0.key] == $0.value
                    }
            }
    }
    func resetHistory() {
        cancelSearch()
        results = []
        submitted = nil
        next = ""
        notice = ""
        if history {
            filtering?.cancel()
            filtering = nil
            selection = nil
            inspected = nil
            visible = []
            matches = []
            scrollRequest = nil
        }
    }
    func cancelSearch() {
        queryTask?.cancel()
        queryTask = nil
        if searching { notice = "Search canceled. Results may be incomplete." }
        searching = false
    }
    var needsHistoryPod: Bool { scope == "Pod" && podID.isEmpty }
    func search(_ w: Workload, space: Workspace, older: Bool = false) {
        guard !needsHistoryPod else { return }
        if older && (next.isEmpty || submitted == nil) { return }
        guard let config else {
            showingConfig = true
            return
        }
        cancelSearch()
        do {
            if !older {
                resetHistory()
                let end = range == 0 ? to : Date()
                let labels = w.kind == .deployment && scope == "Labels" && unambiguous(w, space: space) ? labels(w) : [:]
                submitted = try HistoryQuery(
                    config, namespace: w.namespace, labels: labels, allowNamespace: scope == "Namespace",
                    pod: scope == "Pod" ? pod : "", container: container, phrase: phrase,
                    start: range == 0 ? from : end.addingTimeInterval(-60 * Double(range)), end: end,
                    stateful: scope == "Namespace" ? nil : StatefulHistoryScope(w))
            }
            guard let query = submitted else { return }
            notice = ""
            searching = true
            if space.demo {
                results = Demo.lines(w).reversed().filter {
                    (phrase.isEmpty || $0.message.localizedCaseInsensitiveContains(phrase))
                        && (container.isEmpty || $0.container == container) && (scope != "Pod" || pod == $0.pod)
                }
                searching = false
                refilter()
                return
            }
            queryTask = Task {
                defer { if !Task.isCancelled { searching = false } }
                do {
                    guard let context = space.active, space.logs === self else { throw CancellationError() }
                    let token = try await context.historyToken(config)
                    for _ in 0..<4 {
                        let (page, cursor) = try await query.page(token: next, accessToken: token)
                        try Task.checkCancellation()
                        results += page
                        next = cursor
                        if results.count > 20_000 || results.reduce(0, { $0 + $1.cost }) > 32 * 1024 * 1024 {
                            results.removeLast(page.count)
                            notice = "Result limit reached. Narrow the time range."
                            next = ""
                            break
                        }
                        if !page.isEmpty || next.isEmpty { break }
                    }
                    refilter()
                } catch { if !Task.isCancelled { notice = error.localizedDescription + " Results may be incomplete." } }
            }
        } catch { notice = error.localizedDescription }
    }
}
