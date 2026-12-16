import Foundation
import KdeckKit

enum Demo {
    #if os(macOS)
        static func googleSession() async throws -> GoogleSession {
            let flow = try GoogleAuthorization(clientID: "123-sample.apps.googleusercontent.com")
            return try await GoogleSession.authorize(
                flow, callback: URL(string: flow.redirect + "?state=" + flow.state + "&code=fixture")!
            ) { request in
                if request.url?.host == "oauth2.googleapis.com" {
                    return .object([
                        "access_token": .string("fixture"), "refresh_token": .string("sample"),
                        "expires_in": .number(3600),
                    ])
                }
                return .object([
                    "sub": .string("sample-user"), "email": .string("ops@example.com"), "email_verified": .bool(true),
                ])
            }
        }
    #endif
    static let binding = CloudBinding(
        account: "ops@example.com", project: "aurora-prod", location: "europe-west1", cluster: "prod-eu")
    static let namespaces = [
        "web", "kube-system", "orders", "inventory", "gke-system", "gmp-system", "kube-public", "kube-node-lease",
        "default",
    ]
    static let workloads: [Workload] = {
        let specs = [
            ("checkout", 2, 3, "4.7.2"), ("payments", 1, 2, "2.1.0"), ("invoice-worker", 0, 0, "3.2.1"),
            ("catalog", 3, 3, "5.0.4"), ("notifications", 2, 2, "1.9.4"), ("orders-api", 4, 4, "2.8.6"),
            ("receipts", 1, 1, "1.3.8"), ("web", 2, 2, "8.1.6"),
        ]
        var deployments = [JSON]()
        var sets = [JSON]()
        var pods = [JSON]()
        func json(_ data: [String: Any]) -> JSON { try! JSON.parse(JSONSerialization.data(withJSONObject: data)) }
        let scoped =
            specs.map { ("orders", $0) } + [
                ("inventory", ("checkout", 2, 2, "4.6.1")),
                ("inventory", ("stock-sync", 3, 3, "1.2.4")),
                ("web", ("storefront", 1, 1, "1.8.5")),
            ]
        for (namespace, (name, ready, desired, version)) in scoped {
            func meta(_ id: String, _ owner: String = "") -> [String: Any] {
                [
                    "name": id, "namespace": namespace, "uid": namespace + "/" + id, "resourceVersion": "1",
                    "generation": 2,
                    "creationTimestamp": Date().addingTimeInterval(-3600).ISO8601Format(),
                    "ownerReferences": [["controller": true, "uid": namespace + "/" + owner]],
                ]
            }
            let stalled = name == "checkout" && namespace == "orders"
            var metadata = meta(name)
            metadata["annotations"] = ["deployment.kubernetes.io/revision": "12"]
            let message =
                stalled
                ? "Progress deadline exceeded. One replica is restarting."
                : (ready < desired
                    ? "Waiting for a new replica to become ready." : "All requested replicas are available.")
            let container = ["name": "api", "image": name + ":" + version]
            let spec: [String: Any] = [
                "replicas": desired, "strategy": ["type": "RollingUpdate"], "selector": ["matchLabels": ["app": name]],
                "template": ["spec": ["containers": [container]]],
            ]
            let status: [String: Any] = [
                "observedGeneration": 2, "readyReplicas": ready, "updatedReplicas": desired, "availableReplicas": ready,
                "replicas": desired,
                "conditions": [["type": "Progressing", "status": stalled ? "False" : "True", "message": message]],
            ]
            deployments.append(json(["metadata": metadata, "spec": spec, "status": status]))
            for rev in [12, 11] {
                var m = meta("\(name)-\(rev)", name)
                m["creationTimestamp"] = Date().addingTimeInterval(rev == 12 ? -1200 : -3000).ISO8601Format()
                m["annotations"] = ["deployment.kubernetes.io/revision": String(rev)]
                var rs = spec
                if rev == 11 { rs["template"] = ["spec": ["containers": [["name": "api", "image": name + ":1.0.0"]]]] }
                sets.append(json(["metadata": m, "spec": rs, "status": ["readyReplicas": rev == 12 ? ready : 0]]))
            }
            for index in 0..<desired {
                let good = index < ready
                let state: [String: Any] =
                    good
                    ? ["running": [:]] : ["waiting": ["reason": stalled ? "CrashLoopBackOff" : "ContainerCreating"]]
                let recovered = name == "catalog" && index == 0
                let restarts = recovered ? 2 : (stalled && !good ? 12 : 0)
                let exit: [String: Any] =
                    recovered
                    ? ["reason": "OOMKilled", "exitCode": 137] : ["reason": "Error", "exitCode": 1]
                let c: [String: Any] = [
                    "name": "api", "ready": good, "state": state, "restartCount": restarts,
                    "lastState": restarts > 0 ? ["terminated": exit] : [:],
                ]
                let p: [String: Any] = [
                    "phase": "Running", "conditions": [["type": "Ready", "status": good ? "True" : "False"]],
                    "containerStatuses": [c],
                ]
                pods.append(
                    json([
                        "metadata": meta(
                            "\(name)-79cc6b87dc-\(["q4xt2","d98pw","j2k7p","mx6fv"][index])", name + "-12"),
                        "spec": ["containers": [container], "nodeName": "pool-a-\(index+1)"], "status": p,
                    ]))
            }
        }
        var stateful = [JSON]()
        for (name, count, manual, partition) in [
            ("ledger", 3, false, 0), ("cache", 3, false, 2), ("archive", 0, true, 0),
        ] {
            let uid = "stateful-" + name
            let ready = name == "ledger" ? 2 : count
            let created = Date().addingTimeInterval(-86400).ISO8601Format()
            let container = ["name": "api", "image": name + ":2.0"]
            let metadata: [String: Any] = [
                "name": name, "uid": uid, "namespace": "orders", "generation": 2, "creationTimestamp": created,
            ]
            let strategy: [String: Any] =
                manual ? ["type": "OnDelete"] : ["type": "RollingUpdate", "rollingUpdate": ["partition": partition]]
            let spec: [String: Any] = [
                "serviceName": name + "-internal", "replicas": count, "updateStrategy": strategy,
                "template": ["spec": ["containers": [container]]],
                "volumeClaimTemplates": [["metadata": ["name": "data"]]],
            ]
            let status: [String: Any] = [
                "readyReplicas": ready, "updatedReplicas": count > 0 ? 1 : 0, "observedGeneration": 2,
                "replicas": count, "availableReplicas": ready, "currentRevision": name + "-abc",
                "updateRevision": name + "-def",
            ]
            stateful.append(json(["kind": "StatefulSet", "metadata": metadata, "spec": spec, "status": status]))
            for i in 0..<count {
                let pod = "\(name)-\(i)"
                let good = i < ready
                let meta: [String: Any] = [
                    "name": pod, "namespace": "orders", "uid": uid + "-\(i)", "creationTimestamp": created,
                    "ownerReferences": [["controller": true, "uid": uid, "kind": "StatefulSet"]],
                    "labels": ["controller-revision-hash": name + (i == count - 1 ? "-def" : "-abc")],
                ]
                let state: [String: Any] = good ? ["running": [:]] : ["waiting": ["reason": "CrashLoopBackOff"]]
                let cs: [String: Any] = [
                    "name": "api", "ready": good, "state": state, "restartCount": good ? 0 : 3,
                    "lastState": good ? [:] : ["terminated": ["reason": "Error", "exitCode": 1]],
                ]
                let template: [String: Any] = [
                    "containers": [i == count - 1 ? container : ["name": "api", "image": name + ":1.0"]],
                    "nodeName": "pool-a-\(i + 1)", "volumes": [["persistentVolumeClaim": ["claimName": "data-" + pod]]],
                ]
                let health: [String: Any] = [
                    "phase": "Running", "containerStatuses": [cs],
                    "conditions": [["type": "Ready", "status": good ? "True" : "False"]],
                ]
                pods.append(json(["metadata": meta, "spec": template, "status": health]))
            }
        }
        return Workload.join(deployments, sets, pods, statefulSets: stateful)
    }()
    static func usage(_ pods: [Pod]) -> Usage {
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

    static func logWorkload(count: Int, restarts: Int = 0, generation: Int = 1) -> Workload {
        let work = workloads[0]
        let pods: [JSON] = (0..<count).map { index in
            let metadata: JSON = .object([
                "uid": .string("pod-\(generation)-\(index)"), "namespace": .string(work.namespace),
                "name": .string("checkout-worker-\(index)"),
                "ownerReferences": .array([.object(["controller": .bool(true), "uid": .string(work.sets[0].uid)])]),
            ])
            let container: JSON = .object(["name": .string("api"), "restartCount": .number(Double(restarts))])
            return .object([
                "metadata": metadata, "spec": .object(["containers": .array([container])]),
                "status": .object(["containerStatuses": .array([container])]),
            ])
        }
        return Workload.join([work.raw], work.sets, pods)[0]
    }

    static func lines(_ w: Workload, previous: Bool = false) -> [LogEntry] {
        if previous {
            return w.pods.flatMap { pod in
                pod.containers.filter { $0.restarts > 0 }.map { container in
                    LogEntry(
                        timestamp: Date().addingTimeInterval(-300).ISO8601Format(),
                        pod: pod.name, container: container.name,
                        message: container.exit.hasPrefix("OOMKilled")
                            ? "Cache memory usage reached 98% of the limit" : "Cannot reach upstream during startup",
                        severity: "WARNING")
                }
            }
        }
        let messages = [
            "Payment gateway timeout after 5s", "Connection restored to upstream", "Invoice retry scheduled in 30s",
            "Invoice retry accepted by queue", "Request finished in 26 ms", "Invoice retry failed after 3 attempts",
        ]
        return (0..<90).map { i in
            let pod =
                w.pods.isEmpty
                ? w.name + (w.kind == .statefulSet ? "-0" : "-79cc6b87dc-j2k7p") : w.pods[i % w.pods.count].name
            return LogEntry(
                timestamp: Date().addingTimeInterval(-Double(90 - i) * 3).ISO8601Format(), pod: pod, container: "api",
                message: messages[i % 6], severity: i % 6 == 0 ? "ERROR" : "INFO")
        }
    }
}
