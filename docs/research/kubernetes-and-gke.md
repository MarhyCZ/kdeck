# What can kdeck show and control reliably?

Research for kdeck, 2026-12-15. This determines the Mac client design, log coverage and the boundary with iOS. [V] marks documented behavior. [U] marks a decision that needs a prototype. Tests below are planned, with no live cluster required to read this plan.

## Workload identity and health

| Finding | Design consequence |
| --- | --- |
| [V] A [Deployment](https://kubernetes.io/docs/concepts/workloads/controllers/deployment/) reconciles replicas via ReplicaSets. A [Service](https://kubernetes.io/docs/concepts/services-networking/service/) exposes endpoints. [Owner references](https://kubernetes.io/docs/concepts/overview/working-with-objects/owners-dependents/) carry UIDs. | Start with Deployments in Workloads. Follow controlling owner UIDs from Pod to ReplicaSet to Deployment in the same cluster and namespace. Include both old and new sets during a rollout. Never infer ownership from a name prefix. |
| [V] [Deployment status](https://kubernetes.io/docs/reference/kubernetes-api/apps/deployment-v1/) distinguishes desired, updated, ready and available counts. [Pod phase and container states](https://kubernetes.io/docs/concepts/workloads/pods/pod-lifecycle/) answer different questions. | Show readiness separately from rollout progress. A running Pod can be unready. Show a waiting reason and restart count. Treat observed zero desired and no remaining replicas as Scaled to Zero. |
| [V] A template change triggers a [rollout](https://kubernetes.io/docs/concepts/workloads/controllers/deployment/#updating-a-deployment). [Old ReplicaSets can be pruned](https://kubernetes.io/docs/concepts/workloads/controllers/deployment/#clean-up-policy) and [Events expire](https://kubernetes.io/docs/reference/kubernetes-api/core/event-v1/). | Show available revision numbers, images, actual conditions and timestamps. Leave missing evidence explicitly unavailable. Scaling alone adds no revision. |
| [V] The [resource metrics pipeline](https://kubernetes.io/docs/tasks/debug/debug-cluster/resource-metrics-pipeline/) provides CPU and memory samples through a separate API. | Health works without metrics. Show sample time, units and coverage. Defer historical charts until there is a source for them. |
| [V] The [Kubernetes API](https://kubernetes.io/docs/reference/using-api/api-concepts/#efficient-detection-of-changes) provides paginated lists, resource versions and watches. Expired watch history can yield HTTP 410. | List once per resource and scope, then watch. On expiry invalidate that collection, relist and restart. Keep any old presentation explicitly stale and disable writes until resynchronized. |

## Two kinds of log access

- [V] The [Pod log API](https://kubernetes.io/docs/reference/kubectl/generated/kubectl_logs/) supports timestamps, follow, container selection, time bounds, tail limits and the preceding instance if present. [Rotation and eviction](https://kubernetes.io/docs/concepts/cluster-administration/logging/#log-rotation) limit what survives. Query each selected container independently. Expose pending streams, truncation and interruptions. A reconnect cannot guarantee lossless delivery.
- [V] GKE [can collect workload output](https://docs.cloud.google.com/kubernetes-engine/docs/concepts/about-logs) into Cloud Logging. [Missing logs](https://docs.cloud.google.com/kubernetes-engine/docs/troubleshooting/logging) can reflect disabled collection, exclusions or routing. Retention and access depend on the destination. Check those possibilities without presenting them as confirmed causes.
- [V] The [Kubernetes Container resource](https://docs.cloud.google.com/logging/docs/api/v2/resource-list) identifies project, location, cluster, namespace, Pod and container. A Deployment UID is absent from that set. Google documents [Pod label examples](https://docs.cloud.google.com/logging/docs/view/logs-explorer-interface) such as `k8s-pod/app`. Label availability and uniqueness vary.
- [V] [entries.list](https://docs.cloud.google.com/logging/docs/reference/v2/rest/v2/entries/list) supports newest-first retrieval and a continuation token even on an empty page. [Logging query syntax](https://docs.cloud.google.com/logging/docs/view/logging-query-language) allows indexed resource constraints, time bounds and quoted substrings. Group alternatives, escape user input and never splice a raw query into scope predicates.
- [U] **History at zero replicas is the release test.** On an authorized disposable GKE workload, emit a unique line, confirm ingestion, remove all replicas and restart kdeck. Search by a verified stable selector within the chosen namespace. Include a sibling with a similar name, a label collision and an older revision. Label matches describe a scope, never proof of ownership. If labels are missing or ambiguous, offer an explicit namespace search or known Pod names with limited coverage. Never broaden silently. Repeat with denied Logging access, an empty page with a continuation token and a canceled request.

### Example history query to validate

The fictional worker in the [History layout](../screens/history.svg) uses a simple app label. Verify that label against the actual logging setup before relying on it. Submit the following filter with resourceNames set to `projects/aurora-prod` and orderBy set to `timestamp desc`. Use the same fixed bounds for every page.

```text
resource.type="k8s_container"
AND resource.labels.project_id="aurora-prod"
AND resource.labels.location="europe-west1"
AND resource.labels.cluster_name="prod-eu"
AND resource.labels.namespace_name="orders"
AND labels."k8s-pod/app"="invoice-worker"
AND timestamp>="2026-12-15T11:00:00Z"
AND timestamp<"2026-12-15T12:00:00Z"
AND (textPayload:"invoice retry" OR jsonPayload.message:"invoice retry")
```

This searches both supported message fields, including records from Pods that no longer exist. It can miss older labels and other JSON schemas. It can also include another workload that used the same label. The interface must state those limits.

## Credentials and portability

| Decision | Evidence and proof required before committing to an implementation |
| --- | --- |
| Keep file access and helper execution in the Mac target. | [V] [Kubeconfig trust and merge rules](https://kubernetes.io/docs/concepts/configuration/organize-cluster-access-kubeconfig/) include file references and executable credentials. [Apple sandbox rules](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox) complicate running installed tools. [U] Prototype a locally built, directly distributed Mac app outside App Sandbox. Test Finder launch, file-relative and embedded credentials, duplicate context names, helper changes and missing tools. |
| Separate cluster access from Cloud Logging access. | [V] [GKE kubeconfig](https://docs.cloud.google.com/kubernetes-engine/docs/how-to/cluster-access-for-kubectl) uses the GKE plugin. [ExecCredential](https://kubernetes.io/docs/reference/access-authn-authz/authentication/#client-go-credential-plugins) defines its result and lifetime. [gcloud can issue an access token for a selected account](https://docs.cloud.google.com/sdk/gcloud/reference/auth/print-access-token) and a quota project may be required. [U] Exercise refresh, account switching and independent denials. Verify identity before enabling writes. |
| Use a shared Swift transport behind a small interface. | [V] [Swiftkube](https://github.com/swiftkube/client) documents client certificates, tokens, watches and log streaming. Its [manifest](https://github.com/swiftkube/client/blob/main/Package.swift) declares both platforms. [U] Build for macOS and iOS Simulator, verify CA and hostname checks, mTLS, cancellation, watch recovery and replaceable credentials. If incomplete, use a small [URLSession](https://developer.apple.com/documentation/foundation/urlsession) adapter and test [client identities](https://developer.apple.com/documentation/foundation/urlcredential/init%28identity%3Acertificates%3Apersistence%3A%29) explicitly. |
| Make interactive Google access the next connection option. | [V] [Google Sign-In](https://developers.google.com/identity/sign-in/ios/api-access) supports additional scopes. [GKE authentication](https://docs.cloud.google.com/kubernetes-engine/docs/how-to/api-server-authentication) requires email scope. [Project search](https://docs.cloud.google.com/resource-manager/reference/rest/v3/projects/search) can be paginated. [Cluster listing](https://docs.cloud.google.com/kubernetes-engine/docs/reference/rest/v1/projects.locations.clusters/list) accepts all locations and requires the cloud-platform scope and list permission. [Cluster lookup](https://docs.cloud.google.com/kubernetes-engine/docs/reference/rest/v1/projects.locations.clusters/get) has its own get permission. [U] Check client registration, consent policy and revocation with the intended Google organization. |
| Treat phone reachability separately. | [V] [Network isolation](https://docs.cloud.google.com/kubernetes-engine/docs/how-to/latest/network-isolation) can restrict control plane endpoints even with valid credentials. [U] Test a physical device on cellular and VPN. A Mac loopback address cannot point to the Mac from the phone. Keep any working cloud log connection available when Kubernetes is unreachable. |

## Guarded changes

- [V] Use [SelfSubjectAccessReview](https://kubernetes.io/docs/reference/access-authn-authz/authorization/#checking-api-access) to check specific operations. The server still authorizes each request. Require `patch` on the selected Deployment to restart. Follow [kubectl's restart convention](https://github.com/kubernetes/kubectl/blob/master/pkg/polymorphichelpers/objectrestarter.go) by changing the Pod template annotation `kubectl.kubernetes.io/restartedAt`.
- [V] Use `get` and `update` on `deployments/scale` with a [resource-version precondition](https://kubernetes.io/docs/reference/kubectl/generated/kubectl_scale/). A [HorizontalPodAutoscaler](https://kubernetes.io/docs/concepts/workloads/autoscaling/horizontal-pod-autoscale/) can change desired replicas. Detect the target by kind and name within the namespace. Block manual scaling if it is managed or the check cannot be completed. Mention that external reconciliers can still revert an edit.
- [U] In a disposable namespace test permission denial, an admission refusal, a concurrent edit, recreation under the same name, a lost response and a successful rollout. After an ambiguous response, read back state before offering a new action. Confirm that no automatic retry issues a second mutation.
