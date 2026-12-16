# kdeck · Mac and iPhone release plan

**Start at Workloads.** The first screen should answer “What needs my attention?” A row should take you directly to its logs. Keep the same cluster, namespace and workload in sight while you move from a symptom to a change and verify what happened.

[Brief](BRIEF.md) · [Build order and acceptance tests](STORIES.md) · [ECS screen map](screens/INDEX.md) · [Terms](GLOSSARY.md) · [Client comparison](research/kubernetes-clients.md) · [API evidence](research/kubernetes-and-gke.md)

**Next proposal after M6.** [Show StatefulSets alongside Deployments](#m7--statefulsets-in-workloads) on Mac and iPhone, then cover DaemonSets and batch runs. The current build lists Deployments only.

## Two incidents define the product

**A rollout has stalled.** Choose the production context and namespace. Sort by readiness, open the row with 2 of 3 ready, then inspect the failing container and its previous logs. Jump to the rollout to compare revisions. If a restart is appropriate, review the target, submit once and watch the new revision. A successful request alone never turns the row green.

**A worker has scaled to zero.** Open Logs directly from the 0/0 row. Choose History, set Last Hour, enter a phrase and narrow to one container. Find a matching line from a deleted Pod. Open the full payload, copy it and return to the same result. See exactly which labels and time range were searched. This reproduces the most important detail in the [ECS log reference](screens/INDEX.md#04--service-logs).

These are the two end-to-end release checks. Run both without a browser, first with a pointer and then with only the keyboard.

## What the Mac looks like

![Proposed Mac overview with the active context, namespace, readiness and rollout columns](screens/workloads.svg)

**Overview.** The sidebar groups local, GKE and other configured connections. Its selection sets the context for the entire window. The namespace picker starts at the configured namespace or default. The summary shows counts for this scope and names any coverage limits. Open cluster details to see the endpoint, connection status, Kubernetes version and, when permitted, ready nodes. Node counts are cluster-wide, even when the table shows one namespace. The table keeps readiness, rollout state and restart counts distinct. Use the row’s Logs action or ⌘L to open output directly. A single click or Return opens Health. Back restores the list.

**[Namespace picker](screens/namespaces.svg).** On Mac and iPhone, list user namespaces first, including `default`. Put names starting with `kube-`, `gke-`, `gmp-` or `openshift-` in a final **System** section. Sort each group alphabetically and keep that order when searching. Check one or more namespaces and apply them together. Keep checks across searches and remember the selection per context. Watch each selected namespace independently. Keep All Namespaces separate above the list when permitted. Sorting never changes the active namespace or access rights.

**Details.** Preserve the compact ECS header across Health, Pods, Logs, Rollouts and Events. Use a native tab or segmented control, a wide table and an optional inspector. At narrow widths move secondary columns into the inspector before hiding names, readiness or scope. The first release handles Deployments as top-level workloads. The UI explicitly names that coverage. Kubernetes Services belong under future networking tools.

![Proposed GKE history search showing a scaled-to-zero worker with retained results](screens/history.svg)

**Logs.** Give the message most of the window. Keep time zone, Pod and container alongside it. Use selectable monospaced text, optional wrapping, an expandable structured payload and Copy. Filter and Find run locally. Search History sends the chosen query to Cloud Logging. The drawings are planning mockups with fictional data.

| Intent | Behavior |
| --- | --- |
| Follow current Pods | **Live** streams the selected containers from Kubernetes. Follow replacement Pods through a rollout. Show how many streams are open and what is missing. Scrolling up pauses auto-scroll. Resume returns to the newest line. |
| Inspect a crash | **Previous** requests the preceding instance of one container if retained. Reset it on any source change. |
| Narrow visible rows | **Filter** applies a literal substring to buffered messages as they arrive. Pod and container selectors narrow the sources. No request on each keystroke. |
| Jump without hiding context | **Find** highlights loaded matches. ⌘G and ⇧⌘G move between them. |
| Look further back | **History** runs a bounded, server-side Cloud Logging search on Return. Default to the last hour. Offer 15 minutes, 6 hours, 24 hours and a custom range. Keep the query and scroll anchor when switching modes within the same workload. |
| Understand incomplete results | Distinguish no matches, still searching, a canceled or partial query, limited scope, denied access and unavailable retention. Load Older continues the exact query. Show time coverage and loaded count without implying a total. |

Default to Live when Pods are present. At zero replicas, open History if configured, but wait for an explicit search before making a cloud request. Without it, explain what happened and offer Connect Cloud Logging for GKE. Local-only users see the live source and a clear statement about retention.

## How it fits on iPhone

![Proposed iPhone layouts for the workload list, live log filtering and a restart review](screens/iphone.svg)

Keep the same route and data. A two-line workload row replaces the Mac table. Each log line shows its source, with the full name and payload a tap away. Restart and Scale open a separate review sheet with the cluster, namespace, workload and account. At larger text sizes, let detail tabs scroll and stack the review fields.

## Delivery sequence

| Milestone | What becomes usable | Exit check |
| --- | --- | --- |
| **M1 · Read-only Mac** · S-001–009 | Open local and existing GKE contexts, monitor Deployments and Pods, filter and find live logs. | Relaunch into the last safe selection. Follow a replacement Pod. Inspect a previous crash. Switch clusters without a single row crossing contexts. |
| **M2 · GKE history** · S-010–014 | Bind a Google account and cluster identity, search across time, page older results and inspect deleted sources. | Pass the scaled-to-zero incident with a known log line. A denied cloud request leaves Live usable. |
| **M3 · Mac v1** · S-015–020 | Inspect revisions, events and available CPU and memory. Restart and scale with confirmation and observed progress. | Pass the stalled-rollout incident and the guarded scale tests on disposable workloads. Meet the responsiveness checks below. |
| **M4 · First follow-up** · S-021–023 | Sign in with Google inside kdeck, select a project and cluster and reconnect without a CLI. | A clean Mac with no Google tooling reaches both the workload and its history. Existing kubeconfig connections still work. |
| **M5 · iOS** · S-024–026 | Check the same scope, open logs and perform reviewed actions from a phone. | Repeat both incidents on a physical device. Test VPN loss, backgrounding, token refresh and duplicate names. |
| **M6 · Resource monitoring** · S-027 | Inspect nodes, current readings and GKE CPU and memory history. | Compare one node and one workload against the same cloud interval. [Verification so far](VERIFICATION.md). |
| **M7 · StatefulSets** · S-028–034 · Proposed | Find a StatefulSet in Workloads, diagnose an individual replica and check its logs and usage. | Trace an unready Pod through replacement. Distinguish an intentional partial rollout. Recover historical output at zero replicas. |
| **M8 · DaemonSets** · S-035–036 · Proposed | See which eligible nodes have ready Pods and investigate a gap. | Explain 8 of 9 ready on a 12-node cluster. Reach the affected Pod even without cluster-wide node access. |
| **M9 · Jobs and CronJobs** · S-037–039 · Proposed | Inspect one-off and scheduled runs without filling the main list with completed Jobs. | Open a failed run, find the failed attempt’s output and return to the same schedule. |

## Shared architecture from the first commit

| Boundary | Owns | Platform rule |
| --- | --- | --- |
| Core | Connection and resource identity, controller relationships, status, log queries, normalized results and action preconditions | Pure Swift value types. No UI, subprocesses or file paths. |
| Kubernetes | Authenticated API transport, paged lists, watches, Pod logs and the two writes | Inject a credential provider. Evaluate Swiftkube behind this interface against the [transport checks](research/kubernetes-and-gke.md). |
| Google Cloud | Logging queries, Monitoring series, project and GKE discovery | Accept scoped access tokens. Keep Google project, location and cluster identity separate from a kubeconfig alias. |
| Session | One active scope per window, cancellation, bounded buffers and observable state | Shared Swift concurrency. Expose data and routes. Only view updates run on the main actor. |
| Mac | File picker, kubeconfig resolution, trusted helper adapter, sidebar, menu commands, tables and inspector | SwiftUI. Use AppKit for a measured bottleneck such as high-volume text selection if needed. |
| iOS | Device authentication, navigation stack, compact lists, sheets and foreground reconnect | SwiftUI. No Mac executable, filesystem layout or always-on background connection required. |

The cluster and logging backend own the data. Use local preferences for trusted connection references, the last context, namespace, sort and column choices. Retain the selected resource by UID only when it can be revalidated. Keep tokens, query text, workload payloads and log buffers out of preferences, crash reports, analytics and iCloud. Use Keychain for app-owned long-lived secrets. No kdeck backend is needed for reachable endpoints.

### Connection and access rules

1. **Start with the selected kubeconfig.** Offer the default file and an explicit file picker. Honor an available KUBECONFIG file list and documented merge precedence. Resolve certificate paths relative to their source file. Do not edit the file or change the global current context. Only contact the chosen context.
2. **Make trust explicit.** Preview the server, identity source, external files and helper before use. Validate TLS and hostname. Support bearer tokens and client certificates first, plus the known GKE credential helper after approval. Resolve an approved executable and arguments without a shell. Reject arbitrary commands, environment overrides and unsafe TLS bypass. Reconfirm material changes.
3. **Keep Google access separate.** Use the trusted GKE plugin for the cluster. For History, confirm a Google CLI account, project, location and cluster, and obtain a short-lived access token for that account. Record any account mismatch explicitly. Never forward a Kubernetes credential to Logging. Distinguish missing tools, expired login, private network, Kubernetes permissions and Logging IAM.
4. **Keep access narrow.** Request read access for Deployments, ReplicaSets, Pods and Pod logs in each selected namespace. Treat namespace listing, events, metrics, access reviews and autoscaler discovery as independent capabilities. Allow a typed namespace when listing is forbidden. Scope a cloud query separately since Logging access can extend beyond Kubernetes permissions.
5. **Add Google sign-in and discovery in M4.** Use native Google authorization with the system browser, request the required scopes in context and offer manual project ID if discovery is restricted. Resolve the cluster endpoint and CA using the GKE API. Store revocable tokens securely. Preserve the same views, connection model and actions.
6. **Keep the phone independent.** Drill down from connection → workloads → workload → logs. Replace columns with a status line and a source disclosure. Show the selected target on confirmation sheets. Resume with fresh permissions and a new watch. A private endpoint still needs a route such as a VPN. A Mac-only local endpoint stays unavailable on the phone unless separately reachable.

### Correctness under change

- **Health.** Evaluate controller observation, desired, updated, ready and available counts, old replicas and conditions. Show Updating while a newer generation is unobserved, distinguish Paused and Stalled, and show Scaled to Zero only once old replicas have gone. Preserve true counts during surge. Show unknown data as unavailable. Never equate Running with Ready.
- **Freshness.** Key work by connection, namespace, kind and UID. Build the owner graph by controlling UID. List then watch each collection, relist on expired versions, back off with jitter on transient failures and ignore late results from previous sessions. Mark disconnected content with the last successful sync. If the user lacks watch permission, label the view as a snapshot and keep Refresh available.
- **History scope.** Constrain every search by project, cluster, location, namespace, container resource type and a fixed UTC interval. Use a verified workload label set where available and name it onscreen. Otherwise offer exact known Pod names with limited coverage, or an explicit namespace search. Never silently widen a query. Include plaintext and structured message fields. Preserve the original payload. [Source limitations and planned probes](research/kubernetes-and-gke.md#two-kinds-of-log-access).
- **Writes.** Check authorization, re-read identity and version, show context, namespace, kind, name and effect, then require confirmation. Restart changes the template annotation. Scale updates the scale subresource with a version precondition. Block manual scale when an autoscaler controls the target or ownership is uncertain. Warn separately at zero. Disable writes on stale data. Reconcile ambiguous outcomes by reading before any further attempt. Never queue offline changes.

## How to measure “snappy”

These targets still need measurement. Record the Mac model, build, data volume and 95th percentile (p95) across repeated runs. Measure provider latency separately from the time kdeck takes to display a received result.

| Check | Proposed target |
| --- | --- |
| Open an already loaded workload or tab | p95 under 100 ms to visible content with 1,000 rows. Repeat with mixed kinds from M7. |
| Type a local filter while streaming | p95 under 100 ms to updated matches with 20,000 buffered entries and 500 incoming lines per second |
| Show cloud results | Display the first page within 150 ms of receiving its bytes. Show progress after 500 ms of waiting. Cancel preserves visible rows and ignores late replies. |
| Tail for 30 minutes | Bound the buffer by both 20,000 entries and 32 MiB of payload, whichever comes first. Memory levels off. Surface evictions, clipping and dropped streams. Start at eight concurrent streams and make partial coverage visible. |
| Switch scope or close the window | Cancel outstanding work, ignore late replies, release old buffers and leave zero old streams active after teardown. |
| Review the UI | Light and dark snapshots, narrow and wide layouts, VoiceOver, keyboard-only drills, Increase Contrast and Reduce Motion. No status depends on color alone. |

## M6 · Resource monitoring

[Nodes and usage history](../README.md#nodes-and-usage-history) extend both clients. Kubernetes supplies optional current readings. A shared `MetricsHistoryProvider` accepts a cluster or Deployment target and time interval, and returns per-source CPU cores and memory bytes, reference series, coverage and warnings. Cloud Monitoring uses the connected Google identity. Sample data uses the same contract. Future Prometheus or VictoriaMetrics adapters can implement that contract independently. No provider installation or local time-series database is required.

## M7 · StatefulSets in Workloads

**Why they are missing.** The original ECS service workflow mapped well to a Deployment. The [workspace](../Sources/Kdeck/Workspace.swift) watches Deployments, ReplicaSets and Pods. The [join](../Sources/KdeckKit/Resources.swift) starts every row at a Deployment and follows ReplicaSets to Pods. The [history target](../Sources/KdeckKit/ResourceMetrics.swift) also assumes ReplicaSets, and the [change review](../Sources/KdeckKit/Actions.swift) builds Deployment URLs. A StatefulSet owns Pods directly and tracks revisions differently. No change to a filter or Google account can add those rows today.

**One list by default.** Keep the existing Workloads entry point, namespace selection, one-click Health and direct Logs action. Put the kind next to the namespace on the second line. Add **All kinds** beside the rollout filter on Mac and in Filters on iPhone. Preserve the five detail tabs. Use compact summaries with counts for the selected namespaces and kind. Search and rollout filters change the visible count. For example, this fictional namespace has two controllers with the same name.

| Name | Namespace · Kind | Ready | Rollout | Next useful check |
| --- | --- | --- | --- | --- |
| ledger | orders · Deployment | 2 of 2 | Complete | Show Logs |
| ledger | orders · StatefulSet | 2 of 3 | Updating | Check ledger-2 |
| cache | orders · StatefulSet | 3 of 3 | Partitioned | See which Pods use the new revision |

If ledger-2 is failing its readiness probe, the summary shows **3 workloads**, **7 of 8 replicas ready**, **1 workload needing attention** and **1 unready Pod**. Count a controller once for a reported rollout failure or an unready, non-terminating Pod. An intentional partition or manual update alone raises no alarm. Show incomplete coverage beside the relevant count when a collection is missing.

**First implementation step.** In [S-028](STORIES.md#s-028-find-a-statefulset-in-workloads), use a shared kind and identity for selection, permissions and command routing. List and watch `apps/v1` StatefulSets independently in each selected scope. Keep Deployment results responsive if the other list is slow or forbidden, and vice versa. Join live Pods by [controlling UID](https://kubernetes.io/docs/concepts/overview/working-with-objects/owners-dependents/) in the same namespace. Keep the existing background rebuild and cancel obsolete work on scope changes. Prove selection and read-only routing with sample data on both clients before expanding detail.

**Incident to prove.** A rolling update stops at ledger-2. Open that Pod, check its readiness reason, node, claim references and events, then follow its logs. If a replacement reuses the name, make the new Pod identity explicit. Compare CPU and memory across the interval. Repeat with a healthy partitioned rollout and an `OnDelete` set waiting for manual replacement. Show what Kubernetes reports and avoid inferring database quorum or replication health. See [StatefulSet update strategies](https://kubernetes.io/docs/concepts/workloads/controllers/statefulset/#update-strategies) and [status fields](https://kubernetes.io/docs/reference/kubernetes-api/apps/stateful-set-v1/).

**Keep GKE history useful.** Reuse Cloud Logging and Cloud Monitoring on demand. Both [Logging](https://docs.cloud.google.com/logging/docs/api/v2/resource-list) and [Monitoring](https://docs.cloud.google.com/monitoring/api/resources#tag_k8s_container) identify containers by names in the standard `k8s_container` resource. A chart for ledger-2 can span several incarnations. Label name-based history, constrain it to the selected set’s lifetime where known, and show gaps or uncertain attribution. Check a retired ordinal after scale-down, a similarly named sibling and a recreated set. Local Health and live logs stay independent of Google.

**Actions stay Deployment-only.** M7 opens StatefulSets for inspection. A later write proposal must address manual replacement under `OnDelete`, partitions, availability during a restart, autoscaling and storage retention. In particular, [the scale-down policy](https://kubernetes.io/docs/concepts/workloads/controllers/statefulset/#persistentvolumeclaim-retention) can delete claims. Existing Deployment confirmation text cannot describe that impact.

## M8 · DaemonSets on eligible nodes

Add DaemonSets to **All kinds**. Show ready versus desired scheduled nodes using [DaemonSet status](https://kubernetes.io/docs/reference/kubernetes-api/apps/daemon-set-v1/). Keep node coverage separate from replica totals. Link assigned Pods to Nodes, events, output and usage. A missing Pod may leave just a count and a scheduling event. Do not guess which node is missing. Keep Scale unavailable.

## M9 · Jobs and CronJobs

Offer **Runs** from Workloads in the same namespace scope. Show standalone [Jobs](https://kubernetes.io/docs/concepts/workloads/controllers/job/) and group scheduled executions under their [CronJob](https://kubernetes.io/docs/concepts/workloads/controllers/cron-jobs/). Trace one execution to its attempts, events and logs. Keep completed runs out of replica health totals. Distinguish a suspended schedule from a failed execution, and explain when Kubernetes has already pruned the evidence.
