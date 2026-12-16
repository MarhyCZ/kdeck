import Foundation

public enum Change: String, Sendable, Identifiable {
    case restart = "Restart Rollout"
    case scale = "Scale"
    public var id: String { rawValue }
}

public struct Review: Sendable {
    public let target: Workload
    public let operation: Change
    public let version: String
    public let scaleVersion: String
    public let current: Int
    public var path: String { API.path("deployments", target.namespace) + "/" + target.name }
    public static func replicas(_ text: String) -> Int? {
        guard text.wholeMatch(of: /[0-9]+/) != nil, let n = Int32(text) else { return nil }
        return Int(n)
    }
    static func checkScale(_ api: API, _ w: Workload) async throws {
        let autoscalers: [JSON]
        do { autoscalers = try await api.list(API.path("horizontalpodautoscalers", w.namespace)).0 } catch {
            throw Issue("Unable to check autoscalers. Scaling is disabled until ownership can be verified.")
        }
        if autoscalers.contains(where: {
            $0.spec.scaleTargetRef.kind.text == "Deployment" && $0.spec.scaleTargetRef.name.text == w.name
        }) {
            throw Issue("A HorizontalPodAutoscaler manages this Deployment. Change its policy instead.")
        }
    }
    public static func authorized(
        _ api: API, namespace: String, name: String = "", resource: String, verb: String, subresource: String = ""
    ) async throws -> Bool {
        let attrs = [
            "group": "apps", "resource": resource, "name": name, "verb": verb, "subresource": subresource,
            "namespace": namespace,
        ]
        let data = try JSONSerialization.data(withJSONObject: [
            "kind": "SelfSubjectAccessReview", "apiVersion": "authorization.k8s.io/v1",
            "spec": ["resourceAttributes": attrs],
        ])
        return try await api.get("apis/authorization.k8s.io/v1/selfsubjectaccessreviews", method: "POST", data: data)
            .status.allowed.yes
    }
    public static func prepare(_ api: API, _ w: Workload, _ action: Change) async throws -> Review {
        let scale = action == .scale
        guard w.kind == .deployment else { throw Issue("StatefulSets are read-only.") }
        guard
            try await authorized(
                api, namespace: w.namespace, name: w.name, resource: "deployments", verb: scale ? "update" : "patch",
                subresource: scale ? "scale" : "")
        else {
            throw Issue("Your account cannot perform this action on \(w.name).")
        }
        let path = API.path("deployments", w.namespace) + "/" + w.name
        let live = try await api.get(path)
        guard live.uid == w.raw.uid, !live.uid.isEmpty, live.metadata.resourceVersion == w.raw.metadata.resourceVersion,
            !live.metadata.resourceVersion.text.isEmpty
        else { throw Issue("Deployment changed. Refresh and review it again.") }
        var scaleVersion = ""
        if scale {
            try await checkScale(api, w)
            let current = try await api.get(path + "/scale")
            scaleVersion = current.metadata.resourceVersion.text
            guard current.uid == w.raw.uid, current.spec.replicas.int == w.desired, !scaleVersion.isEmpty else {
                throw Issue("Replica count changed. Refresh first.")
            }
        } else if live.spec.paused.yes || w.desired == 0 {
            throw Issue("Resume or scale up this Deployment before restarting.")
        }
        return Review(
            target: w, operation: action, version: live.metadata.resourceVersion.text, scaleVersion: scaleVersion,
            current: w.desired)
    }
    public func submit(
        _ api: API, count: Int?, beforeDispatch: (@Sendable () async throws -> Void)? = nil
    ) async throws -> JSON {
        let check = try await Review.prepare(api, target, operation)
        guard check.version == version && check.scaleVersion == scaleVersion else {
            throw Issue("Target changed. Review it again.")
        }
        try Task.checkCancellation()
        if operation == .scale {
            guard let count, count >= 0, count <= Int32.max, count != current else {
                throw Issue("Choose a different replica count.")
            }
            let meta = [
                "uid": target.raw.uid, "resourceVersion": scaleVersion, "name": target.name, "namespace": target.namespace,
            ]
            let data = try JSONSerialization.data(withJSONObject: [
                "apiVersion": "autoscaling/v1", "kind": "Scale", "metadata": meta, "spec": ["replicas": count],
            ])
            return try await api.get(path + "/scale", method: "PUT", data: data, beforeDispatch: beforeDispatch)
        }
        let stamp = Date().ISO8601Format(.iso8601(timeZone: .gmt, includingFractionalSeconds: true))
        let template = ["metadata": ["annotations": ["kubectl.kubernetes.io/restartedAt": stamp]]]
        let data = try JSONSerialization.data(withJSONObject: [
            "metadata": ["resourceVersion": version, "uid": target.raw.uid], "spec": ["template": template],
        ])
        return try await api.get(path, method: "PATCH", data: data, beforeDispatch: beforeDispatch)
    }
}
