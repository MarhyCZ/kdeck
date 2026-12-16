import Charts
import KdeckKit
import SwiftUI

extension Workspace {
    var monitoringBinding: CloudBinding? {
        if let binding { return binding }
        guard let context = active, let parts = context.gkeParts else { return nil }
        return CloudBinding(account: context.account, project: parts[1], location: parts[2], cluster: parts[3])
    }

    func metricsProvider(for binding: CloudBinding) throws -> any MetricsHistoryProvider {
        if demo { return SampleMetrics(pods: selectedWorkload?.pods.map(\.name) ?? []) }
        guard let context = active, binding == monitoringBinding else { throw CancellationError() }
        return CloudMonitoring(binding: binding) { try await context.historyToken(binding) }
    }
}

private enum Period: String, CaseIterable {
    case hour = "1h"
    case six = "6h"
    case day = "24h"
    case week = "7d"
    case month = "30d"
    case custom = "Custom"
    var seconds: Double {
        switch self {
        case .hour: 3600
        case .six: 21600
        case .day: 86400
        case .week: 604800
        case .month: 2_592_000
        case .custom: 0
        }
    }
}

private struct HistoryRequest: Equatable {
    let target: MetricsTarget
    let period: Period
    let start, end: Date
    let active: Bool
    let binding: CloudBinding?
    let epoch: UUID
    let reload: Int
}

/// Keep the selected range and the last request above lazy List rows.
@Observable final class MetricWindow {
    fileprivate var period = Period.hour
    fileprivate var start = Date.now.addingTimeInterval(-3600)
    fileprivate var end = Date.now
    var reload = 0
    fileprivate var last: HistoryRequest?
    fileprivate var fetched = Date.distantPast
}

struct WorkloadHistory: View {
    let space: Workspace
    let work: Workload
    var active = true
    @State var expanded = false
    @State private var result: MetricsHistory?
    @State private var source = ""
    @State private var window = MetricWindow()

    var body: some View {
        #if os(iOS)
            // Give the chart a full-width List row. A nested DisclosureGroup can
            // constrain the plot to the accessory's indented content column.
            Button {
                expanded.toggle()
            } label: {
                HStack {
                    Label("Usage history", systemImage: "chart.xyaxis.line").font(.headline)
                    Spacer()
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption.bold()).foregroundStyle(.secondary)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            if expanded { panel }
        #else
            DisclosureGroup(isExpanded: $expanded) {
                if expanded { panel.padding(.top, 8) }
            } label: {
                Label("Usage history", systemImage: "chart.xyaxis.line").font(.headline)
            }
        #endif
    }

    private var panel: some View {
        MetricHistoryView(
            space: space, target: MetricsTarget(work), active: active,
            result: $result, source: $source, window: window)
    }
}

private struct HistorySources: View {
    let nodes: Bool
    let names: [String]
    @Binding var source: String
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        #if os(iOS)
            NavigationStack {
                options
                    .navigationTitle(nodes ? "Choose a Node" : "Choose a Pod")
                    .navigationBarTitleDisplayMode(.inline)
                    .searchable(
                        text: $search, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: nodes ? "Find a node" : "Find a Pod"
                    )
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { dismiss() }
                        }
                    }
            }
        #else
            VStack(alignment: .leading, spacing: 8) {
                TextField(nodes ? "Find a node" : "Find a Pod", text: $search)
                    .textFieldStyle(.roundedBorder).padding([.horizontal, .top], 12)
                options
            }
            .frame(width: 420, height: 348)
            .onExitCommand { dismiss() }
        #endif
    }

    private var options: some View {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = term.isEmpty ? names : names.filter { $0.localizedCaseInsensitiveContains(term) }
        return List {
            option("", title: nodes ? "All nodes" : "All Pods")
            Section(nodes ? "Nodes in range" : "Pods in range") {
                if matches.isEmpty { ContentUnavailableView.search(text: term) }
                ForEach(matches, id: \.self) { name in option(name, title: name) }
            }
        }
    }

    private func option(_ name: String, title: String) -> some View {
        Button {
            source = name
            dismiss()
        } label: {
            HStack(spacing: 8) {
                Text(title).multilineTextAlignment(.leading).lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "checkmark").fontWeight(.semibold)
                    .foregroundStyle(.tint).opacity(source == name ? 1 : 0)
                    .accessibilityHidden(true)
            }
            #if os(iOS)
                .frame(minHeight: 44)
            #else
                .frame(minHeight: 24)
            #endif
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(source == name ? .isSelected : [])
    }
}

