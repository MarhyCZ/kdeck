import Charts
import KdeckKit
import SwiftUI

struct Health: View {
    let space: Workspace
    let work: Workload
    @State private var details = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                HStack(alignment: .top, spacing: Space.lg) {
                    rollout
                    pods
                }.fixedSize(horizontal: false, vertical: true).gridProbe("condition", area: "health")
                ResourceUse(space: space, work: work).gridProbe("resources", area: "health")
                WorkloadHistory(space: space, work: work).id(work.id)
                    .gridProbe("history", area: "health")
                DisclosureGroup(isExpanded: $details) {
                    Grid(alignment: .leading, horizontalSpacing: Space.xxl, verticalSpacing: Space.md) {
                        InfoRow("Image", work.images)
                        InfoRow("Strategy", work.raw.spec.strategy.type.text)
                        InfoRow("Revision", work.raw.revision)
                        InfoRow("Created", readableTime(work.raw.metadata.creationTimestamp.text))
                        InfoRow("UID", work.id)
                    }.textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, Space.md)
                } label: {
                    Text("Deployment details").font(.headline)
                }
                .gridProbe("metadata", area: "health")
            }.padding(Space.margin).gridArea("health")
        }
    }

    private var rollout: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack {
                Label("Rollout", systemImage: "arrow.triangle.2.circlepath").font(.headline)
                Spacer()
                Button("Show Rollouts") { space.switchPage(.rollouts) }.buttonStyle(.link)
            }
            Text(work.reason).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Space.lg) {
                figure("Updated", work.raw.status.updatedReplicas.int)
                figure("Available", work.raw.status.availableReplicas.int)
                figure("Desired", work.desired)
            }
        }.healthPanel()
    }

    private func figure(_ title: String, _ count: Int) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text("\(count)").monospacedDigit().font(.title2.weight(.semibold))
            Text(title).font(.callout).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }

    private var pods: some View {
        let affected = work.pods.filter { !$0.ready }
        let covered = space.coverage(in: work.namespace)
        return VStack(alignment: .leading, spacing: Space.md) {
            HStack {
                Label("Pods", systemImage: "cube").font(.headline)
                Spacer()
                Button("Show Pods") { space.open(work, tab: .pods) }.buttonStyle(.link)
                Button("Show Logs") { space.open(work, tab: .logs) }.buttonStyle(.link)
            }
            if !covered {
                Text("Pod status unavailable. Check access to Pods and ReplicaSets.").foregroundStyle(.secondary)
            } else if work.pods.isEmpty {
                Text(work.desired == 0 ? "Scaled to zero replicas." : "Waiting for Pods.").foregroundStyle(.secondary)
            } else {
                HStack {
                    Label(
                        affected.isEmpty ? "All Pods are ready" : "\(affected.count) unready",
                        systemImage: affected.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                    )
                    .foregroundStyle(affected.isEmpty ? Color.green : .orange)
                    Spacer()
                    Text(work.restarts == 1 ? "1 restart" : "\(work.restarts) restarts")
                        .monospacedDigit().foregroundStyle(.secondary)
                }
                ProgressView(value: Double(work.pods.count - affected.count), total: Double(work.pods.count))
                    .progressViewStyle(.linear).tint(.green)
                    .accessibilityLabel("Ready Pods")
                if let p = affected.first {
                    Button {
                        space.open(work, tab: .pods, pod: p)
                    } label: {
                        HStack(spacing: Space.sm) {
                            Text(p.name).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 0)
                            Text(p.reason).foregroundStyle(.secondary).lineLimit(1)
                            Image(systemName: "chevron.right").font(.caption)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).pointerStyle(.link).help("Inspect " + p.name)
                } else {
                    Text("\(work.pods.count) of \(work.pods.count) ready").foregroundStyle(.secondary)
                }
            }
        }.healthPanel()
    }
}

extension View {
    fileprivate func healthPanel() -> some View {
        self.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(Space.lg)
            .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.quaternary) }
    }
}

func readableTime(_ timestamp: String) -> String {
    guard let date = try? Date(timestamp, strategy: .iso8601) else { return timestamp }
    return date.formatted(date: .abbreviated, time: .standard)
}

