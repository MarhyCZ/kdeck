import Foundation
import KdeckKit

extension SelfTest {
    /// Isolate the main-actor work of a Workloads refresh from networking and SwiftUI rendering.
    static func verifyMixedWorkloads() {
        let space = Workspace()
        space.showDemo()
        let examples = ["checkout", "cache"].map { name in space.workloads.first { $0.name == name }! }
        let groups = examples.map { example in
            (0..<500).map { index in
                // Different controller kinds intentionally share the same 500 names.
                let name = "worker-\((index * 137) % 500)"
                var fields = example.raw.fields
                var metadata = example.raw.metadata.fields
                metadata["uid"] = .string(example.kind.rawValue + "-" + name)
                metadata["name"] = .string(name)
                fields["metadata"] = .object(metadata)
                return JSON.object(fields)
            }
        }
        space.workloads = Workload.join(groups[0], [], [], statefulSets: groups[1])
        precondition(Set(space.workloads.map(\.id)).count == 1_000)
        let clock = ContinuousClock()
        for (filter, kind, expected) in [
            ("", nil, 1_000), ("worker", nil, 1_000), ("worker", WorkloadKind.statefulSet, 500),
        ] {
            space.kindFilter = kind
            space.filter = filter
            let durations = (0..<20).map { _ in
                clock.measure {
                    let rows = space.filteredWorkloads
                    precondition(rows.count == expected && rows.first?.name == "worker-0")
                    precondition(space.summary.workloads == String(expected))
                }
            }
            print(
                "PASS mixed workload filter and summary in table order", kind?.plural ?? "All kinds",
                filter.isEmpty ? "without search" : "with search", "p95", durations.sorted()[18])
        }
        space.clearFilters()
        space.workloadSort = [KeyPathComparator(\Workload.name, order: .reverse)]
        let reversed = space.filteredWorkloads
        precondition(reversed.map(\.id) == space.workloads.sorted(using: space.workloadSort).map(\.id))
        space.workloads.removeAll { $0.name == reversed[0].name }
        precondition(space.filteredWorkloads.count == 998 && space.filteredWorkloads.first?.name != reversed[0].name)
    }
}
