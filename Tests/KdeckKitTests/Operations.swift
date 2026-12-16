import Foundation
import Testing

@testable import KdeckKit

private actor Server {
    var permitted = true
    var managed = false
    var replaced = false
    var requests = [URLRequest]()
    func deny() { permitted = false }
    func manage() { managed = true }
    func replace() { replaced = true }
    func respond(_ request: URLRequest) throws -> JSON {
        let path = request.url!.path
        if path.hasSuffix("selfsubjectaccessreviews") { return try json("{\"status\":{\"allowed\":\(permitted)}}") }
        if path.hasSuffix("horizontalpodautoscalers") {
            return try json(
                managed
                    ? #"{"items":[{"spec":{"scaleTargetRef":{"kind":"Deployment","name":"pay"}}}]}"# : #"{"items":[]}"#)
        }
        guard
            path == "/apis/apps/v1/namespaces/orders/deployments/pay"
                || path == "/apis/apps/v1/namespaces/orders/deployments/pay/scale"
        else {
            throw Issue("Wrong path " + path)
        }
        if request.httpMethod != "GET" {
            requests.append(request)
            return try JSON.parse(request.httpBody!)
        }
        return try json(replaced ? deployment.replacingOccurrences(of: "\"d\"", with: "\"different\"") : deployment)
    }
    func api() throws -> API {
        try API(server: URL(string: "https://cluster.test")!, mock: { try await self.respond($0) })
    }
}
@Test func restartOnlyChangesTemplateAnnotation() async throws {
    let server = Server()
    let target = try work()
    let api = try await server.api()
    let action = try await Review.prepare(api, target, .restart)
    let patch = try await action.submit(api, count: nil)
    #expect(patch.spec.replicas == .null)
    #expect(patch.spec.template.metadata.annotations["kubectl.kubernetes.io/restartedAt"].text != "")
    #expect(patch.metadata.resourceVersion.text == "14")
    let requests = await server.requests
    #expect(requests.count == 1 && requests[0].httpMethod == "PATCH")
}
@Test func scaleVersionAndZero() async throws {
    let server = Server()
    let api = try await server.api()
    let change = try await Review.prepare(api, work(), .scale)
    let body = try await change.submit(api, count: 0)
    #expect(body.spec.replicas == .number(0))
    #expect(body.metadata.resourceVersion.text == "14")
    let requests = await server.requests
    #expect(requests.count == 1 && requests[0].httpMethod == "PUT" && requests[0].url!.path.hasSuffix("/scale"))
}
@Test(arguments: ["denied", "managed", "replaced", "nochange"])
func changedTargetSendsNothing(_ scenario: String) async throws {
    let server = Server()
    let api = try await server.api()
    let action = try await Review.prepare(api, work(), .scale)
    switch scenario {
    case "denied": await server.deny()
    case "managed": await server.manage()
    case "replaced": await server.replace()
    default: break
    }
    await #expect(throws: Issue.self) { try await action.submit(api, count: scenario == "nochange" ? 3 : 1) }
    #expect(await server.requests.isEmpty)
}
@Test func pagination() async throws {
    let api = try API(
        server: URL(string: "https://cluster.test")!,
        mock: { request in
            if request.url?.query?.contains("continue=") == true {
                return try json(#"{"items":[{"metadata":{"uid":"b"}}],"metadata":{"resourceVersion":"8"}}"#)
            }
            return try json(#"{"items":[{"metadata":{"uid":"a"}}],"metadata":{"continue":"next"}}"#)
        })
    let (items, version) = try await api.list("api/v1/pods")
    #expect(items.map(\.uid) == ["a", "b"] && version == "8")
}
