# kdeck

A native Mac and iPhone app for an engineer moving from ECS to Kubernetes who wants to check a workload, find the relevant log lines and act without opening the cloud console.

## Replaces

Routine trips through the GKE console, Logs Explorer and separate terminal sessions. Keep the familiar ECS journey from cluster overview to workload detail.

## Main jobs

1. See which workloads need attention in a local or GKE cluster, then inspect Pods, events and rollout progress.
2. Follow current containers with live filtering or search retained GKE logs across a workload, including after scale-to-zero.
3. Restart a rollout or scale a Deployment, verify the target and watch the result.

## Data

- **Connection** holds context, endpoint, credential reference, namespace and optional Google project, location and cluster binding.
- **Workload** holds kind, UID, name, template, desired count, status and retained revisions.
- **Pod** holds owner, readiness, containers, restarts, reasons and available metrics.
- **Log entry** holds source, time, Pod, container, optional severity and original payload.

## Shape and system hooks

One SwiftUI sidebar window. Start with local kubeconfig and existing Google Cloud CLI credentials. Connect directly to Kubernetes and Cloud Logging. Remember nonsecret navigation preferences locally. Use Keychain for app-owned credentials. Live data requires a reachable endpoint. No kdeck account or sync service.

## Reference and look

Use the [five ECS references](screens/INDEX.md) for compact summaries, stable detail tabs and readable tables. Use native Mac controls, system accent, light and dark appearances and keyboard navigation. Scope and freshness stay visible.

## Release boundary

The first usable build covers read-only inspection and live logs. Mac v1 adds historical search, monitoring, restart and scale. M4 adds Google sign-in with project and cluster selection. M5 brings the shared Swift workflows to iPhone. M6 adds cluster-wide node usage and GKE resource history on both devices.

**Proposed next milestones.** M7 shows StatefulSets alongside Deployments by default, including logs and usage history. M8 adds DaemonSet coverage by eligible node. M9 groups Jobs and CronJobs under Runs. Keep restart and scale specific to Deployments while the new kinds are read-only. See the [release checks](PLAN.md#delivery-sequence).

**Proposed defaults** are macOS 26+, a directly distributed Mac build, Deployment-first coverage and provisional bundle ID `com.michal.kdeck`. Keep the display name lowercase.

## Outside v1

- General resource editing, deletion, rollback, shell access and port forwarding.
- Full resource inventory, ingress and custom resource browsing, historical metrics and audit storage.
- Mobile UI, multi-cluster dashboards, billing and collaboration features.

[Product plan](PLAN.md) · [Stories](STORIES.md) · [Terminology](GLOSSARY.md)

## Design plan

Use one sidebar window. Choose a connection, scan Workloads, then open a Deployment in the same window. Back restores the list, filter and sort order. Keep the scope visible. Use a native toolbar switcher for the five workload views and the [command map](screens/INDEX.md#command-map) for keyboard access.

Aim for a calm view of active work. A click on a workload opens Health. Its Logs button goes directly to output. Show the difference between no workloads, no matches, and missing access. When resource measurements are unavailable, explain why in the space where the charts would appear.