struct MetricHistoryView: View {
    let space: Workspace
    let target: MetricsTarget
    let active: Bool
    @Binding var result: MetricsHistory?
    @Binding var source: String
    @Bindable var window = MetricWindow()
    @State private var loading = false
    @State private var error = ""
    @State private var setup = false
    @State private var narrow = false
    @State private var chooseSource = false
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let request = HistoryRequest(
            target: target, period: window.period, start: window.start, end: window.end, active: active,
            binding: space.monitoringBinding, epoch: space.epoch, reload: window.reload)
        VStack(alignment: .leading, spacing: 12) {
            if let binding = request.binding {
                controls
                    #if os(macOS)
                        .gridProbe("historyControls", area: "historyPanel", edge: nil)
                    #endif
                if !source.isEmpty {
                    Text(source).font(.footnote).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("Selected source, " + source)
                }
                if window.period == .custom {
                    DatePicker("From", selection: $window.start, in: ...Date.now)
                    DatePicker("To", selection: $window.end, in: ...Date.now)
                }
                if !error.isEmpty {
                    Label(error, systemImage: "exclamationmark.triangle").fixedSize(horizontal: false, vertical: true)
                    Button("Retry") { window.reload += 1 }.buttonStyle(.borderless)
                } else if let result, result.query.target == target {
                    if !source.isEmpty && result.sources[source] == nil {
                        Text("No measurements for this source in the selected period.")
                        Button(target == .nodes ? "Show all nodes" : "Show all Pods") { source = "" }
                            .buttonStyle(.borderless)
                    } else if result.sources.isEmpty {
                        Text("No measurements in this range. Check system metrics collection or try another period.")
                    } else {
                        HistoryPlots(history: result, source: source, narrow: narrow)
                            .id(source)
                    }
                    ForEach(result.warnings, id: \.self) {
                        Label($0, systemImage: "exclamationmark.triangle").font(.callout)
                    }
                } else if !active {
                    Text("Waiting for a connection.")
                } else {
                    ProgressView("Loading history…").controlSize(.small)
                }
                if !space.demo {
                    monitoringDetails(binding)
                }
            } else {
                Label(
                    "History requires a metrics provider. Current readings come from Kubernetes.", systemImage: "clock"
                )
                .foregroundStyle(.secondary)
                #if os(macOS)
                    if space.active?.google == true {
                        Button("Connect Cloud Monitoring…") { setup = true }
                            .sheet(isPresented: $setup) {
                                LoggingSetup(space: space, logs: space.logs, monitoring: true)
                            }
                    }
                #endif
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        #if os(macOS)
            .gridArea("historyPanel", inset: 0)
        #endif
        .onGeometryChange(for: Bool.self) {
            $0.size.width < 560
        } action: {
            narrow = $0
        }
        .task(id: request) { await load(request) }
    }

    private func monitoringDetails(_ binding: CloudBinding) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 4) {
                Text(binding.cluster + " · " + binding.project + " · " + binding.location)
                Text(binding.account)
                Text(
                    "Memory includes reclaimable bytes. Kubernetes reports working set. Recent samples can take several minutes to arrive."
                )
            }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
        } label: {
            Label("Cloud Monitoring", systemImage: "cloud")
                #if os(iOS)
                    .frame(minHeight: 44)
                #endif
        }.font(.footnote).foregroundStyle(.secondary)
    }

    private var controls: some View {
        let stacked = type >= .xxLarge || (type >= .xLarge && window.period == .custom)
        let layout =
            stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            sourceButton
            if !stacked { Spacer(minLength: 0) }
            HStack(spacing: 8) {
                Menu {
                    Picker("Period", selection: $window.period) {
                        ForEach(Period.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.inline)
                } label: {
                    HStack(spacing: 4) {
                        Text(window.period.rawValue)
                        Image(systemName: "chevron.up.chevron.down").font(.caption.bold())
                    }.fixedSize()
                        #if os(iOS)
                            .frame(minWidth: 44, minHeight: 44)
                        #endif
                }.menuIndicator(.hidden).accessibilityLabel("History period").accessibilityValue(window.period.rawValue)
                    .help("Choose the history period")
                Button {
                    window.reload += 1
                } label: {
                    ZStack {
                        Image(systemName: "arrow.clockwise").opacity(loading ? 0 : 1)
                        if loading { ProgressView().controlSize(.small) }
                    }
                    #if os(iOS)
                        .frame(minWidth: 44, minHeight: 44)
                    #else
                        .frame(width: 24, height: 24)
                    #endif
                    .contentShape(Rectangle())
                }.disabled(loading || !active).help("Refresh usage history")
                    .accessibilityLabel(loading ? "Refreshing history" : "Refresh history")
            }.fixedSize(horizontal: true, vertical: false)
        }.buttonStyle(.borderless)
    }

    private var sourceButton: some View {
        let nodes = target == .nodes
        let all = nodes ? "All nodes" : "All Pods"
        let name = source.isEmpty ? all : source
        let short = name.count > 16 ? (nodes ? "Node " : "Pod ") + "…" + String(name.suffix(nodes ? 4 : 5)) : name
        let hasOptions = !source.isEmpty || !(result?.sources.isEmpty ?? true)
        return Button {
            chooseSource = true
        } label: {
            HStack(spacing: 4) {
                // A menu Picker's intrinsic selected value can render outside the proposed
                // frame on iOS. Only this bounded label participates in the toolbar.
                Text(short).lineLimit(1).truncationMode(.head)
                if hasOptions { Image(systemName: "chevron.up.chevron.down").font(.caption.bold()).fixedSize() }
            }
            #if os(iOS)
                .frame(minHeight: 44)
            #endif
            .contentShape(Rectangle())
        }
        .disabled(!hasOptions)
        .accessibilityLabel(nodes ? "Choose node" : "Choose Pod").accessibilityValue(name)
        .help(source.isEmpty ? "Choose a history source" : source)
        #if os(iOS)
            .sheet(isPresented: $chooseSource) { sourceOptions }
        #else
            .popover(isPresented: $chooseSource) { sourceOptions }
        #endif
    }

    private var sourceOptions: some View {
        HistorySources(nodes: target == .nodes, names: result?.sources.keys.sorted { $0.compare($1, options: .numeric) == .orderedAscending } ?? [], source: $source)
    }

    private func load(_ request: HistoryRequest) async {
        guard !Task.isCancelled else { return }
        error = ""
        loading = false
        if window.last == request, result != nil, Date.now.timeIntervalSince(window.fetched) < 60 { return }
        if let prior = result?.query {
            let changed =
                request.period == .custom
                ? prior.start != request.start || prior.end != request.end
                : prior.end.timeIntervalSince(prior.start) != request.period.seconds
            let switched = window.last.map { $0.binding != request.binding } ?? false
            if prior.target != request.target || changed || switched { result = nil }
        }
        guard request.active, let binding = request.binding else { return }
        loading = true
        defer { if !Task.isCancelled { loading = false } }
        do {
            if request.period == .custom { try await Task.sleep(for: .milliseconds(500)) }
            let finish =
                request.period == .custom
                ? request.end : Date(timeIntervalSince1970: floor(Date.now.timeIntervalSince1970 / 60) * 60)
            let begin = request.period == .custom ? request.start : finish.addingTimeInterval(-request.period.seconds)
            let query = try MetricsQuery(target: request.target, start: begin, end: finish)
            let provider = try space.metricsProvider(for: binding)
            let incoming = try await provider.history(query)
            try Task.checkCancellation()
            guard request.epoch == space.epoch, binding == space.monitoringBinding else { return }
            window.fetched = .now
            window.last = request
            result = incoming
        } catch {
            guard !Task.isCancelled, request.epoch == space.epoch else { return }
            result = nil
            self.error = error.localizedDescription
        }
    }
}

