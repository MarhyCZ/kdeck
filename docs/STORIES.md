# kdeck backlog

Build in dependency order. Mac v1 ends at M3. M4 adds native Google sign-in, M5 covers iPhone and M6 adds resource monitoring. M1–M7 are implemented and in verification. [M8–M9](PLAN.md#delivery-sequence) are proposed for both clients. See [verification notes](VERIFICATION.md) for what has run and what needs live access. [unit] checks deterministic logic, [self] drives the app against fixtures, [snap] compares light and dark states and [manual] requires a person or authorized test environment.

Use synthetic data for snapshots. Include two contexts with the same workload name, a denied namespace list, a stalled rollout, old and new ReplicaSets, a restarting container and a scaled-to-zero worker with retained logs. Never seed from private screenshots. Apply the [release checks](PLAN.md#how-to-measure-snappy) and [command map](screens/INDEX.md#command-map) throughout.

## M1 · Read-only Mac

### S-001 Open a trusted kubeconfig

I can choose my existing local or GKE context without changing my terminal configuration.

Screens: Connections, Trust Connection, Connection Error  
Acceptance:
- [unit] Resolve default, explicit and merged files, embedded or relative certificate data, tokens and name collisions. Parsing starts no process and contacts no endpoint.
- [self] Show server, context and credential source before use. Reject unapproved executables, altered helper arguments, untrusted TLS and expired credentials. Clear any pending trust if the target changes.
- [manual] Connect to a disposable local cluster and a GKE context from a Finder launch. Check missing plugin and expired login. Leave kubeconfig and the active CLI context unchanged.
- [self] Restore only a previously trusted, unchanged selection after relaunch. No token, log line or private key appears in preferences or diagnostics.

UX:
- Flow — File → Open Kubeconfig… (⌘O) or sidebar → pick file → choose context → review → Connect. Escape cancels before connecting.
- Surface — System file picker followed by a single review sheet for the trust decision.
- States and words — “Open Kubeconfig…” when empty. “Connecting…” after a delay. “Google’s GKE credential plugin is missing” with setup guidance and Retry. Search long context lists. Success selects the context.
- Access — Keyboard selection, full endpoint available to VoiceOver, help “Open a kubeconfig file (⌘O)”.

Status: doing

### S-002 Choose the active scope

I can move between contexts and namespaces while seeing exactly where I am.

Screens: [Overview](../ecs-screenshots/cluster-overview.png), [Namespace Picker](screens/namespaces.svg), Stale Connection  
Depends: S-001  
Acceptance:
- [self] Default to the context namespace or default. Support typed names if namespace discovery is forbidden. Offer All Namespaces only with sufficient access and include namespace in every combined row.
- [self] Combine inventory and orders, verify both checkout rows, and open their logs independently. Keep readable namespaces visible if another denies access.
- [unit] Retain checks across searches. Keep All Namespaces exclusive. Disable Apply on an empty draft. Cancel preserves the active selection.
- [unit] Use one shared ordering rule for every namespace picker. Sort names alphabetically within each group, placing only names beginning with `kube-`, `gke-`, `gmp-` or `openshift-` last. Verify that `default`, `my-kube-app` and `zebra` all precede `gke-system`.
- [snap] Show All Namespaces separately when allowed, then user namespaces and a final System section. Search both groups, hide empty sections and keep the current selection checked in its original group.
- [self] Switch between identically named resources under delayed responses. Clear previous selection, logs and requests. No late results cross scopes. Restore the last valid namespace selection per connection on relaunch.

UX:
- Flow — Sidebar or ⌘K → context → toolbar or ⇧⌘K → check namespaces → Apply → Workloads. Escape dismisses the picker.
- Surface — Persistent sidebar and searchable picker for one scope at a time.
- States and words — “Choose Namespaces”, “Enter a namespace” on denied discovery, “No matching namespaces” on an empty filter. Show the selected scope immediately, then loading or Retry.
- Access — Arrow keys move, Return toggles a name and ⌘Return applies. Announce both cluster and namespace on change. Reveal long names in help.

Status: doing

### S-003 Spot a workload that needs attention

I can sort and filter a current list of Deployments and see which ones need attention.

Screens: [Workloads](screens/workloads.svg), [Cluster overview](../ecs-screenshots/cluster-overview.png), Empty Workloads, Stale Workloads, Cluster Details  
Depends: S-002  
Acceptance:
- [snap] Include readiness, rollout, restarts, image, timestamp and scope. Show 0/0, partial readiness, surge and unknown coverage distinctly. Separate no Deployments from no filter matches.
- [self] Cluster Details shows endpoint, connection state and available server version. Fetch cluster-wide node readiness on demand. A denied node list leaves namespace-level inspection usable.
- [unit] Apply watch changes once per resource identity, relist after HTTP 410, resume after disconnect and ignore obsolete sessions.
- [self] Denied watch falls back to a timestamped snapshot. Refresh keeps selection by UID. Filtering 1,000 loaded rows issues no request and meets the plan’s latency target.

UX:
- Flow — Choose scope → Workloads → sort or ⌘F → select a row. Escape clears the filter. ⌘R refreshes.
- Surface — Main table with a compact summary and inline search. Counts clearly distinguish scope and filtered results.
- States and words — “No Deployments in this namespace” with Choose Namespaces. “No matches” with Clear Filter. “Stale” with Last Sync and Retry. Keep readable rows visible during refresh.
- Access — Accept the activation click on a workload, read the name and ready count together, label status in words and offer “Refresh workloads (⌘R)” on hover.

Status: doing

### S-004 Open workload health

I can check readiness and the latest reported reason without losing my place in the overview.

Screens: [Health](../ecs-screenshots/service-deployment.png), Workload Unavailable  
Depends: S-003  
Acceptance:
- [unit] Test unobserved, updating, complete, stalled, paused, scaling down and scaled-to-zero states against desired, observed, ready, available, updated and old replica counts.
- [self] Back restores sorting, filter, selection and scroll. Re-creating a Deployment under the same name invalidates the old detail.
- [snap] Keep context, namespace, name, image, readiness and rollout visible across the available tabs. Explain missing observations inline.
- [self] Change the selected tab without waiting for a network request. Rapid tab changes should leave only the last requested page active.

UX:
- Flow — Click a row or press Return → Health → Back (⌘[) to the same list.
- Surface — Detail in the main window with a compact header and native toolbar tabs. Hover highlights the workload. Its Logs button opens output directly. Use ⌘1 through ⌘5 to switch tabs.
- States and words — Show the known summary while loading. Show “Waiting for the controller” when behind and “This workload no longer exists” with Back when removed. Long values remain copyable.
- Access — Put focus on the heading and announce the status reason. Keep the header readable with larger text.

Status: doing

### S-005 Inspect the Pods of a workload

I can identify the failing Pod and container across overlapping revisions.

Screens: [Pods](../ecs-screenshots/service-tasks-pods.png), Container Inspector  
Depends: S-004  
Acceptance:
- [unit] Resolve controlling owner UIDs through ReplicaSets across revisions. Exclude an unrelated Pod with a matching prefix. Mark unresolved ownership when a required list is forbidden.
- [snap] Show readiness, reason, restarts, age and node. Include init containers, last exit, image and waiting reason in the inspector. A Running Pod with a failing readiness probe is visibly unready.

UX:
- Flow — Pods → select row → inspect container → Escape closes the inspector without changing tabs.
- Surface — Selectable Pod list with the container inspector below the current selection.
- States and words — “Loading Pods…”, “No Pods at zero replicas” or “Unable to list ReplicaSets” with Retry. Keep the selected Pod anchored through updates and mark removals.
- Access — Provide full names in help. Arrow keys move between Pods. Read container name, readiness and exit reason together.

Status: doing

### S-006 Follow output from current Pods

I can open one merged live stream for the workload or a selected Pod and container.

Screens: [Logs](../ecs-screenshots/service-logs.png), Live Logs, Partial Streams  
Depends: S-005  
Acceptance:
- [self] The workload action opens all current regular containers. A Pod action narrows the source. Timestamp, Pod and container stay attached through interleaved chunks, split UTF-8, rotation, reconnects and rollout replacements.
- [self] Keep stream and buffer limits from the plan. Show opened versus eligible streams, unavailable sources, evictions and possible gaps. Scrolling up holds position while new rows arrive. Resume returns to the latest line.
- [manual] Verify real follow and cancellation against a disposable cluster. A denied pods/log request leaves the Pod table usable.

UX:
- Flow — Show Logs, ⌘L, row action or Logs tab → Live → Pause or scroll up → Resume. Back closes the detail.
- Surface — Full-width tab with source pickers and a persistent stream footer.
- States and words — “Waiting for output”, “No running Pods”, “3 of 4 streams connected” and “Reconnect” distinguish silence from failure. A counter shows unseen lines while paused.
- Access — Help “Show logs for this workload (⌘L)”. Announce connection changes without speaking every line. Preserve keyboard selection during bursts.

Status: doing

### S-007 Inspect the previous container instance

I can find the last crash even after the container has restarted.

Screens: Previous Logs, Previous Logs Unavailable  
Depends: S-006  
Acceptance:
- [unit] Request previous logs for exactly one Pod UID and container, including init containers. Clear Previous after any source change.
- [self] An unavailable instance explains the limit without substituting current logs. Returning to Live resumes only the chosen scope.

UX:
- Flow — Select one container → Previous → read output → Live to return.
- Surface — Inline instance selector beside the selected source.
- States and words — “Loading previous logs…”, “Previous logs are unavailable” or “Previous” with the source. Limit oversized responses with a visible notice.
- Access — Expose the selected instance and reason when disabled. Help “Show the previous instance of this container”.

Status: doing

### S-008 Filter incoming log lines

I can narrow the live view to messages containing a phrase and to the relevant sources.

Screens: Filtered Logs, No Matching Lines  
Depends: S-006  
Acceptance:
- [unit] Match a case-insensitive literal across buffered and arriving messages. Treat quotes and punctuation as text. Combine with Pod and container selections.
- [self] Merge overlapping Pod snapshots in timestamp order. Check that the first incoming match appears after an empty result. Resume jumps to the latest match even if only unrelated lines arrived during Pause. Scrolling up holds the reading position while matching rows continue to arrive.
- [self] Typing never opens a remote search. Clearing Filter restores retained context. Keep scrolling responsive under the specified sustained load.

UX:
- Flow — Filter or ⇧⌘F → type → matching lines update → Escape clears. Source pickers stay unchanged.
- Surface — Inline field on the stream, with a matching count.
- States and words — “Filter messages”, “No matching lines” and Clear Filter. Keep a disconnected or partial-stream notice visible even with no matches.
- Access — Announce a settled match count. Help “Filter loaded and incoming messages (⇧⌘F)”.

Status: doing

### S-009 Find and copy a log entry

I can jump between matches, inspect structured output and copy the original text.

Screens: Find in Logs, Log Entry Inspector  
Depends: S-008  
Acceptance:
- [self] Find highlights without hiding adjacent rows. Next and Previous wrap through matches. Opening a multiline or JSON entry preserves scroll position and any active filter.
- [unit] Copy returns selected text or the complete original entry without display formatting. Invalid JSON remains readable as text.
- [snap] Long lines wrap on request. The inspector shows timestamp, source and payload without displacing the table.

UX:
- Flow — ⌘F → enter text → ⌘G or ⇧⌘G → Show Payload → ⌘C → Escape returns to the selected line.
- Surface — Standard Find bar and an inspector for the full selected entry.
- States and words — “No matches”, “2 of 6” and “Entry is no longer in the buffer”. Keep an open inspector stable while new rows arrive.
- Access — Label match position and selection without color. Use “Copy selected text or entry (⌘C)” as help.

Status: doing

## M2 · GKE history

### S-010 Connect Cloud Logging

I can associate a GKE context with the right Google account and logging destination.

Screens: Connect Cloud Logging, Account Mismatch  
Depends: S-001, S-006  
Acceptance:
- [self] Confirm account, project, location and cluster independently of the context alias. Reject a known endpoint mismatch. Distinguish an unavailable CLI, wrong account, expired login, missing quota project and denied Logging permission.
- [manual] Authorize via existing Google Cloud CLI credentials. Change the active CLI account and confirm that the saved binding cannot silently switch identities. Neither tokens nor log entries persist locally.

Status: doing

### S-011 Search retained workload output

I can search recent or older GKE logs by phrase, time range and container.

Screens: [ECS logs](../ecs-screenshots/service-logs.png), [History](screens/history.svg)  
Depends: S-010  
Acceptance:
- [unit] Build a bounded entries.list query with project, location, cluster, namespace, resource type and verified workload scope. Escape quotes, backslashes and operators. Match textPayload and jsonPayload.message. Time-zone changes and daylight saving boundaries preserve the UTC interval.
- [self] Only Return or Search History submits. Changing scope cancels stale work. Search across revisions by default. Display account and scope, and keep Live usable when Logging access fails.

Status: doing

### S-012 Recover logs at zero replicas

I can find an entry from a Pod that no longer exists.

Screens: [History at zero](screens/history.svg), Limited Coverage, Confirm Namespace Search  
Depends: S-011  
Acceptance:
- [manual] In a disposable GKE project, confirm ingestion of a known message, scale to zero, relaunch and retrieve it using a stable workload label set. An unrelated similarly named workload is excluded.
- [self] If labels collide, are missing or changed across revisions, explain the coverage. Offer known Pod names with limitations or a clearly confirmed namespace search. Never infer ownership from a name prefix or silently broaden scope.
- [snap] Distinguish zero matches from denied access, uncertain collection, limited coverage and a missing live source. Keep a deleted Pod’s name and container visible.

Status: doing

### S-013 Continue an incomplete search

I can load older entries without losing the line I am reading.

Screens: Search Progress, Partial Results, Load Older  
Depends: S-011  
Acceptance:
- [unit] Freeze query bounds and sort newest first. An empty page with a continuation token remains incomplete. Continue within a bounded request budget, then offer Load Older. Never drop distinct entries merely because timestamps or messages match.
- [self] Preserve the scroll anchor on append. Cancel, expired tokens and throttling retain received entries and name the partial state. Back off on quota errors and discard responses from superseded requests.

Status: doing

### S-014 Inspect the source of a history result

I can open a matching log entry, inspect its source and return to the same search.

Screens: History Entry, Retained Pod Metadata  
Depends: S-009, S-012, S-013  
Acceptance:
- [self] Reuse Find, wrap and Copy for loaded history. Show retained metadata when identity cannot be verified. Never open a different live Pod with a reused name as if it were the same source.
- [self] Switching Live → History within the same workload restores query, range and scroll position. Changing identity or scope clears sensitive results.

Status: doing

## M3 · Monitoring and safe actions · Mac v1

### S-015 Trace a rollout

I can compare the current template with earlier revisions and see which Pods are changing.

Screens: [Deployment history](../ecs-screenshots/service-deployment-history.png), Rollouts, Revision Pods  
Depends: S-004, S-005  
Acceptance:
- [unit] Use owned ReplicaSets, observed generation, conditions and template changes. Cover overlapping sets, a scaling-only change, missing revision annotations and pruned history.
- [snap] Show images, available revision numbers, strategy, ready and updated counts, and a stalled reason. Show Pods filters by ReplicaSet UID. No fabricated completion time appears.

Status: doing

### S-016 Read related events

I can inspect recent scheduling, image and readiness failures for this workload.

Screens: Events, Events Unavailable  
Depends: S-005  
Acceptance:
- [unit] Match the involved object UID to the Deployment, its ReplicaSets or Pods. Exclude old objects with reused names. Order by available event time and preserve repeat counts.
- [snap] Distinguish empty, limited retention and denied access. Opening a warning identifies the object and full message.

Status: doing

### S-017 Check resource use

I can see the available CPU and memory measurements alongside readiness.

Screens: [Health and metrics](../ecs-screenshots/service-deployment.png), Partial Metrics  
Depends: S-005  
Acceptance:
- [unit] Normalize CPU and memory units. Sum only matched Pod samples and show coverage, sample time and missing data. No missing value becomes a zero.
- [self] A cluster without the resource metrics API or with denied access still shows readiness and events. Fetch samples only while the relevant view is active.

Status: doing

### S-018 Review the target of a change

I can verify the exact context, namespace, identity and Deployment before sending a write.

Screens: Actions, Review Change, Target Changed  
Depends: S-004, S-015  
Acceptance:
- [self] Resolve capability for the exact verb and resource. Disable a denied or unverified action with a reason. Block changes for stale sessions. Show server, context, namespace, resource kind, name, identity source and effect. Cancel sends no mutation.
- [unit] Re-read the target and compare UID and version before submit. Scope or identity changes invalidate the review. Conflicts require a fresh review. Duplicate clicks send once. A transport timeout triggers observation and reconciliation, never an automatic second write.
- [manual] Exercise denial after a successful access review and recreation under the same name on a test cluster.

Status: doing

### S-019 Restart a rollout

I can restart the selected Deployment and observe the replacement Pods.

Screens: Restart Rollout, [Rollouts](../ecs-screenshots/service-deployment-history.png)  
Depends: S-018  
Acceptance:
- [unit] Change only the Pod template restart annotation with concurrency protection. Preserve other annotations, image and replica count. Prevent a misleading restart for paused or zero-replica Deployments.
- [manual] Confirm on a disposable workload and observe a new generation and replacement Pods. Distinguish accepted, progressing, stalled, completed and superseded outcomes. Do not delete Pods directly.

Status: doing

### S-020 Scale a Deployment

I can change the desired replica count and see when the new count is ready.

Screens: Scale, Scale to Zero, Autoscaler Managed  
Depends: S-018  
Acceptance:
- [unit] Accept a valid nonnegative integer change within API limits. Reject invalid or unchanged input. Verify the autoscaler target and permissions. Block managed or uncertain ownership. Use a versioned update to deployments/scale.
- [snap] Review old and new counts. Zero explicitly warns that no replicas will serve traffic. Explain that another controller can revert a manual change.
- [manual] Scale up, down, to zero and back in a disposable namespace. Verify actual counts, a concurrency conflict and a denied request. No scale-only change appears as a new template revision.

Status: doing

## M4 · Google sign-in and discovery

### S-021 Sign in with Google

I can authorize kdeck from a clean Mac without installing command-line tools.

Screens: Add Google Account, Sign-in Canceled, Sign Out  
Depends: S-010  
Acceptance:
- [manual] Use a registered native client, browser-based authorization and required scopes. Test refusal, refresh, account change and revocation. Sign-out clears app-owned secrets, stops streams and invalidates affected reviews.
- [self] Existing CLI-backed connections remain independent. Store app-owned long-lived secrets in Keychain only.

UX:
- Open Connect to GKE from the sidebar, File menu or start screen. The account sheet launches the system browser and keeps cancellation and errors next to Sign in with Google. Sign Out returns to the first step.

Status: implemented, pending live verification

### S-022 Pick a Google project

I can search the projects available to my account or enter a known project ID.

Screens: Google Projects  
Depends: S-021  
Acceptance:
- [self] Page through accessible projects, distinguish display name from ID and ignore results for a previous account. Restricted discovery offers manual ID entry without assuming access.

UX:
- The same sheet shows account, project display name and ID. Filter locally or enter a project ID even if discovery failed. Cancel returns to the original connection.

Status: implemented, pending live verification

### S-023 Connect a discovered GKE cluster

I can select a zonal or regional cluster and reach the same overview and logs.

Screens: GKE Clusters, Network Unavailable  
Depends: S-022, S-014, S-018  
Acceptance:
- [manual] Discover across locations, resolve endpoint and CA and open Workloads and History with no kubeconfig or helper. Check duplicate cluster names, partial location results and a restricted endpoint.
- [self] Distinguish discovery denial, network routing, Kubernetes access and Logging access. Preserve working capabilities when one is unavailable.

UX:
- Choose a cluster by name and location. Projects goes back. Partial locations and VPN guidance stay visible. A successful connection opens Workloads.

Status: implemented, pending live verification

## M5 · iPhone

### S-024 Inspect a workload on the phone

I can choose a reachable cluster and inspect a workload without my Mac.

Screens: Phone Connections, [Phone Workloads](screens/iphone.svg), Health  
Depends: S-023, S-016, S-017  
Acceptance:
- [manual] On a physical phone, authenticate independently, open a workload and inspect Pods, events and rollouts with larger text and VoiceOver. Compare identity and counts with the same test data on Mac.
- [self] Use the S-002 namespace fixture on iPhone. Verify the same ordering before and after filtering, including when a system namespace is selected.
- [self] Cancel current work on suspension and refresh on foreground. Explain VPN or Mac-loopback limits without marking the workload unhealthy.

UX:
- Choose a connection or Explore Sample Cluster, then tap a Deployment. A navigation stack preserves the list. The namespace sheet keeps a draft while filtering. VoiceOver gets status words, counts and selected states.

Status: implemented, pending live verification

### S-025 Investigate logs on the phone

I can use Live and History with touch controls while away from my desk.

Screens: [Phone Logs](screens/iphone.svg), Filters, Entry  
Depends: S-024, S-014  
Acceptance:
- [manual] Reach Logs in one tap from workload detail. Repeat the zero-replica search, inspect the source and copy a message. Reopen after backgrounding with time coverage and reconnect state visible.

UX:
- Tap Logs, choose Live or History and use Filters for scope. A sheet shows the source, complete message and copy actions. UTC, query interval, errors and source coverage stay visible.

Status: implemented, pending live verification

### S-026 Review a mobile action

I can restart or scale from a phone without relying on a hidden gesture.

Screens: [Phone Review Change](screens/iphone.svg), Progress  
Depends: S-024, S-019, S-020  
Acceptance:
- [manual] Exercise both actions on a test cluster. Show the full target, impact and observed outcome. Interrupt the confirmation with a network or identity change and require fresh review.

UX:
- Actions opens a scrollable review with identity, destination and impact. Scale to zero needs separate acknowledgment. Interruptions cancel review. Rollouts shows current evidence after submission.

Status: implemented, pending live verification

## M6 · Resource monitoring

### S-027 Inspect cluster nodes and historical resource usage

From Workloads, inspect current usage across the cluster and trace a spike to a node. From Health, compare a Deployment or Pod with its requests, limits and retained ReplicaSets.

- Read Kubernetes inventory and metrics independently. Keep partial coverage visible. Never treat missing data as zero.
- Use the shared `MetricsHistoryProvider` for CPU cores and memory bytes. Support a bounded custom period, reporting counts and gaps. Cancel obsolete requests and keep node scope independent of namespace filters.
- Verify with the sample cluster, paginated responses, denied permissions, missing resources, late responses, cross-cluster labels and scale-to-zero.

**UX**

- Choose Nodes from Workloads and select a row with history. Back restores the workload filter. Expand Usage history in Health and pick a Pod or all Pods. Keep both charts aligned during hover or touch. Search node or Pod names by suffix. Show the full name separately and keep the selected source when changing the time range. If a reference series fails, keep successful readings visible.
- Keep loading, empty, unavailable and partial states inline. Retry without leaving the screen. The Mac shortcut is ⇧⌘N. Show named controls for the time period and source and readable values alongside charts.

## M7 · StatefulSets in Workloads

### S-028 Find a StatefulSet in Workloads

I can see the StatefulSets in my selected namespaces as soon as I open Workloads.

Screens: Mixed Workloads, Phone Mixed Workloads, Partial Workloads, Workload Commands
Depends: S-003, S-018, S-024
Acceptance:
- [unit] List and watch `apps/v1` StatefulSets independently from Deployments per scope. Handle list-only access, expiry, cancellation and late responses. Check All Namespaces access per kind.
- [unit] Join Pods by namespace and controlling UID, directly for StatefulSets and through ReplicaSets for Deployments. Isolate selection by connection, kind, namespace and UID even when controllers share a name.
- [self] Deny either controller list in one namespace. Keep other results usable, name the gap and never report a complete empty list. Denying ReplicaSets alone leaves StatefulSet coverage intact.
- [self] With both kinds named ledger, select the StatefulSet. Menus, keyboard, phone actions and direct review calls cannot issue a restart or scale. Switching kinds invalidates a pending review. Deployment actions still pass S-019 and S-020.
- [snap] Show the name followed by namespace and kind, with one-click or one-tap access to Health and Logs. Keep long names distinct on a narrow Mac and at large text sizes on iPhone.

UX:
- Open Workloads → choose a named row for Health or its Logs action → Back. Keep namespace and kind together in each row. Announce both and identify unavailable kinds inline. StatefulSets are read-only.

Status: implemented, pending live verification

### S-029 Filter Workloads by kind

I can narrow the list to StatefulSets and get back to all kinds without changing my namespaces.

Screens: Workload Kind Menu, Phone Workload Filters, Filtered Workloads, Workloads Empty
Depends: S-028
Acceptance:
- [self] Start with All kinds. Combine kind, rollout and text filters locally. Back restores filters, selection, sort and scroll position. Changing kind starts no new watches.
- [unit] Compute summary counts for the selected namespaces and kind. Search and rollout filters affect the visible count. Count a failing controller once even if two Pods fail. Distinguish stale or missing counts from zero.
- [snap] Show Workloads, Replicas ready, Needs attention and Unready Pods. Distinguish no matches, no resources and restricted access. Keep the kind picker reachable by keyboard and VoiceOver.
- [manual] Repeat the [responsiveness checks](PLAN.md#how-to-measure-snappy) with 1,000 mixed rows, including a delayed controller response. A slow watch or history request must leave tab switches responsive.

UX:
- Use the inline All kinds picker on Mac or Filters on iPhone. Combine it with rollout and text search. Clear filters from an empty result. Preserve the selection on Back and expose the filter names to VoiceOver.

Status: implemented, pending live verification

### S-030 Diagnose an unready StatefulSet replica

I can open ledger-2 to see which container is failing and what Kubernetes reported about it.

Screens: StatefulSet Health, StatefulSet Pods, StatefulSet Events, Phone StatefulSet Pod
Depends: S-028, S-005, S-016, S-017
Acceptance:
- [unit] Use the requested start ordinal and replica count. Sort numbered Pods numerically, including 9 before 10. Distinguish missing, terminating and unobserved Pods. A denied Pod list cannot prove a Pod is missing.
- [self] Show current readiness, restart reason, node, container image, referenced claims and current CPU and memory where available. Limit events to the set and owned Pods by UID. Replacing ledger-2 drops its old live details.
- [snap] Keep health usable when metrics or events are denied. Show the governing Service name and claim references from the spec without asserting storage or database health.

UX:
- From Health, open Pods to inspect one replica. Show missing numbers only with complete Pod coverage. Keep the node, claims and last exit selectable beside container details.

Status: implemented, pending live verification

### S-031 Explain a StatefulSet rollout

I can tell why some Pods still use an older revision.

Screens: StatefulSet Rollouts, Partitioned Update, Manual Update, Phone StatefulSet Rollouts
Depends: S-030, S-015
Acceptance:
- [unit] Use observed generation, readiness, current and update revisions, update strategy and per-Pod revision evidence. Cover a pending generation, a rolling update, an incomplete update with an unready Pod, a completed update and confirmed scale-to-zero.
- [unit] A healthy partitioned set with intentionally older Pods and an OnDelete set awaiting replacement do not count as stalled. Expose actual readiness failures independently. Unknown strategies show the reported value without assuming completion.
- [self] Open a revision to see its Pods. Fetch retained ControllerRevisions only on demand and verify the owner. Missing access or pruned history preserves current status and never displays an empty ReplicaSet list.
- [snap] Show the update strategy, partition when present and which ordinals still have the older revision. Keep the same five tabs and avoid adding any Pod deletion control.

UX:
- Open Rollouts → choose a revision → Show All Pods to clear. Explain manual and partitioned updates alongside readiness. Show the current evidence and a retry inline if history fails.

Status: implemented, pending live verification

### S-032 Follow a StatefulSet through Pod replacement

I can watch live output while a replica is replaced under its old name.

Screens: StatefulSet Live Logs, Replaced Pod, Phone StatefulSet Logs
Depends: S-030, S-006, S-007, S-008, S-025
Acceptance:
- [self] All Pods follows new owned sources once. Preserve text filtering, pause state and stream limits. Stop the old stream and discard late messages when the UID changes.
- [self] A single-Pod selection reports replacement and offers the new Pod explicitly. Reset Previous on source change. Previous refers only to the earlier container instance within one Pod.
- [manual] Repeat on a disposable cluster without Google access. Confirm the direct Logs action, filtered live updates and a visible reconnect gap on both clients.

UX:
- Follow All Pods or choose one Pod. If its identity changes, explain the interruption inline and offer the replacement explicitly. Preserve live filtering and pause.

Status: implemented, pending live verification

### S-033 Search retained StatefulSet logs

I can find a message from a removed replica after the set scales to zero.

Screens: StatefulSet History, History Scope, Phone StatefulSet History
Depends: S-032, S-012, S-013, S-014
Acceptance:
- [unit] Bound searches by Google project, location, cluster, namespace, interval and resource type. Match the complete escaped set name followed by a numeric ordinal. Include retired ordinals and exclude ledger-canary-2, other namespaces and records before the known set creation time.
- [self] Show when the search uses Pod names and may span replacements. If scope is ambiguous, offer an explicit narrower search. Never silently search a whole namespace. Preserve bounds during pagination and drop late results after selection changes.
- [manual] On test GKE, find a known line after scale-to-zero and relaunch. Check a similarly named sibling, a recreated set and denied Logging access. Live remains usable when Pods return.

UX:
- Choose History → Workload → Search. Describe name reuse and time bounds above the results. Keep permission failures and the narrower Pod option in the same view.

Status: implemented, pending live verification

### S-034 Compare usage across StatefulSet replicas

I can use Health to compare CPU and memory for the set and one numbered Pod over time.

Screens: StatefulSet Usage History, Partial StatefulSet History, Phone StatefulSet Usage
Depends: S-030, S-033, S-027
Acceptance:
- [unit] Give MetricsHistoryProvider a StatefulSet target independent of ReplicaSets. Apply the same name, lifetime and scope checks as S-033, including retired ordinals, long names and sibling controllers. Exclude samples that conflict with known ownership.
- [self] Keep name-based history distinct from current Pod identity. Show reporting coverage and gaps. Missing limits, denied history or a slow provider leave current readings and navigation usable. Cancel obsolete queries on scope change.
- [manual] Compare set totals and a single ordinal against Cloud Monitoring over the same GKE interval on Mac and iPhone. Repeat the M6 Deployment and node comparisons for regression coverage.

UX:
- Expand Usage history in Health and select an ordinal or All Pods. Show replacement scope, units, reporting gaps and retry inline. The compact layout preserves long source names.

Status: implemented, pending live verification

## M8 · DaemonSets on eligible nodes

### S-035 Check DaemonSet coverage

I can tell whether a node agent is ready everywhere Kubernetes expects it to run.

Screens: Mixed Workloads with DaemonSets, DaemonSet Health, Phone DaemonSet Health
Depends: S-029, S-031
Acceptance:
- [unit] Watch DaemonSets independently. Use desired scheduled, ready, updated, unavailable and misscheduled node counts. Distinguish zero eligible nodes from scale-to-zero. Join owned Pods directly.
- [snap] All kinds includes DaemonSets. Show 8 of 9 eligible nodes ready in a 12-node cluster. Keep node counts out of replica totals, including in the mixed summary. Show no restart or scale controls.
- [self] Denying DaemonSet access preserves other kinds. Denying Nodes access preserves the reported DaemonSet counts.

Status: todo

### S-036 Investigate a gap in node coverage

I can follow an unhealthy agent to its assigned node and see the evidence for the failure.

Screens: DaemonSet Pods, DaemonSet Events, Node Detail, Phone DaemonSet Pods
Depends: S-035, S-032, S-027
Acceptance:
- [self] Open an owned Pod’s events, logs and available resource readings. Follow its node to Nodes and return to the same selection and namespaces.
- [unit] During a surge, two Pods on one node cannot count as two ready nodes. Never assign a missing replica to a specific node without evidence.
- [snap] Show an unassigned Pod or an unexplained coverage gap with the available scheduling events. Restricted node access leaves Pod inspection available.

Status: todo

## M9 · Jobs and CronJobs

### S-037 Inspect a Job run

I can open Runs from Workloads and see which attempts succeeded or failed.

Screens: Runs, Job Detail, Phone Runs
Depends: S-028, S-030
Acceptance:
- [unit] Read Jobs from `batch/v1` in the active namespaces. Associate Pods by controlling UID. A failed attempt during a retry does not mark the entire Job failed.
- [self] Open Runs on demand and return to the same Workloads filters. Completed Jobs never contribute to replica or unready Pod counts.
- [snap] Show completions, elapsed time, active attempts, terminal conditions and suspension where reported. Explain missing Pod evidence.

Status: todo

### S-038 Find a CronJob’s last failed run

I can open a schedule and choose a particular execution.

Screens: CronJob Runs, Suspended Schedule, Phone CronJob Runs
Depends: S-037
Acceptance:
- [unit] Group Jobs once by CronJob owner UID. Preserve standalone Jobs and distinguish unresolved ownership from an unscheduled Job. Cover overlapping runs and a recreated schedule with the same name.
- [self] Show the schedule, configured time zone when present, last scheduled time, last success and retained executions. Denied CronJob access leaves readable Jobs visible.
- [snap] Distinguish suspension, no retained runs and a failed execution. Avoid inventing a next execution time or claiming complete history.

Status: todo

### S-039 Read the failed attempt’s output

I can go directly from a failed run to the logs for that attempt.

Screens: Run Logs, Missing Run Logs, Phone Run Logs
Depends: S-038, S-033
Acceptance:
- [self] Read available Kubernetes logs from the chosen Pod and container. Keep concurrent Jobs, retries and later scheduled runs separate. Back restores the selected run.
- [manual] Find a known test failure in Cloud Logging after its Pod is removed when exact source evidence survives. If attribution is unavailable, explain the gap and never broaden to other runs automatically.

Status: todo

## Later

- Review StatefulSet restart and scale separately with strategy, availability, autoscaler and claim retention checks. Keep manual Pod deletion and storage changes outside the inspection milestones.
- Explore standalone Pods, network Services, ingress, custom resources and Prometheus-compatible history providers.
- Revisit rollback, image changes, terminal access, port forwarding and simultaneous multi-cluster views separately.

## Dropped

- ECS-specific billing, identifiers, launch type filters, service creation, task stopping, alarm setup and deployment circuit breakers.
- General YAML editing, bulk destructive operations and cloud administration in the first release.
- kdeck accounts, team workspaces, hosted sync, telemetry and AI analysis of operational logs.
