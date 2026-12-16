import KdeckKit
import SwiftUI

struct NodesView: View {
    let space: Workspace
    var active = true
    @State private var live: NodeSnapshot?
    @State private var history: MetricsHistory?
    @State private var window = MetricWindow()
    @State private var source = ""
    @State private var retry = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 12) {
                        ViewThatFits(in: .horizontal) {
                            HStack {
                                Label("Cluster usage", systemImage: "server.rack").font(.headline).fixedSize()
                                Spacer()
                                timestamp.fixedSize()
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Label("Cluster usage", systemImage: "server.rack").font(.headline)
                                timestamp
                            }
                        }
                        #if os(iOS)
                            Text((space.active?.displayName ?? space.connectionName) + " · All namespaces")
                                .font(.subheadline).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        #endif
                        if let live {
                            summary(live)
                        } else if active {
                            ProgressView("Loading nodes…")
                        } else {
                            Text("Waiting for a connection.")
                        }
                    }.id("summary")
                        #if os(macOS)
                            .gridProbe("currentNodes", area: "nodes")
                        #endif
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Usage history").font(.headline)
                        MetricHistoryView(
                            space: space, target: .nodes, active: active, result: $history, source: $source,
                            window: window)
                    }.nodePanel().id("history")
                        #if os(macOS)
                            .gridProbe("nodeHistory", area: "nodes")
                        #endif
                    if let live {
                        inventory(live.nodes, reader: reader)
                    }
                }.padding(20)
                    #if os(macOS)
                        .gridArea("nodes")
                    #endif
            }
        }
        #if os(iOS)
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Nodes").navigationBarTitleDisplayMode(.inline)
            .refreshable {
                retry += 1
                window.reload += 1
            }
        #endif
        .task(id: Poll(epoch: space.epoch, active: active, retry: retry)) {
            guard active else { return }
            if space.demo {
                live = SampleMetrics.snapshot
                return
            }
            guard let api = space.api else { return }
            while !Task.isCancelled {
                guard let reading = try? await NodeSnapshot.read(from: api), !Task.isCancelled else { return }
                live = reading
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    @ViewBuilder private var timestamp: some View {
        if let live {
            let time = live.nodes.compactMap(\.sample).max()
            let status = time == nil ? "Checked " : "Sample "
            Text(
                space.demo ? "Sample data" : status + (time ?? live.fetched).formatted(date: .omitted, time: .standard)
            )
            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }
    }

    private struct Poll: Equatable {
        let epoch: UUID
        let active: Bool
        let retry: Int
    }

    @ViewBuilder private func summary(_ snapshot: NodeSnapshot) -> some View {
        let nodes = snapshot.nodes
        let reporting = nodes.filter { $0.cpu != nil && $0.memory != nil }
        if !nodes.isEmpty {
            let layout = summaryLayout
            layout {
                NodeGauge(nodes: nodes, cpu: true).nodePanel()
                NodeGauge(nodes: nodes, cpu: false).nodePanel()
            }
            let ready = nodes.filter { $0.status == "Ready" }.count
            let count =
                nodes.contains { $0.status == "Unknown" } ? "\(nodes.count) nodes" : "\(ready) of \(nodes.count) ready"
            let time = nodes.compactMap(\.sample).min()
            Text(count + " · \(reporting.count) reporting now")
                .font(.subheadline).foregroundStyle(.secondary)
            if let time, time.timeIntervalSinceNow < -180 {
                Label(
                    "Oldest sample " + time.formatted(date: .abbreviated, time: .shortened),
                    systemImage: "clock.badge.exclamationmark"
                )
                .foregroundStyle(.orange).font(.callout)
            }
        } else if snapshot.warnings.isEmpty {
            Text("No nodes reported by this cluster.")
        }
        if !snapshot.warnings.isEmpty {
            ForEach(snapshot.warnings, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").font(.callout) }
            Button("Retry node readings") { retry += 1 }
        }
    }

    private var summaryLayout: AnyLayout {
        #if os(macOS)
            AnyLayout(HStackLayout(spacing: 16))
        #else
            AnyLayout(VStackLayout(spacing: 8))
        #endif
    }

    @ViewBuilder private func inventory(_ nodes: [NodeResource], reader: ScrollViewProxy) -> some View {
        let groups = Dictionary(grouping: nodes, by: \.pool)
        ForEach(groups.keys.sorted(), id: \.self) { pool in
            let records = groups[pool] ?? []
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(pool.isEmpty ? "Nodes" : pool).font(.headline)
                    Spacer(minLength: 0)
                    Text(records.count == 1 ? "1 node" : "\(records.count) nodes")
                        .font(.subheadline).foregroundStyle(.secondary).fixedSize()
                }.accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                LazyVStack(spacing: 0) {
                    ForEach(records) { node in
                        if node.id != records.first?.id { Divider() }
                        let series = history?.sources[node.id]
                        let row = NodeRow(
                            node: node, series: series, query: history?.query, selected: source == node.id)
                        if series != nil {
                            Button {
                                source = node.id
                                withAnimation(reduceMotion ? nil : .default) {
                                    reader.scrollTo("history", anchor: .top)
                                }
                            } label: {
                                row
                            }
                            .buttonStyle(.plain).help("Show history for " + node.id).accessibilityHint(
                                "Show node history")
                        } else {
                            row
                        }
                    }
                }.nodePanel()
            }
        }
    }
}