/// Keep scrubbing local to the plot pair. Preparing and sorting the six
/// series on each cursor movement makes long ranges visibly stutter.
private struct HistoryPlots: View {
    let history: MetricsHistory
    let source: String
    let narrow: Bool
    let usage: [Date]
    let points: [ResourceSeries: [PlotPoint]]
    @State private var inspected: Date?
    @Environment(\.dynamicTypeSize) private var type

    init(history: MetricsHistory, source: String, narrow: Bool) {
        self.history = history
        self.source = source
        self.narrow = narrow
        let series = source.isEmpty ? history.totals : history.sources[source] ?? [:]
        usage = Set(series[.cpu, default: [:]].keys).union(series[.memory, default: [:]].keys).sorted()
        points = series.reduce(into: [:]) { output, entry in
            let cpu = [.cpu, .cpuLimit, .cpuRequest].contains(entry.key)
            output[entry.key] = PlotPoint.points(
                entry.value, kind: entry.key, divisor: cpu ? 1 : 1_073_741_824, step: history.query.step)
        }
    }

    var body: some View {
        let query = history.query
        let target = query.target
        let markers = query.target.revisions.filter {
            guard let date = $0.created else { return false }
            return date >= query.start && date <= query.end
        }
        let columns =
            target == .nodes
            ? (history.sources.count == 1 ? "node" : "nodes") : (history.sources.count == 1 ? "Pod" : "Pods")
        let time = inspected ?? usage.last
        let cursor = Binding<Date?>(
            get: { inspected },
            set: { raw in
                guard let raw else {
                    inspected = nil
                    return
                }
                let nearest = usage.min { abs($0.timeIntervalSince(raw)) < abs($1.timeIntervalSince(raw)) }
                let snapped =
                    nearest.flatMap { abs($0.timeIntervalSince(raw)) <= Double(query.step) * 0.55 ? $0 : nil } ?? raw
                if inspected != snapped { inspected = snapped }
            })
        let labels =
            type >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        labels {
            if let time {
                Text(time.formatted(date: .abbreviated, time: .shortened)).monospacedDigit()
                    .accessibilityLabel((inspected == nil ? "Latest sample " : "Selected time ") + time.formatted())
            }
            if type < .xxLarge { Spacer(minLength: 0) }
            Text("Every \(query.step / 60) min")
        }.font(.caption).foregroundStyle(.secondary)
        if source.isEmpty, let time {
            let cpu = history.reporting[.cpu]?[time] ?? 0
            let memory = history.reporting[.memory]?[time] ?? 0
            let count = history.sources.count
            let text = cpu == memory ? "\(cpu) reporting at this time" : "CPU \(cpu) · Memory \(memory) reporting"
            Text("\(text) · \(count) \(columns) in period").font(.caption).foregroundStyle(.secondary)
                .accessibilityLabel(
                    "At selected time, \(cpu) reporting CPU, \(memory) reporting memory. \(count) \(columns) over this period."
                )
        }
        let layout = historyLayout
        layout {
            TrendChart(cpu: true, data: points, query: query, markers: markers, readingTime: time, inspected: cursor)
            TrendChart(cpu: false, data: points, query: query, markers: markers, readingTime: time, inspected: cursor)
        }
        .onChange(of: query) { inspected = nil }
        #if os(macOS)
            .gridProbe("historyPlots", area: "historyPanel")
        #endif
        if case .statefulSet = target {
            Text("History follows numbered Pod names, including replacements and removed replicas.")
                .font(.caption).foregroundStyle(.secondary)
        } else if target != .nodes {
            Text("Pod history covers retained ReplicaSets only.").font(.caption).foregroundStyle(.secondary)
            if !markers.isEmpty {
                Text(
                    "ReplicaSets created · "
                        + markers.compactMap { revision in
                            revision.created.map {
                                "r" + revision.number + " " + $0.formatted(date: .abbreviated, time: .shortened)
                            }
                        }.joined(separator: " · ")
                ).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var historyLayout: AnyLayout {
        #if os(macOS)
            narrow
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        #else
            AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
        #endif
    }

}

private struct PlotPoint: Identifiable {
    let time: Date
    let amount: Double
    let group: String
    let single: Bool
    var id: Date { time }

    static func points(_ series: MetricsHistory.Buckets, kind: ResourceSeries, divisor: Double, step: Int) -> [Self] {
        let dates = series.keys.sorted()
        var segment = 0
        let gap = Double(step) * 1.5
        return dates.enumerated().map { index, date in
            let first = index == 0 || date.timeIntervalSince(dates[index - 1]) > gap
            let last = index + 1 == dates.count || dates[index + 1].timeIntervalSince(date) > gap
            if first { segment += 1 }
            return Self(
                time: date, amount: series[date, default: 0] / divisor,
                group: kind.rawValue + String(segment), single: first && last)
        }
    }
}

private struct TrendChart: View {
    let cpu: Bool
    let data: [ResourceSeries: [PlotPoint]]
    let query: MetricsQuery
    let markers: [MetricsTarget.Revision]
    let readingTime: Date?
    @Binding var inspected: Date?

    var body: some View {
        let units = cpu ? "cores" : "GiB"
        let main: ResourceSeries = cpu ? .cpu : .memory
        let request: ResourceSeries = cpu ? .cpuRequest : .memoryRequest
        let limit: ResourceSeries = cpu ? .cpuLimit : .memoryLimit
        let tint: Color = cpu ? .blue : .teal
        let usage = data[main] ?? []
        let requested = data[request] ?? []
        let limits = data[limit] ?? []
        let nearest = sample(usage)
        VStack(alignment: .leading, spacing: 8) {
            let name = Label(cpu ? "CPU" : "Memory", systemImage: cpu ? "cpu" : "memorychip").font(.headline)
            let value = Text(reading(nearest) + " " + units).font(.headline).monospacedDigit()
            ViewThatFits(in: .horizontal) {
                HStack {
                    name.fixedSize()
                    Spacer()
                    value.fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    name
                    value
                }
            }
            if usage.isEmpty {
                Text("No usage samples").foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 140)
            } else {
                Chart {
                    ForEach(markers, id: \.name) { marker in
                        if let time = marker.created {
                            RuleMark(x: .value("ReplicaSet created", time))
                                .foregroundStyle(.secondary.opacity(0.55)).lineStyle(StrokeStyle(dash: [2, 4]))
                                .accessibilityLabel("Revision " + marker.number)
                        }
                    }
                    line(requested, "Request", .secondary, StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    line(limits, "Limit", .orange, StrokeStyle(lineWidth: 1, dash: [8, 4]))
                    line(usage, "Usage", tint, StrokeStyle(lineWidth: 2))
                    if let inspected {
                        RuleMark(x: .value("Time", inspected)).foregroundStyle(.secondary)
                        if let nearest {
                            PointMark(x: .value("Time", nearest.time), y: .value("Usage", nearest.amount))
                                .foregroundStyle(tint)
                        }
                    }
                }
                .chartXScale(domain: query.start...query.end)
                .chartYScale(domain: .automatic(includesZero: true))
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
                .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) }
                .frame(height: 148)
                .accessibilityLabel((cpu ? "CPU in " : "Memory in ") + units)
                #if os(iOS)
                    .chartXSelection(value: $inspected)
                #else
                    .chartOverlay { proxy in
                        GeometryReader { geo in
                            Rectangle().fill(.clear).contentShape(Rectangle()).onContinuousHover { phase in
                                if case .active(let point) = phase, let plot = proxy.plotFrame,
                                    geo[plot].contains(point)
                                {
                                    inspected = proxy.value(atX: point.x - geo[plot].minX, as: Date.self)
                                } else {
                                    inspected = nil
                                }
                            }
                        }
                    }
                #endif
                if !requested.isEmpty || !limits.isEmpty {
                    HStack(spacing: 12) {
                        if !requested.isEmpty {
                            Text("Request " + reading(sample(requested))).foregroundStyle(.secondary)
                        }
                        if !limits.isEmpty {
                            Label("Limit " + reading(sample(limits)), systemImage: "minus").foregroundStyle(.orange)
                        }
                    }.font(.caption).monospacedDigit()
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sample(_ points: [PlotPoint]) -> PlotPoint? {
        guard let inspected = readingTime else { return nil }
        let nearest = points.min {
            abs($0.time.timeIntervalSince(inspected)) < abs($1.time.timeIntervalSince(inspected))
        }
        guard let nearest, abs(nearest.time.timeIntervalSince(inspected)) <= Double(query.step) * 0.55 else {
            return nil
        }
        return nearest
    }

    private func reading(_ value: PlotPoint?) -> String {
        guard let value else { return "—" }
        if value.amount > 0 && value.amount < 0.001 { return "<" + 0.001.formatted() }
        return value.amount.formatted(.number.precision(.fractionLength(0...(value.amount < 1 ? 3 : 2))))
    }

    @ChartContentBuilder private func line(
        _ values: [PlotPoint], _ label: String, _ color: Color, _ style: StrokeStyle
    ) -> some ChartContent {
        ForEach(values) { point in
            if point.single {
                PointMark(x: .value("Time", point.time), y: .value(label, point.amount)).foregroundStyle(color)
            } else {
                LineMark(
                    x: .value("Time", point.time), y: .value(label, point.amount), series: .value("Series", point.group)
                )
                .foregroundStyle(color).lineStyle(style)
            }
        }
    }
}

nonisolated struct SampleMetrics: MetricsHistoryProvider {
    let pods: [String]
    static let names = ["pool-a-1", "pool-a-2", "pool-a-3", "pool-a-4", "pool-b-1", "pool-b-2"]

    func history(_ query: MetricsQuery) async throws -> MetricsHistory {
        let nodes = query.target == .nodes
        let names: [String]
        if case .statefulSet(let set) = query.target {
            names = pods.isEmpty ? [set.name + "-0"] : pods
        } else {
            names = nodes ? Self.names : (pods.isEmpty ? ["previous-worker"] : pods)
        }
        var sources = [String: MetricsHistory.Series]()
        for (index, name) in names.enumerated() {
            var values = MetricsHistory.Series()
            let n = Int(query.end.timeIntervalSince(query.start)) / query.step
            for i in 0..<n {
                let t = query.end.addingTimeInterval(-Double(i * query.step))
                let x = Double(i)
                let shift = Double(index)
                let peak = exp(-pow((x / Double(n) - 0.36) * 16, 2))
                let cpu = 0.32 + 0.1 * sin(0.32 * x + shift) + 0.04 * cos(1.7 * x) + peak * 0.32
                let memory = 0.54 + 0.11 * cos(0.14 * x + shift * 0.5) + peak * 0.18
                values[.cpu, default: [:]][t] = cpu * (nodes ? 4 : 0.5)
                values[.memory, default: [:]][t] = memory * (nodes ? 8_589_934_592 : 536_870_912)
                if !nodes {
                    values[.cpuRequest, default: [:]][t] = 0.25
                    values[.cpuLimit, default: [:]][t] = 0.5
                    values[.memoryRequest, default: [:]][t] = 268_435_456
                    values[.memoryLimit, default: [:]][t] = 536_870_912
                }
            }
            sources[name] = values
        }
        return MetricsHistory(query: query, sources: sources)
    }
}
