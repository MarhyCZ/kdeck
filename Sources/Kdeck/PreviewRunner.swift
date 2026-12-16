import KdeckKit
import SwiftUI

enum PreviewRunner {
    static func render(_ folder: String) async {
        let dir = URL(fileURLWithPath: folder)
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for dark in [false, true] {
            let space = Workspace()
            space.showDemo()
            let checkout = space.workloads[0]
            func snap<V: View>(_ label: String, _ view: V, _ width: Int = 1240, _ height: Int = 760) async {
                let bounds = NSRect(x: 0, y: 0, width: width, height: height)
                let window = NSWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: true)
                let box = NSHostingView(
                    rootView: view.frame(width: CGFloat(width), height: CGFloat(height)).background(.background)
                        .environment(\.colorScheme, dark ? .dark : .light))
                box.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                window.contentView = box
                window.appearance = box.appearance
                box.frame = bounds
                box.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(160))
                box.layoutSubtreeIfNeeded()
                guard let rep = box.bitmapImageRepForCachingDisplay(in: box.bounds) else {
                    fatalError("Snapshot unavailable")
                }
                box.cacheDisplay(in: box.bounds, to: rep)
                let file = dir.appending(path: label + "-" + (dark ? "dark" : "light") + ".png")
                try! rep.representation(using: .png, properties: [:])!.write(to: file)
                GridProbes.shared.write(to: file.deletingPathExtension().path + "-layout.json", window: bounds.size)
                print(file.path)
                window.contentView = nil
            }
            func frame(_ name: String, width: Int = 1240) async {
                await snap(
                    name,
                    HStack(spacing: 0) {
                        ConnectionsSidebar(space: space, preview: true).frame(width: 232).background(
                            .quaternary.opacity(0.3))
                        Divider()
                        VStack(spacing: 0) {
                            HStack {
                                Text(
                                    space.showingNodes ? "Nodes" : space.detailID == nil
                                        ? "Workloads" : "Workloads  /  " + (space.selectedWorkload?.name ?? "")
                                ).font(.title3.bold())
                                Spacer()
                                if space.detailID != nil { WorkloadTabs(space: space, compact: width < 1220) }
                                Spacer()
                                if space.showingNodes { Label(space.connectionName,systemImage:"server.rack") }
                                else { ScopeBar(space: space, compact: width < 1220 && space.detailID != nil) }
                            }.padding(16)
                            Divider()
                            WorkspaceContent(space: space)
                        }
                    }, width)
            }
            await frame("overview")
            space.kindFilter = .statefulSet
            await frame("stateful-filter", width: 1000)
            let ledger = space.workloads.first { $0.name == "ledger" }!
            let cache = space.workloads.first { $0.name == "cache" }!
            let archive = space.workloads.first { $0.name == "archive" }!
            for page in [Page.health, .pods, .logs, .events] {
                space.open(ledger, tab: page, pod: page == .pods ? ledger.pods.last : nil)
                await frame("stateful-" + page.rawValue, width: 1000)
            }
            await snap("stateful-history", WorkloadHistory(space: space, work: ledger, expanded: true).padding(20), 920, 464)
            space.open(cache, tab: .rollouts)
            await frame("stateful-rollouts", width: 1000)
            space.open(archive, tab: .logs)
            space.logs.search(archive, space: space)
            await space.logs.filtering?.value
            await frame("stateful-logs-history", width: 1000)
            // Exercise the shared revision view at a phone-sized width with real wrapping.
            let longName = "payments-europe-west-production-postgresql-standby"
            let record = try! JSON.parse(Data(cache.raw.pretty.replacingOccurrences(of: "cache", with: longName).utf8))
            let limited = Workspace()
            limited.api = try! API(server: URL(string: "https://preview.invalid")!, mock: { _ in
                throw Issue("Permission denied", code: 403)
            })
            limited.switchScope(NamespaceScope(["orders"])!)
            limited.workloads = Workload.join([], [], [], statefulSets: [record])
            for kind in ["statefulsets", "deployments", "pods", "replicasets"] {
                var state = CollectionState(kind == "statefulsets" ? [record] : [], version: "1")
                if kind == "deployments" || kind == "pods" {
                    state.stale = true
                    state.warning = "Permission denied"
                }
                limited.collections[.init(namespace: "orders", kind: kind)] = state
            }
            await snap("stateful-partial", WorkspaceContent(space: limited), 760, 528)
            limited.open(limited.workloads[0], tab: .pods)
            await snap("stateful-pods-denied", WorkspaceContent(space: limited), 760, 528)
            limited.switchPage(.rollouts)
            await snap(
                "stateful-revisions-narrow",
                StatefulRollouts(space: limited, work: limited.workloads[0]) { _ in }
                    .gridProbe("revisions", area: "compactRollout").padding(Space.margin)
                    .gridArea("compactRollout"), 320, 620)
            space.showDemo()
            space.showingNodes = true
            await frame("nodes")
            await frame("nodes-narrow", width: 1000)
            space.back()
            await snap("usage-history", WorkloadHistory(space: space, work: checkout, expanded: true).padding(20), 920, 440)
            await snap("usage-stacked", WorkloadHistory(space: space, work: checkout, expanded: true).padding(20), 360, 708)
            // Exercise a selected identifier longer than the entire header at phone width.
            let finish = Date()
            let provider = SampleMetrics(pods: [])
            for (target, title, name) in [
                (MetricsTarget.nodes, "node", "gke-production-europe-browser-workers-c4-5e9ea521-ds4d"),
                (MetricsTarget(checkout), "pod", "checkout-international-invoice-processor-798db7b55c-q4xt2"),
            ] {
                let query = try! MetricsQuery(target: target, start: finish.addingTimeInterval(-3600), end: finish)
                let sample = try! await provider.history(query)
                let series = sample.sources[SampleMetrics.names[0]] ?? sample.sources["previous-worker"] ?? [:]
                let selected = MetricsHistory(query: query, sources: [name: series])
                await snap(
                    "selected-\(title)",
                    MetricHistoryView(
                        space: space, target: target, active: false, result: .constant(selected), source: .constant(name)
                    ).padding(16), 320, target == .nodes ? 544 : 680)
            }
            for page in Page.allCases {
                space.open(checkout, tab: page, pod: page == .pods ? checkout.pods.last : nil)
                if page == .logs {
                    space.logs.sync(checkout, space: space)
                    try? await Task.sleep(for: .milliseconds(100))
                }
                await frame(page.rawValue)
                if page == .health { await frame("narrow", width: 1000) }
                if page == .logs { await frame("narrow-live", width: 1000) }
                if page == .events { await frame("narrow-events", width: 1000) }
            }
            let busy = Demo.logWorkload(count: 12)
            space.workloads[0] = busy
            space.open(busy, tab: .logs)
            await frame("partial-live", width: 1000)
            space.workloads[0] = checkout
            space.logs.history = true
            space.logs.scope = "Pod"
            await frame("choose-history-pod", width: 1000)
            let worker = space.workloads[2]
            space.open(worker, tab: .logs)
            space.logs.phrase = "Invoice retry"
            space.logs.search(worker, space: space)
            try? await Task.sleep(for: .milliseconds(100))
            await frame("history")
            await frame("narrow-history", width: 1000)
            space.switchScope(NamespaceScope(["orders", "inventory"])!)
            await frame("combined")
            await snap("picker", NamespacePicker(space: space), 360, 540)
            await snap("welcome", WorkspaceContent(space: Workspace()), 900, 560)
            let google = Workspace()
            await snap("google-login", GoogleConnect(space: google, previewProjects: []), 544, 412)
            google.googleSession = try! await Demo.googleSession()
            let projects = [
                GoogleProject(id: "aurora-prod", title: "Aurora Production"),
                GoogleProject(id: "aurora-test", title: "Integration"),
            ]
            await snap("google-projects", GoogleConnect(space: google, previewProjects: projects), 544, 548)
            let clusters = ["europe-west1", "europe-west1-c"].map {
                ClusterTarget(project: "aurora-prod", location: $0, name: "checkout")
            }
            await snap(
                "google-clusters", GoogleConnect(space: google, previewProjects: projects, previewClusters: clusters),
                544, 548)
        }
    }
}
