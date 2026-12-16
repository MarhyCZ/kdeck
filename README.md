# kdeck

A native macOS 26+ and iPhone (iOS 18+) client for monitoring Kubernetes Deployments and StatefulSets, reading live and historical logs, and reviewing Deployment restart and scale changes.

## Start

Open [dist/kdeck.app](dist/kdeck.app) after building. Choose **Explore Sample Cluster** for an offline, read-only walkthrough. Select **checkout** to inspect a stalled rollout. Open **Logs** on **invoice-worker**, choose **History** and search for `invoice retry` to see results from a scaled-to-zero worker.

## StatefulSets

**Workloads** opens with **All kinds**. Choose **StatefulSets** beside the rollout filter on Mac or under **Filters** on iPhone. The summary follows the selected namespaces and kind. Search and rollout filters narrow the rows.

In **Explore Sample Cluster**, open **ledger → Pods → ledger-2** to inspect a failing container, its node and its claim. Compare **cache → Rollouts** to see a healthy partitioned update. Try **archive → Logs → History** for retained logs after scale-to-zero.

- StatefulSets are read-only. Health shows the governing Service and claim references. Rollouts distinguishes rolling updates, partitions and manual replacement with OnDelete. Kubernetes readiness alone cannot establish database health.
- kdeck requests list and watch access for `statefulsets.apps` and Pods in the selected namespaces. Opening Rollouts requests the list of `controllerrevisions.apps`. If access is denied, current revision labels remain available. Deployment and StatefulSet permissions are independent.
- Live output follows the current Pod identities. If a selected Pod is replaced, choose its replacement to continue. **Previous** refers to a previous container instance within one Pod.
- GKE log and usage history match numbered Pod names within the set’s known lifetime. They can span replacements and include removed replicas. Known conflicting owners are excluded. If the creation time is unavailable, an earlier set with the same name can appear.

## Connect to GKE on either device

