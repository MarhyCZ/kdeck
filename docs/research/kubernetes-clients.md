# Which Kubernetes client workflows belong in kdeck?

Research for kdeck, 2026-12-15. The decision is what to include in the first Mac release. [V] marks a documented feature or a report from a user. [U] marks an unanswered question. Prices are a snapshot in USD. Desktop here means macOS, Windows and Linux.

## Product comparison

| Client | Platforms and cost [V] | Relevant behavior [V] |
| --- | --- | --- |
| [Lens](https://lenshq.io/) | Desktop. [Eligible personal use free, Plus $300/year](https://lenshq.io/pricing/) | [Deployment logs](https://docs.lenshq.io/release-notes/lens-k8s-ide/lens-2023-8-31525/), [keyword filtering](https://lenshq.io/blog/lens-kubernetes/), metrics, events and a terminal |
| [Headlamp](https://github.com/kubernetes-sigs/headlamp) | Desktop or web, Apache 2.0 | [Permission-aware controls](https://headlamp.dev/), [multi-Pod logs](https://github.com/kubernetes-sigs/headlamp/issues/3043), editing and plugins |
| [K9s](https://github.com/derailed/k9s) | Terminal, Apache 2.0 | [Keyboard navigation, watches, scale, restart and forwarding](https://k9scli.io/), [Deployment logs](https://github.com/derailed/k9s/issues/790) |
| [Aptakube](https://aptakube.com/) | Desktop. [Free up to five nodes per cluster, Personal $79/year](https://aptakube.com/pricing) | [Aggregated logs](https://aptakube.com/aggregated-logs) with distinct Find and Filter, source labels and links to workload actions |
| [kubenav](https://github.com/kubenav/kubenav) | iOS and Android, MIT source | Google Cloud connection, kubeconfig, logs, events, editing and scale. [U] Multi-Pod search needs a hands-on check. |
| [Freelens](https://github.com/freelensapp/freelens) | Desktop, MIT | [Wrapping and previous container logs](https://github.com/freelensapp/freelens/discussions/1836), [multi-Pod extension](https://github.com/freelensapp/freelens/discussions/2291). [U] Check compatibility if comparing the extension. |

## Likes and dislikes

These [V] reports describe individual experiences, sometimes on older versions. They suggest tests for kdeck and give no measure of prevalence.

| App | People liked | People disliked | Reports |
| --- | --- | --- | --- |
| Lens | Exploring unfamiliar clusters, status sorting, reaching logs quickly | Lag, clutter, unclear relationships and confusing production with development | [Operators](https://www.reddit.com/r/kubernetes/comments/1i9b3pv/why_do_you_use_kubernetes_lens/), [comparisons](https://www.reddit.com/r/kubernetes/comments/1q4szqy/kubernetes_dashboard_being_retired/) |
| Headlamp | Spotting crashes, approachable logs and checks away from a desk | Unclear freshness or permissions, repeated authentication prompts, slow navigation | [Adoption](https://www.reddit.com/r/kubernetes/comments/1pv87ry/headlamp_ui_in_enterprise/), [use](https://www.reddit.com/r/kubernetes/comments/1t4ubs0/headlamp_rules_why_do_people_insist_on/), [speed](https://www.reddit.com/r/kubernetes/comments/1wbk87p/what_web_interface_for_internal_users/) |
| K9s | Keyboard speed, context switching, read-only work | Learning shortcuts, narrow views, copying and nested JSON | [Workflow](https://news.ycombinator.com/item?id=23364208), [learning](https://www.reddit.com/r/kubernetes/comments/1i9b3pv/why_do_you_use_kubernetes_lens/), [logs](https://www.reddit.com/r/kubernetes/comments/1mjpb9r/), [JSON](https://github.com/derailed/k9s/issues/4416) |
| Aptakube | Information density, easy context changes and merged logs | Pricing, preference for terminal shortcuts and missing init logs from a workload | [Discussion](https://www.reddit.com/r/kubernetes/comments/109zm15/), [init container report](https://github.com/aptakube/aptakube/issues/456) |
| kubenav | Touch navigation, quick mobile checks, VPN access | Hidden gestures, sidebar complexity and extra taps | [Practitioner](https://www.reddit.com/r/kubernetes/comments/18oxqe4/), [App Store](https://apps.apple.com/de/app/kubenav-kubernetes-dashboard/id1494512160?platform=iphone&see-all=reviews) |
| Freelens | Less clutter, easy browsing of custom resources and ingresses | Long lines and previous-instance selection persisting on a different Pod | [Comparison](https://www.reddit.com/r/kubernetes/comments/1q4szqy/kubernetes_dashboard_being_retired/), [resources](https://www.reddit.com/r/kubernetes/comments/1tahn2r/what_tool_do_you_use_the_most_to_manage_your/), [wrapping](https://github.com/freelensapp/freelens/issues/1563), [instance selection](https://github.com/freelensapp/freelens/issues/2095) |

## Feature matrix

A dash means the feature was outside the evidence reviewed. It makes no claim about availability.

| Feature | Lens | Aptakube | K9s | kubenav | kdeck v1 |
| --- | --- | --- | --- | --- | --- |
| Fast overview and scope changes | Yes | Yes | Yes | Yes | Yes · S-001–004 |
| Workload-level live logs | Yes | Yes | Yes | — | Yes · S-005–007 |
| Separate Find and Filter | — | Yes | — | — | Yes · S-008–009 |
| GKE history after all Pods disappear | — | — | — | — | Yes · S-010–013 |
| Events and operational context | Yes | — | Yes | Yes | Yes · S-015–017 |
| Restart and scale | — | Yes | Yes | Scale | Yes · S-018–020 |
| Built-in Google connection | — | — | — | Yes | Next · S-021–023 |
| Mobile checks | — | — | — | Yes | Later · S-024–026 |
| General editing, shell or forwarding | Yes | Yes | Yes | Yes | Later |

## Decisions

1. Preserve the dense, scannable overview and the short path to workload logs praised by Lens and Aptakube users. Check both keyboard and pointer paths with a failing rollout hidden among healthy rows.
2. Keep context, namespace, freshness and log coverage visible. Use separate actions for finding, filtering and server search. Switch between identically named workloads and verify that previous-container mode and history results stay isolated.
3. Put the user’s zero-replica case ahead of broad resource editing. Multi-Pod tailing alone cannot resolve it. [The API evidence and test plan](kubernetes-and-gke.md) cover retention, permissions, identity and a real-device check.

## Open questions

- [U] Does an always-visible scope and a single Logs action get a first-time user to the right workload faster? Time the two incident drills in the [plan](../PLAN.md).
- [U] Can a compact phone view preserve that path without hidden gestures? Validate a touch-only prototype with a long context name and larger text.
