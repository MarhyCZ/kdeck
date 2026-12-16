# From ECS to kdeck

These five supplied dark-mode captures define the reference. The filenames link to the original local files, which contain private operational data. No console login or new captures are needed. Menu contents and interactions absent from the images are unspecified. The Mac commands below are proposals.

## 01 · [Cluster overview](../../ecs-screenshots/cluster-overview.png)

**Observed.** A cluster breadcrumb and last-updated control sit above a compact grid of identity, status, service, task and instance counts. A tab strip leads to a searchable table. Each service row pairs desired versus running progress with the last deployment outcome. Several rows show zero desired and some show partial progress even after a completed deployment.

**In kdeck.** Choose a context and namespace, then land on Workloads. Show last sync and counts for the visible resource scope. Keep Name, Ready, Rollout, Restarts and Image visible first. Sort by trouble or name. Move long identifiers to the inspector. Preserve filters and selection on Back. Readiness is independent of the last rollout. S-001–004, S-018.

## 02 · [Service health](../../ecs-screenshots/service-deployment.png)

**Observed.** Despite the filename, the selected tab shows health and metrics. The persistent strip contains status, task counts, revision and rollout outcome. Two large CPU and memory plots are empty, alongside time controls, deployment markers and load balancer information.

**In kdeck.** Open a workload on Health. Keep its header across tabs. Show readiness, latest reason and recent restarts, then CPU and memory samples if available. Replace unavailable plots with one line explaining coverage. M6 adds historical charts. Load balancer analysis remains deferred. S-004, S-016–017, S-027.

## 03 · [Service tasks](../../ecs-screenshots/service-tasks-pods.png)

**Observed.** The same summary stays visible. Task filters sit over a wide table with identity, desired and last state, revision, health, host and timestamps. Copy controls and a Stop menu accompany selection.

**In kdeck.** The Pods tab shows Pod, readiness, reason, restarts, node and age. Select a row to inspect regular and init containers, last exit and image. Open logs with that selection. A controller can replace an individual Pod, so the management menu operates on the Deployment. S-005–007, S-019–020.

## 04 · [Service logs](../../ecs-screenshots/service-logs.png)

**Observed.** A service with zero desired tasks still shows thousands of historical matches. The controls combine a phrase, container, one-hour range, live tail and a way to continue an incomplete search. The table gives most width to the message, with timestamp, task and container alongside.

**In kdeck.** Keep Logs one action away from a workload. Offer Live and History in the same place. Keep message width, source attribution and the time zone visible. Replace page numbers with Load Older and an explicit coverage line. Find highlights, Filter hides rows locally and Search History submits a bounded cloud query. S-006–014.

## 05 · [Deployment history](../../ecs-screenshots/service-deployment-history.png)

**Observed.** A latest-deployment timeline and monitoring summary sit above source and target revisions, task counts, strategy and configuration. Rollback and action logs are visible.

**In kdeck.** Rollouts shows progress, available revisions, image changes, strategy and links to matching Pods. Events shows related warnings and timestamps. A retained ReplicaSet is evidence for one revision. A complete audit timeline, circuit breaker and automatic rollback cannot be inferred. S-015–016, S-019.

## Proposed layouts

The [Mac overview](workloads.svg), [GKE history](history.svg) and [iPhone flow](iphone.svg) use invented data. They show the information hierarchy and navigation decisions for S-003, S-011–014 and S-024–026. Native controls will follow the platform’s current appearance.

## Navigation map

| Starting point | Destination |
| --- | --- |
| Sidebar context → [namespace picker](namespaces.svg) | All Namespaces when allowed, then user namespaces, then System. Search preserves group order and checked names. Apply sets the selection. |
| Context → Cluster Details | Connection, endpoint, Kubernetes version and optional cluster-wide node readiness |
| Workload row → Click once or press Return | Health, with Pods, Logs, Rollouts and Events alongside |
| Workload row → Show Logs | Logs across that workload, even at zero replicas |
| Pods → container → Show Logs | Live scoped to the selection, with Previous available if applicable |
| Rollouts → revision → Show Pods | Pods for the selected ReplicaSet or StatefulSet revision (M7) |
| Logs → source → Show Pod | Existing Pod or retained metadata if it has disappeared |
| Deployment → Actions | Restart Rollout… or Scale… with target review |
| Workloads → All kinds (M7) | Filter the same list to Deployments or StatefulSets. M8 adds DaemonSets. |
| Workloads → Runs (M9) | Jobs and CronJobs in the selected namespaces, then execution → attempt → logs |
| Back | Previous scope, filter, selection and scroll anchor |

## Command map

The health screenshot shows a console-wide Option-S search hint. The captures do not establish other shortcuts. kdeck uses standard Mac commands where possible. Menu items that change a cluster only open a review step.

| Proposed Mac menu | Shortcut | Other entry |
| --- | --- | --- |
| File → Open Kubeconfig… | ⌘O | Empty state or sidebar |
| View → Choose Context / Choose Namespaces | ⌘K / ⇧⌘K | Sidebar / toolbar |
| View → Refresh / Back | ⌘R / ⌘[ | Toolbar |
| Edit → Find / Find Next / Find Previous | ⌘F / ⌘G / ⇧⌘G | Focus local list search or find in loaded log rows |
| Workload → Show Logs | ⌘L | Row action, context menu, Logs tab |
| Logs → Filter / Search History | ⇧⌘F / Return in history field | Logs controls |
| Logs → Pause or Resume / Load Older | Buttons or menu | Stream footer / history footer |
| Edit → Copy | ⌘C | Selection or context menu |
| Workload → Restart Rollout… / Scale… | Menu navigation | Actions menu, no one-key mutation |

## Data model inferred from the screens

| ECS concept | Closest kdeck concept | Important difference |
| --- | --- | --- |
| Cluster | Connection to a Kubernetes cluster | A context also chooses credentials and may specify a namespace. Multiple contexts can target one cluster. |
| Service | Workload, initially a Deployment | Kubernetes Service is a network endpoint. It can select Pods from different workloads. |
| Task | Pod with one or more containers | Phase, readiness and individual container status can disagree. |
| Task definition revision | Pod template, images and retained ReplicaSet revision | No global revision catalog. A scale change creates no new template. |
| Deployment | Rollout of a Deployment | The Deployment persists across rollouts. |
| Task log stream | Pod, container and instance, plus source and timestamp | Local history is limited. Cloud history can outlive the Pod. |

See the [source notes](../research/kubernetes-and-gke.md) and [backlog](../STORIES.md).
