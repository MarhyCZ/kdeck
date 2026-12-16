# kdeck build verification

## M7 · StatefulSets · December 16, 2026

Release verification passed 47 Swift tests, 22 packaged Mac app checks, the iOS SDK check, 66 Mac layout checks and both grid lints. Xcode built Release for generic iOS and arm64 Simulator with signing disabled. Both distribution ZIPs were extracted, their binaries compared with the originals and their local ad hoc signatures verified.

| Story | Sample walkthrough and checks |
| --- | --- |
| S-028 | [Mixed list](../shots/m7-review/overview-light.png). Fixtures exercise same-name controllers, partial access and Deployment-only changes. |
| S-029 | [Kind filter](../shots/m7-review/stateful-filter-dark.png). Only the three sets count toward the summary. A filtered-out selection cannot drive the footer or Show Logs. |
| S-030 | [Health](../shots/m7-review/stateful-Health-dark.png), [Pods](../shots/m7-review/stateful-Pods-light.png) and [Events](../shots/m7-review/stateful-Events-dark.png). Inspect ledger-2, its exit and its claim. |
| S-031 | [Partitioned update](../shots/m7-review/stateful-rollouts-light.png). Inspect the cache revisions. Fixtures include OnDelete, a pending generation and unavailable retained history. |
| S-032 | [Live logs](../shots/m7-review/stateful-Logs-dark.png). The self-test replaces a Pod while paused, drops late output and checks explicit reselection. |
| S-033 | [Retained logs](../shots/m7-review/stateful-logs-history-light.png). Search archive after scale-to-zero. Fixtures exclude sibling controllers, conflicting owners and older sets. |
| S-034 | [Usage history](../shots/m7-review/stateful-history-light.png). Tests cover retired ordinals and stale current readings after Pod replacement. |

No live cluster or cloud account was used. Launch Services rejected the interactive Mac open request and CoreSimulator was unavailable. Check foreground navigation and 1,000-row responsiveness on Mac, plus VoiceOver, Dynamic Type and touch targets on iPhone. On a disposable cluster, check restricted RBAC, retained revisions and filtered streams through Pod replacement. On GKE compare logs and usage with the same period in Logging and Monitoring, including after scale-down.

## M6 follow-up review · December 15, 2026