private struct NodeRow: View {
    let node: NodeResource
    let series: MetricsHistory.Series?
    let query: MetricsQuery?
    let selected: Bool

    var body: some View {
        let layout = rowLayout
        layout {
            VStack(alignment: .leading, spacing: 4) {
                Text(node.id).fontWeight(.medium).lineLimit(2).truncationMode(.middle).help(node.id)
                HStack {
                    Label(
                        node.status,
                        systemImage: node.status == "Ready" ? "checkmark.circle" : "exclamationmark.triangle"
                    )
                    .foregroundStyle(node.status == "Ready" ? Color.green : Color.orange)
                    if let sample = node.sample { Text(sample, style: .time).foregroundStyle(.secondary) }
                    if series != nil {
                        Label(
                            selected ? "Selected" : "History", systemImage: selected ? "checkmark" : "chart.xyaxis.line"
                        )
                        .foregroundStyle(.tint)
                    }
                }.font(.caption)
            }.frame(maxWidth: .infinity, alignment: .leading)
            NodeGauge(nodes: [node], cpu: true, compact: true, series: series?[.cpu], query: query)
            NodeGauge(nodes: [node], cpu: false, compact: true, series: series?[.memory], query: query)
        }.padding(.vertical, 12).contentShape(Rectangle())
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 12).fill(Color.accentColor.opacity(0.1))
                        .padding(.horizontal, -8).padding(.vertical, 4)
                }
            }
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
    private var rowLayout: AnyLayout {
        #if os(macOS)
            AnyLayout(HStackLayout(spacing: 20))
        #else
            AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        #endif
    }
}

private struct NodeGauge: View {
    let nodes: [NodeResource]
    let cpu: Bool
    var compact = false
    var series: MetricsHistory.Buckets?
    var query: MetricsQuery?
    var body: some View {
        let values = nodes.compactMap { node -> (Double, Double?)? in
            guard let value = cpu ? node.cpu : node.memory else { return nil }
            return (value, cpu ? node.capacityCPU : node.capacityMemory)
        }
        let capacity = values.compactMap(\.1)
        let total = capacity.reduce(0, +)
        let amount = values.map(\.0).reduce(0, +)
        let fraction = !values.isEmpty && values.count == capacity.count && total > 0 ? amount / total : nil
        let tint: Color = cpu ? .blue : .teal
        let label = cpu ? "CPU" : (compact ? "Memory" : "Memory · working set")
        let usage =
            values.isEmpty
            ? "—" : formatted(amount) + (fraction == nil ? "" : " / " + formatted(total)) + (cpu ? " cores" : " GiB")
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(label).font(compact ? .caption : .headline)
                    Spacer(minLength: 4)
                    if let fraction {
                        Text(fraction.formatted(.percent.precision(.fractionLength(0)))).font(
                            compact ? .callout : .title3.bold())
                    }
                }
                if let fraction {
                    ProgressView(value: min(1, fraction)).tint(tint).accessibilityHidden(true)
                }
                Text(usage).font(compact ? .caption : .callout).foregroundStyle(.secondary)
                if !compact && values.count < nodes.count {
                    Text("\(values.count) of \(nodes.count) nodes measured").font(.caption).foregroundStyle(.secondary)
                }
            }.monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
            if let series, let query, let peak = series.values.max(), peak > 0 {
                Canvas { context, size in
                    var path = Path()
                    var last = Date.distantPast
                    for date in series.keys.sorted() {
                        let x = date.timeIntervalSince(query.start) / query.end.timeIntervalSince(query.start)
                        let y = 1 - series[date, default: 0] / peak
                        let p = CGPoint(x: size.width * x, y: size.height * y)
                        if date.timeIntervalSince(last) > Double(query.step) * 1.5 {
                            path.move(to: p)
                        } else {
                            path.addLine(to: p)
                        }
                        last = date
                    }
                    context.stroke(path, with: .color(tint), lineWidth: 1)
                }.frame(width: 64, height: 28).accessibilityHidden(true)
            }
        }.accessibilityElement(children: .combine)
    }

    private func formatted(_ amount: Double) -> String {
        (cpu ? amount : amount / 1_073_741_824).formatted(.number.precision(.fractionLength(0...2)))
    }
}

extension View {
    fileprivate func nodePanel() -> some View {
        self.padding(16)
            #if os(macOS)
                .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.quaternary) }
            #else
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
            #endif
    }
}

extension SampleMetrics {
    static var snapshot: NodeSnapshot {
        var nodes = [JSON]()
        var metrics = [JSON]()
        for (index, name) in names.enumerated() {
            let meta = JSON.object([
                "name": .string(name),
                "labels": .object(["cloud.google.com/gke-nodepool": .string(String(name.prefix(6)))]),
            ])
            let ready: JSON = .object(["type": .string("Ready"), "status": .string(index == 5 ? "False" : "True")])
            nodes.append(
                .object([
                    "metadata": meta,
                    "status": .object([
                        "conditions": .array([ready]),
                        "capacity": .object(["cpu": .string("4"), "memory": .string("8Gi")]),
                    ]),
                ]))
            if index < 5 {
                metrics.append(
                    .object([
                        "metadata": meta, "timestamp": .string(Date.now.ISO8601Format()),
                        "usage": .object([
                            "cpu": .string("\(900+index*400)m"), "memory": .string("\(3100+index*480)Mi"),
                        ]),
                    ]))
            }
        }
        return NodeSnapshot(inventory: nodes, metrics: metrics)
    }
}