1. Open **Connect to GKE**. The app prefills the registered iOS client ID for kdeck. A previously saved ID takes precedence. In [Google Auth Platform](https://console.cloud.google.com/auth/clients), use the **iOS** client type for both Apple platforms with the bundle ID displayed in the app (default `com.michal.kdeck`). [Google’s Apple client setup](https://developers.google.com/identity/sign-in/ios/start-integrating) describes this registration. Configure the consent audience, include your test account if required, and enable the Cloud Resource Manager, Kubernetes Engine and Cloud Logging APIs for the relevant projects. Never paste a client secret or token.
2. Choose **Sign in with Google**. The system browser requests OpenID, email and Google Cloud access. kdeck uses the [installed app authorization code flow with PKCE](https://developers.google.com/identity/protocols/oauth2/native-app). The refresh credential goes into the local Keychain. The public ID and last cluster selection are local preferences. Sign in separately on each device.
3. Search projects by name or ID. If listing is restricted, type a project ID and choose **Find Clusters**. Check the region or zone before choosing a cluster. **Reconnect** fetches current endpoint information for the last cluster on that account. The selected identity is used for discovery, Kubernetes, Cloud Logging and Cloud Monitoring. Private control planes may require a VPN. Choose **Namespaces** if workloads live outside `default`.
4. To change accounts, open **Connect to GKE → Sign Out** and sign in again. Sign Out clears kdeck’s saved sign-in on this device. Existing CLI connections and browser sessions stay separate. You can also remove the Google grant in [Google Account connections](https://myaccount.google.com/connections).

## Nodes and usage history

From **Workloads**, choose **Nodes** (⇧⌘N on Mac) for the entire cluster. The namespace picker applies to workloads. Readiness, node pools and capacity use the Kubernetes node inventory. Current CPU and memory use the [resource metrics API](https://kubernetes.io/docs/tasks/debug/debug-cluster/resource-metrics-pipeline/). Each requires independent cluster-wide list access to `nodes` in the core or `metrics.k8s.io` API group. Readings refresh every 30 seconds while open. Percentages use the total machine capacity of nodes reporting that resource. Missing readings stay blank.

Select a node with history, or open a workload and expand **Health → Usage history**. Tap the source button to search by full name or suffix. The full selected name appears below the controls. If the source has no readings in another period, choose **Show all nodes** or **Show all Pods** to return to the total. Choose 1h, 6h, 24h, 7d, 30d or a custom interval from one minute to 30 days. Hover on Mac or touch the chart on iPhone to inspect the same instant in both charts. Use the refresh button to move a preset range forward. Opening the same chart again within a minute can reuse the last result. Pull down in Nodes on iPhone to refresh current readings and history together. Try **Explore Sample Cluster** for offline examples.

- GKE history uses the [Cloud Monitoring API](https://docs.cloud.google.com/monitoring/api/ref_v3/rest/v3/projects.timeSeries/list). Enable it in the project, check [GKE system metrics](https://docs.cloud.google.com/kubernetes-engine/docs/how-to/configure-metrics) and grant the chosen account read access (`monitoring.timeSeries.list`, included in [Monitoring Viewer](https://docs.cloud.google.com/iam/docs/roles-permissions/monitoring)) and quota project access. Native sign-in reuses the existing account. On Mac a saved cloud binding takes precedence over the standard GKE context and its Google Cloud CLI account. For other GKE context names, use **Connect Cloud Monitoring** to confirm the shared logs and metrics binding.
- Cloud history shows CPU cores and GiB summed over the sources reporting in each interval. Recent points may arrive several minutes late. Cloud memory includes evictable and non-evictable bytes and can differ from Kubernetes working-set memory. Intervals widen for longer ranges, which can smooth out short peaks. Missing points stay empty. Current and historical readings can cover different nodes.
- Deployment history matches generated Pod names under retained, owned ReplicaSets in this namespace. Deleted Pods can appear, including after scale-to-zero. Pruned revisions and nonstandard Pod names can be absent. For long ReplicaSet names that Kubernetes shortens when generating Pod names, kdeck uses only Pods it can tie to a known owner. Monitoring labels provide names rather than owner UIDs, so name reuse can affect attribution. Vertical lines mark ReplicaSet creation times. Dashed reference lines sum reported requests and limits. If a request or limit query fails, available usage remains visible and the chart identifies missing series. A missing limit does not imply zero.
- Without a configured provider, current metrics still work where permitted. kdeck stores no metric archive and installs no cluster agent.

## iPhone

Open [iOS/kdeck.xcodeproj](iOS/kdeck.xcodeproj) and choose the **kdeck** scheme. Select an iPhone Simulator or choose a signing team for a physical device. If Xcode requires a different bundle ID, register the corresponding Google client for that bundle ID. Run **Explore Sample Cluster** for a read-only walkthrough without Google setup.

Tap a workload to open **Health**. Use the bottom tab bar to switch between Health, Pods, Logs, Rollouts and Events for that workload. The back button returns to Workloads.

**Health** shows the rollout and replica counts. Expand the rollout summary for the controller’s message. When metrics are available, **Usage by Pod** shows the samples behind the charts. Sort by CPU, memory or name. If only some Pods reported measurements, the totals apply to those Pods.

- **Pods** shows the distinguishing suffix of long generated names. Tap a row for the full name and container details. Search large lists by Pod or node. **Affected** finds unready or restarted Pods and excludes those already terminating.
- **Logs** follows up to eight sources. Tap the source control to inspect coverage or choose a Pod. The local filter narrows loaded entries and incoming lines. Use **Resume** after pausing or **Jump to latest** after scrolling back. Use the **Live** menu to switch to **History** and search Cloud Logging. In landscape or with larger text, search and filter fields move into **Log Filters**.
- **Rollouts** marks the current revision when available. Tap a revision for its full ReplicaSet name and images. The Pod count opens the list for that revision. During a rollout, the list can exceed the desired replica count because it includes Pods still terminating.
- **Events** refreshes every 30 seconds while open. Tap **Warnings** to narrow the list or expand an event for its message and exact local time.

Try **catalog** in the sample cluster to see a Ready Pod with two restarts. Expand it and choose **Previous Logs** to inspect the earlier instance.

**Actions** opens a target review. Switching away from kdeck suspends streams and cancels open reviews. After returning, check the fresh rollout state before resubmitting an interrupted change. A request already delivered to Kubernetes can still take effect.

The iPhone app uses GKE discovery or sample data. Mac-only kubeconfigs and CLI executables stay on the Mac. Both apps compile the same KdeckKit sources, workspace, log model, Google connection UI and change review.

## Kubeconfig on Mac

Choose a context in the sidebar. Check the server, identity, credential source and file paths before choosing **Connect**. kdeck remembers the last confirmed selection. To use different files, choose **File → Open Kubeconfig…** and select one or more files together.

- Install `kubectl` for kubeconfig decoding. kdeck reads the files in `KUBECONFIG` when available, otherwise `~/.kube/config`. Finder may have a different environment from a shell. The app leaves the current CLI context unchanged.
- Local clusters need verified HTTPS, a valid certificate authority and a bearer token or unencrypted client certificate and key. Custom proxy settings, arbitrary credential commands and TLS verification bypass are unsupported.
- GKE through a kubeconfig requires a signed-in Google Cloud CLI account and the standard `gke-gcloud-auth-plugin` with no custom arguments. The Mac app searches Homebrew, standard system and Google Cloud SDK installation paths. A private endpoint still requires an appropriate network route.
- **Logs → History → Connect Cloud Logging** binds the selected Google account, project ID, location and cluster. The app recognizes standard GKE context names. Logging IAM and Kubernetes access are separate. The account needs permission to read the logs and use the quota project.
- Cluster traffic uses the native client in [KdeckKit](Sources/KdeckKit). The Mac adapter runs tools for credential acquisition and kubeconfig decoding. No kdeck service receives credentials or logs.

## Work with a cluster

| Command | Shortcut |
| --- | --- |
| Open Kubeconfig | ⌘O |
| Choose Context / Choose Namespaces | ⌘K / ⇧⌘K |
| Refresh / Back | ⌘R / ⌘[ |
| Health / Pods / Logs / Rollouts / Events | ⌘1 through ⌘5 |
| Show Logs | ⌘L |
| Filter messages / Find | ⇧⌘F / ⌘F |
| Next / previous match | ⌘G / ⇧⌘G |
| Copy a selected log entry | ⌘C |

Click a workload once or press Return on a selected row to open **Health**. The Logs icon on the row goes straight to its output. Use the toolbar to switch views. **Back** returns to the filtered, sorted overview.

When the cluster exposes Pod metrics, **Health** shows current CPU in millicores and memory in MiB. Each bar represents a Pod. Hover over one bar to compare that Pod across both charts. Totals cover only Pods with usable samples. The coverage count and sample time help identify incomplete or stale results.

Open **Choose Namespaces** (⇧⌘K), check one or more names, then click **Apply** (⌘Return). Search keeps your selections. **Clear** unchecks everything and **Cancel** discards your edits. kdeck remembers the selection per connection. In the sample cluster, add `inventory` alongside `orders` to compare two Deployments named `checkout`.

User namespaces appear first, followed by **System**. If discovery is unavailable, type each name and choose **Add**. Selecting specific namespaces opens separate watches for each. **All Namespaces** uses cluster-wide access when permitted. Combined rows show the namespace and kind under the workload name. Logs, restart and scale use the chosen row’s namespace.

In **Logs → Live**, type a phrase in **Filter live messages** (⇧⌘F) to filter existing and incoming lines locally. The view follows the newest match across Pods. Scroll up to read older lines while matching rows continue to arrive. **Pause** holds the display and keeps buffering. **Resume** jumps to the latest match and continues following it. Escape clears the filter.

To inspect init containers or the previous container instance, choose the Pod and container under Logs. Live starts with up to 1,000 lines per source and opens up to eight sources at once. When there are more, **Included Sources** lists the selected Pod and container pairs. Choose a Pod or container to narrow the stream. If a selected Pod is replaced, pick its replacement explicitly. **Show Logs** on a Pod or container always opens current output. A new connection can have output gaps. History searches Cloud Logging within a fixed interval. **One Pod** requires a Pod selection. Changing the selected source invalidates results for the previous search. Label matches can include unrelated workloads or omit older labels. If the scope is ambiguous, explicitly choose a Pod or the entire namespace.

Use **Actions** on a Deployment to review a restart or replica count change. Changes affect the real cluster. Scaling requires permission to check horizontal autoscalers. kdeck verifies the selected credential before dispatch. CLI-based GKE changes also check the active CLI account. The app blocks scaling an autoscaled Deployment and asks separately before scaling to zero. A completed API request still needs confirmation from the rollout state. If the result is uncertain, check the current Deployment before sending any further command.

## Build and verification

Use Xcode with Swift 6.2 or newer. The local build is ad hoc signed by default. Set `SIGN_IDENTITY` to use your own signing identity.

```sh
./build.sh --open
tools/verify.sh
```

The build produces `dist/kdeck.app`. Quit a previously running copy to pick up a new binary. The verification script runs Swift tests, builds the full arm64 iPhone app against the iOS Simulator SDK and exercises the packaged app with synthetic data, temporary kubeconfigs and generated credentials. It requires `kubectl` and `openssl`. The tests make no real cluster changes.

[Verification notes](docs/VERIFICATION.md) · [Plan](docs/PLAN.md) · [Stories](docs/STORIES.md) · [Screen map](docs/screens/INDEX.md)