- The reviewer and polisher checked three device screenshots and re-reviewed the implementation. All originals show Nodes. The [selected node](../shots/selected-node-dark.png) and [selected Pod](../shots/selected-pod-light.png) previews use synthetic long names at 320 points in Mac-hosted SwiftUI. The full name wraps separately below the selector and time controls.
- 39 Swift tests and 20 packaged checks passed, along with the iOS SDK check, 50 Mac layout checks and both grid lints. Xcode built Debug and Release for generic iPhone and arm64 Simulator. Both ZIPs passed extraction, comparison and signature checks.
- New tests cover 42 retained revisions, neighboring workload names, reference series denial, shortened Pod names and ownership timestamps. The Cloud Monitoring client uses a [prefix comparison](https://docs.cloud.google.com/monitoring/api/v3/filters) then checks each Pod against retained ReplicaSets. For [truncated generateName prefixes](https://github.com/kubernetes/apiserver/blob/master/pkg/storage/names/generate.go), the client requires an observed Pod owned by the revision.
- The reported Deployment chart failure has no on-device reproduction yet. On an iPhone connected to GKE, check Health → Usage history for a Deployment with several retained revisions. Search for a long Pod name, switch periods, expand the panel again, and confirm selection and time range. Check single-Pod current usage and repeat the source test in Nodes.

## M6 · December 15, 2026

- 37 Swift tests, 20 packaged app checks, the arm64 iOS SDK check, both grid lints and all 46 Mac layout checks passed. Xcode built Debug and Release for generic iOS and arm64 Simulator with signing disabled. Both distribution ZIPs were extracted, compared with their inputs and verified with local ad hoc signatures.
- The [overview](../shots/overview-light.png) opens [Nodes](../shots/nodes-dark.png). The sample shows five of six nodes reporting live readings and a separate history for six nodes. The [narrow view](../shots/nodes-narrow-light.png) keeps both plots visible.
- [Health](../shots/Health-dark.png) keeps current Pod usage above the expandable [usage history](../shots/usage-history-light.png). The [360 pt stacked preview](../shots/usage-stacked-dark.png) uses Mac controls and sample data to check the shared chart layout at phone width.
- Fixtures cover independent node permissions, missing readings, time bounds, aggregation, pagination, retained ReplicaSets at zero replicas, conflicting cluster labels, denied Monitoring access, cancellation and partial series. No live cluster or cloud request was made for M6.
- CoreSimulator refused the connection. On a device, check tab changes, touch inspection, Dynamic Type and VoiceOver. Compare an authorized GKE cluster with Cloud Monitoring over the same interval. Confirm per-node and workload totals, time alignment, reference lines and behavior through a rollout.

## M4 and M5 · December 15, 2026

**Verified with fixtures and release builds**

- `tools/verify.sh` built the Mac app and arm64 Simulator executable. 29 Swift tests and 19 packaged app checks passed. The fixtures cover OAuth callback validation and PKCE, a shared refresh for concurrent requests, changed Google identity, sign-out during refresh and search, project pagination, manual project lookup, partial locations, duplicate names, stale discovery, Logging denial and interrupted reviews.
- Xcode built the [iPhone project](../iOS/kdeck.xcodeproj) in Debug and Release for generic iOS and the arm64 Simulator. Both Release binaries target iOS 18. The device build used `CODE_SIGNING_ALLOWED=NO`. A physical phone needs a signing team. Both the Mac and Simulator ZIPs were extracted, compared to their input bundles and checked with `codesign --verify --strict`. Both are locally ad hoc signed.
- All 38 Mac offscreen layouts and both source grid checks passed. [Sign-in](../shots/google-login-light.png) shows the bundle ID and client registration link. [Projects](../shots/google-projects-dark.png) separates display names and IDs and keeps manual entry visible. [Clusters](../shots/google-clusters-light.png) shows two identical names with distinct locations. The [overview](../shots/overview-dark.png) retains its sidebar and table. [Health](../shots/Health-light.png), [Pods](../shots/Pods-dark.png), [Rollouts](../shots/Rollouts-light.png), [Events](../shots/Events-dark.png) and [Logs](../shots/Logs-light.png) keep the selected tab clear. [History](../shots/narrow-history-dark.png) and [partial sources](../shots/partial-live-light.png) retain bounded coverage at narrow widths. Matching light and dark captures are under `shots/`.

**iPhone review**

- Before this review the user confirmed Google sign-in, GKE connection, namespace selection and background resume on an iPhone. The two review rounds used three screenshots from that build, the revised source and offscreen component checks.
- [Dark, 393 pt](../shots/phone-components/components-393-dark.png) and [light, 320 pt](../shots/phone-components/components-320-light.png) show sample Workloads, Health and Pods sections together for comparison. The previews use Mac-hosted SwiftUI, approximate iOS font sizes and margins, a sample status and a plain Logs button. Both appearances were rendered at 320, 393 and 430 points. These are component previews only.
- The sample and packaged test exercise a Ready Pod with two restarts. The container is running, its last exit remains OOMKilled (137), and its previous log entries stay separate from the current stream.

**Follow-up review with 75 Pods**

- The reviewer inspected six additional iPhone screenshots, checked the revised screens in source and signed off after two follow-up reviews. [Dark, 393 pt](../shots/phone-components/workload-393-dark.png) and [light, 320 pt](../shots/phone-components/workload-320-light.png) show isolated Mac-hosted SwiftUI components with synthetic measurements for 75 Pods. The controls and typography approximate iOS.
- New tests cover abbreviated identities, Pod and node search, revision and attention filters, CPU and memory unit boundaries, event ownership and subsecond ordering. The packaged log checks verify stable ordering across batches, evictions, pause and resume, filter changes and history ordering.
- In the Mac release self-test, the 95th percentile across 20 runs was 22.06 ms for a full filter of 20,000 lines. With that buffer at capacity, processing one new nonmatching line with eviction took 0.21 ms at the 95th percentile. Both timings measure model work only.

**iPhone tab consistency review**

- The reviewer checked six new device screenshots, the revised SwiftUI source and component previews, then signed off after two rounds of fixes. [Dark, 393 pt](../shots/phone-components/polish-393-dark.png) and [light, 320 pt](../shots/phone-components/polish-320-light.png) compare the updated row layouts. Mac-hosted SwiftUI rendered these isolated components with synthetic data, approximate fonts and margins, and stand-in controls.
- A simulated revision lists 37 Pods with 17 active and 20 terminating. Tests cover Pod counts, attention filters and update times scoped to the namespace and resource.
- The Simulator service was unavailable. Check tab-bar clearance, keyboard dismissal, scrolling, Resume, Jump to latest, VoiceOver and metric updates during a rollout on the next iPhone run.

**Open live checks**

1. Follow [Google setup](../README.md#connect-to-gke-on-either-device) on both devices. The iOS client registration matches the app bundle ID and reversed client ID callback on both platforms. Verify live sign-in on each device. Test authorization, refusal, Keychain save and restore, refresh after expiry, account switch, local sign-out and revoked grants.
2. On an authorized disposable project, test a private endpoint with VPN loss, separate Kubernetes and Logging permissions, a zero-replica History search and both reviewed actions. No real cluster writes were made during this pass.
3. Device Hub was unavailable and CoreSimulatorService refused the connection. Run the updated project on an iPhone. Check the sample cluster with VoiceOver and larger text, including the catalog Pod’s previous logs. In Live, filter while following, scroll back, resume, and confirm the next matching entry appears. In History, verify the scope label after a namespace search. Check foreground refresh during a busy stream and interrupt an open confirmation by backgrounding. Confirm a fresh review is required.

## Earlier Mac checks


- Built and verified the ad hoc signature of an arm64 macOS app. The sandbox blocked Icon Composer export, so this build uses the vector fallback. The build output stays in the project under dist.
- Opened a Mac development build from Finder’s application services, observed kubeconfig discovery, entered the read-only sample, reviewed the overview, checked the namespace popover and confirmed that the sample Actions menu was disabled. The System group appeared after the user namespaces.
- Ran the Swift Testing suite covering namespace ordering, input validation, ownership, readiness, watch updates, metrics, TLS inputs, pagination, log bounds, history queries and mutation request shape. The mock API rejects changes after authorization loss, target replacement or autoscaler adoption.
- Ran the packaged self-test for merged kubeconfig fixtures, relative file paths, trust invalidation, unsupported helpers, generated RSA and EC client credentials, stale-session isolation, log search and filtering.
- Checked Live in light and dark appearances with six simulated sources in a separate Mac test build. With `items/min` active, Pause held the last row while the buffer grew. Resume returned to the latest match and subsequent batches advanced the view. Scrolling up held the reading position as matches arrived. The packaged self-test also covers Resume without a new match, overlap across Pods and unchanged history order.
- Compiled the shared Swift module for the arm64 iOS Simulator SDK. The M5 project above now builds the full app.

## Earlier Mac interface baseline

The polish build passed 18 Swift tests, the packaged self-test and the simulator module build. The new checks cover complete per-Pod metrics, duplicate and invalid samples, tab routing, Pod selection and returning to a filtered overview. The 20,000-line filter test took 22 ms at p95 in memory.

A temporary release harness mounted the SwiftUI workload detail at 1,032 × 680 in an offscreen hosting window. It selected Pods, Logs, Rollouts, Events and Health twice with 37 simulated Pods and 8,000 lines. The first measurement ran from the page assignment through the immediate layout pass. A second measurement recorded the largest interval between main-actor timer ticks while each page loaded. Times are in milliseconds. Each pair shows first and second visits.

| View | Original selection layout | New selection layout | New longest timer interval |
| --- | --- | --- | --- |
| Pods | 108.4 / 113.0 | 2.6 / 2.1 | 51.2 / 16.8 |
| Logs | 153.5 / 106.9 | 2.2 / 2.1 | 102.6 / 46.7 |
| Rollouts | 37.6 / 34.4 | 2.1 / 6.5 | 23.4 / 17.6 |
| Events | 27.2 / 21.2 | 2.1 / 9.7 | 10.8 / 21.1 |
| Health | 35.7 / 34.2 | 2.1 / 7.8 | 19.1 / 34.1 |

The first Logs visit still incurs setup work after selection. These measurements exclude real input, display presentation, network latency and provider authentication. The on-screen performance targets in the plan remain open.

To reproduce the offscreen previews after a release build, run the unbundled executable from the project root.

```sh
APP_SNAPSHOT="$PWD/shots" .build/release/kdeck
tools/grid-lint.sh
swift tools/check-layout.swift shots/*-layout.json
```

The earlier preview runner captured 26 light and dark sample views including narrow Health, Live and History layouts. The grid checks passed for the instrumented areas. Offscreen previews use the tab and scope controls in a stand-in header and omit the native sidebar selection material.

## Two-agent Mac release review

The independent reviewer closed the review with no actionable findings remaining in the reviewed scope. The implementer addressed the initial findings, followed by same-Pod navigation, History gating, and the final narrow-window fixes. The [regression notes](FIXLOG.md) record causes and expected behavior. [Architecture notes](architecture-review-2026-12-15.md) cover reuse for the separate sign-in and phone milestones.

The final build passed all 18 Swift tests, all 15 packaged self-test checks, and compilation of KdeckKit against the iOS Simulator SDK. Delayed mock responses exercised leaving a review before dispatch and switching workloads after dispatch. The stale response could not redirect the new detail. An identity fixture simulated a Google CLI account change. The filter computation took 22.5 ms at p95 on 20,000 buffered entries.

### Visual review

The latest preview run produced 30 images and 30 layout reports. The spacing lint and instrumented layout checks passed. The two appearances were inspected offscreen. Each pair below lives in `shots/` with `-light.png` and `-dark.png` suffixes.

| Preview names | Result |
| --- | --- |
| welcome, picker | The initial actions are visible and the chosen user namespaces precede the System section. |
| overview, combined | Workload state, readiness and row shortcuts align. Duplicate workload names show separate namespaces. |
| Health, narrow | The two panels align. The charts and metadata fit the smaller window. |
| Pods, Rollouts, Events | The inspector labels container readiness, revisions identify the current image, and the warning event includes its affected resource. |
| Logs, narrow-live, partial-live | The eight-source limit and Included Sources button remain visible above the filtered output. |
| history, narrow-history, choose-history-pod | The time range and source stay visible. One Pod shows a single instruction and disables Search until a Pod is selected. |

An additional build with synthetic long names exercised a 680-point content area, equivalent to a 1,000-point window with a 320-point sidebar. The Logs shortcut, namespace, compact Search button and rollout image tag remained visible. Mock restart, scale and disconnected cluster details were reviewed in both appearances.

### Tab timing

The final offscreen release run followed the normal path through Workloads and Health. It cycled through the five tabs four times with 37 simulated Pods and 8,000 lines from the eight included sources. Synchronous selection layout ranged from 2.0 to 9.3 ms across 20 switches. The longest interval between main-actor timer ticks on each Logs visit was 59.0, 66.9, 73.4 and 53.1 ms. The earlier baseline skipped the overview and incurred first-use control setup inside Logs. These are different paths. Neither measures end-to-end mouse latency or network requests.

### Packaging

The Apple silicon build has an ad hoc signature. The ZIP passed its integrity check, the archived executable matched the tested one byte for byte, and the extracted app passed strict signature verification.

## Remaining release checks

The Mac window automation connection failed during this pass. Verify the following in a foreground window with the sample cluster.

1. Switch away and click a workload in kdeck. Check activation, hover, single-click navigation, the direct Logs button and Back.
2. Check the actual toolbar with the sidebar expanded, collapsed and resized. Switch quickly with ⌘1 through ⌘5 and confirm the last selected page wins. Check VoiceOver and keyboard-only navigation.
3. Hover a Pod bar in either chart and verify that both charts identify the same Pod.

Use only disposable workloads and an authorized nonproduction GKE project for the following checks.

1. Open a local cluster with a custom CA and client certificate. Compare the overview against the API, verify permission-denied and snapshot-only access and test reconnection when the network returns.
2. Connect a GKE context. Verify credential renewal, a denied log request, collection and retention. Emit a unique message, verify ingestion, scale the worker to zero and recover the entry after relaunch. Check for collisions and missing labels before relying on history.
3. Restart a disposable Deployment, track the observed revision and test scale up, down, zero and recovery. Confirm stale-target, autoscaler, timeout and admission refusal behavior on the server.
4. Measure full on-screen filter response and memory use with the [sustained load in the plan](PLAN.md#how-to-measure-snappy). The bundled timing check measures in-memory filtering only.

No acceptance test in this session connected to a live Kubernetes API or issued a real cluster mutation.