private struct ResourceUse: View {
    let space: Workspace
    let work: Workload
    @State private var usage: Usage?
    @State private var notice = "Checking resource metrics…"
    @State private var hovered: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack {
                Text("Resource use").foregroundStyle(.primary).font(.title3.weight(.semibold))
                Spacer()
                if let usage, usage.count > 0 {
                    Text(work.pods.count == 1 ? "1 Pod" : "\(usage.count) of \(work.pods.count) Pods").monospacedDigit()
                    if !usage.time.isEmpty { Text("·  " + readableTime(usage.time)).help(usage.time) }
                }
            }.foregroundStyle(.secondary).lineLimit(1)
            if let usage, usage.count > 0 {
                HStack(spacing: Space.lg) {
                    PodChart(
                        title: "CPU", symbol: "cpu", unit: "m", tint: .blue, samples: usage.samples,
                        hovered: $hovered, value: { $0.cores * 1000 })
                    PodChart(
                        title: "Memory", symbol: "memorychip", unit: "MiB", tint: .teal, samples: usage.samples,
                        hovered: $hovered, value: { $0.bytes / 1_048_576 })
                }
            } else {
                Label(notice, systemImage: "chart.bar").foregroundStyle(.secondary).healthPanel()
            }
        }
        .task(id: work.pods.map(\.id)) {
            usage = nil
            hovered = nil
            guard !work.pods.isEmpty else {
                notice =
                    space.coverage(in: work.namespace) ? "No active Pods to measure." : "Pod ownership unavailable."
                return
            }
            notice = "Checking resource metrics…"
            if space.demo {
                usage = Self.sample(work.pods)
                return
            }
            guard let api = space.api else { return }
            while !Task.isCancelled {
                do {
                    let result = try await Self.fetch(api, work: work)
                    try Task.checkCancellation()
                    usage = result
                    notice = "No current samples for these Pods."
                } catch {
                    guard !Task.isCancelled else { return }
                    usage = nil
                    notice = "Metrics unavailable. " + error.localizedDescription
                }
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    @concurrent nonisolated static func fetch(_ api: API, work: Workload) async throws -> Usage {
        let result = try await api.list(API.path("metrics", work.namespace))
        try Task.checkCancellation()
        return Usage(result.0, pods: work.pods)
    }

    private static func sample(_ pods: [Pod]) -> Usage {
        let rows: [JSON] = pods.enumerated().map { index, pod in
            let values: JSON = .object([
                "cpu": .string("\(36 + (index * 67) % 120)m"),
                "memory": .string("\(96 + (index * 41) % 90)Mi"),
            ])
            return .object([
                "metadata": .object(["name": .string(pod.name)]),
                "containers": .array([.object(["usage": values])]),
            ])
        }
        return Usage(rows, pods: pods)
    }
}

private struct PodChart: View {
    let title: String, symbol: String, unit: String
    let tint: Color
    let samples: [Usage.Sample]
    @Binding var hovered: String?
    let value: (Usage.Sample) -> Double

    var body: some View {
        let selected = samples.first { $0.id == hovered }
        let total = samples.reduce(0.0) { $0 + value($1) }
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(alignment: .firstTextBaseline) {
                Label(title, systemImage: symbol).font(.headline)
                Spacer()
                Text(formatted(selected.map(value) ?? total)).font(.title3.weight(.semibold)).monospacedDigit()
            }
            Chart(samples) { pod in
                BarMark(x: .value("Pod", pod.id), y: .value(unit, value(pod)), width: .ratio(0.68))
                    .cornerRadius(4)
                    .foregroundStyle(tint.gradient)
                    .opacity(selected == nil || selected?.id == pod.id ? 1 : 0.35)
                    .accessibilityLabel(pod.id).accessibilityValue(formatted(value(pod)))
            }
            .chartXAxis(.hidden)
            .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) }
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                        if case .active(let point) = phase, let plot = proxy.plotFrame,
                            geometry[plot].contains(point)
                        {
                            hovered = proxy.value(atX: point.x - geometry[plot].minX, as: String.self)
                        } else {
                            hovered = nil
                        }
                    }
                }
            }
            .frame(height: 100)
            Text(
                selected?.id
                    ?? (samples.count == 1 ? samples[0].id : "Total across \(samples.count) Pods · One bar per Pod")
            )
            .lineLimit(1).truncationMode(.middle).font(.callout).foregroundStyle(.secondary)
            .help(selected?.id ?? "Hover over a bar to compare CPU and memory for that Pod")
        }.healthPanel()
    }
    private func formatted(_ amount: Double) -> String {
        amount.formatted(.number.precision(.fractionLength(0...1))) + " " + unit
    }
}
