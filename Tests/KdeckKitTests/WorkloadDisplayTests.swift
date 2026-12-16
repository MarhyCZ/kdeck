import Foundation
import Testing

@testable import KdeckKit

@Test func readableResourceUnits() {
    #expect(Usage.cpuLabel(228.4579) == 228.5.formatted() + " cores")
    #expect(Usage.cpuLabel(0.99999) == "1 core")
    #expect(Usage.cpuLabel(1.01) == "1 core")
    #expect(Usage.cpuLabel(0.002) == "2 m")
    #expect(Usage.cpuLabel(0.00001) == "<" + 0.1.formatted() + " m")
    #expect(Usage.memoryLabel(304_216.4 * 1_048_576) == 297.1.formatted() + " GiB")
    #expect(Usage.memoryLabel(1023.99 * 1_048_576) == "1 GiB")
    #expect(Usage.memoryLabel(64 * 1_048_576) == "64 MiB")
}

@Test func podIdentityAndFilters() throws {
    let name = "browser-workers-abcdef1234-f0xyz"
    #expect(Workload.podLabel(name, deployment: "browser-workers") == "…abcdef1234-f0xyz")
    #expect(Workload.podLabel(name, deployment: "browser-worker") == name)
    #expect(Workload.podLabel("short-pod", deployment: "short") == "short-pod")
    let rs = try json(
        """
        {"metadata":{"uid":"r","namespace":"orders","ownerReferences":[{"controller":true,"uid":"d"}]}}
        """)
    let pod = try json(
        """
        {"metadata":{"uid":"p","namespace":"orders","name":"\(name)","ownerReferences":[{"controller":true,"uid":"r"}]},
        "spec":{"nodeName":"pool-a"},"status":{"phase":"Running"}}
        """)
    let workload = Workload.join([try json(deployment)], [rs], [pod])[0]
    #expect(workload.matchingPods(revision: "r", search: "F0xyZ", attention: true).map(\.id) == ["p"])
    #expect(workload.matchingPods(search: "pool-A").count == 1)
    #expect(workload.matchingPods(revision: "other", search: "xyz").isEmpty)
    #expect(workload.matchingPods(search: "missing").isEmpty)
}

@Test func revisionCountsDuringRollout() throws {
    func set(_ id: String) throws -> JSON {
        try json(
            """
            {"metadata":{"uid":"\(id)","namespace":"orders","ownerReferences":[{"controller":true,"uid":"d"}]}}
            """)
    }
    func pod(
        _ id: String, _ owner: String, ready: Bool = false, deleting: Bool = false,
        phase: String = "Running"
    ) throws -> JSON {
        let deletion = deleting ? #""2026-12-15T21:05:07Z""# : "null"
        return try json(
            """
            {"metadata":{"uid":"\(id)","name":"\(id)","namespace":"orders","deletionTimestamp":\(deletion),
            "ownerReferences":[{"controller":true,"uid":"\(owner)"}]},
            "status":{"phase":"\(phase)","conditions":[{"type":"Ready","status":"\(ready ? "True" : "False")"}]}}
            """)
    }
    let old = try (1...37).map { try pod("old-\($0)", "v5", ready: $0 <= 17, deleting: $0 > 17) }
    let current = try [
        pod("pending", "v6"), pod("deleting-ready", "v6", ready: true, deleting: true),
        pod("removed", "v6", deleting: true, phase: "Failed"), pod("failed", "v6", phase: "Failed"),
    ]
    let workload = try Workload.join([json(deployment)], [set("v5"), set("v6")], old + current)[0]
    let counts = workload.podCountsByRevision
    let previous = try #require(counts["v5"])
    #expect(previous.active == 17 && previous.terminating == 20 && previous.total == 37)
    #expect(previous.total == workload.matchingPods(revision: "v5").count)
    #expect(workload.matchingPods(revision: "v5", attention: true).isEmpty)
    let latest = try #require(counts["v6"])
    #expect(latest.active == 1 && latest.terminating == 2 && latest.finished == 1 && latest.total == 4)
    #expect(workload.matchingPods(attention: true).map(\.name) == ["failed", "pending"])
    #expect(workload.matchingPods(search: "deleting-ready").first?.isTerminating == true)
}

@Test func eventScopeAndChronology() throws {
    let rows = try json(
        """
        [{"metadata":{"uid":"first"},"involvedObject":{"uid":"d"},"lastTimestamp":"2026-12-15T17:34:45Z"},
        {"metadata":{"uid":"second"},"involvedObject":{"uid":"d"},"type":"Warning","count":2,
         "eventTime":"2026-12-15T17:34:45.123456Z"},
        {"metadata":{"uid":"last"},"involvedObject":{"uid":"d"},"lastTimestamp":"2026-12-15T17:33:00Z",
         "series":{"count":5,"lastObservedTime":"2026-12-15T17:34:46Z"}},
        {"metadata":{"uid":"other"},"involvedObject":{"uid":"other"}}]
        """)
    let events = WorkloadEvent.recent(rows.list, for: try work())
    #expect(events.map(\.id) == ["last", "second", "first"])
    #expect(events.first?.count == 5)
    #expect(events.first(where: \.warning)?.count == 2)
}
