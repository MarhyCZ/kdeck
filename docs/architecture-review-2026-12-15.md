# Mac review before Google sign-in and iPhone

Before M4 the app had two Swift targets. The macOS executable owns SwiftUI, AppKit, the file picker, CLI launches, navigation, and the active session. KdeckKit owns Kubernetes transport and resource models, namespace ordering, watches, metric parsing, log entries and queries, and guarded changes. The test target imports KdeckKit. The [verification script](../tools/verify.sh) also compiles that shared module against the iOS Simulator SDK.

## Account identity and token acquisition [Worth exploring]

[Connections.swift](../Sources/Kdeck/Connections.swift) builds a Kubernetes client with an injected token provider. [LogModel.swift](../Sources/Kdeck/LogModel.swift) still constructs a CLI credential for history searches. A user who signs in inside kdeck would otherwise reach the workload and then encounter a CLI dependency in History.

For [S-021](STORIES.md#s-021-sign-in-with-google), bind each connection to an account and source of credentials. Reuse the async token closure accepted by [API](../Sources/KdeckKit/API.swift). Pass the appropriate provider into the history request as well. Keep Kubernetes and Logging permissions and errors distinct. Keep CLI launch and user interaction in the owning platform.

1. Exercise both paths with a test provider and verify which account receives each request.
2. Connect the native sign-in flow, then add project and cluster selection. Identify a cluster by project, location and name.
3. Exercise sign-out during a watch, a paginated search and an action review. Confirm that a late response cannot update the new account and that the CLI path still works independently.

## Workload session and log selection [Worth exploring]

[Workspace.swift](../Sources/Kdeck/Workspace.swift) combines the Mac UI with watch lifecycle and scope changes. The log model combines stream selection, history pagination and SwiftUI scroll requests. Duplicating these rules on iPhone risks returning the wrong results after switching sources or foregrounding the app.

For S-024 and S-025, extract the lifecycle and source-selection rules into KdeckKit as each phone screen needs them. Keep scroll anchors, focus, menu shortcuts and file panels in platform views. Reuse the existing duplicate-name, pagination, cancellation and replacement fixtures. Compare the same synthetic workload on both platforms and test loss of connectivity on a physical phone.

## Recommendation

Start with the Logging credential dependency when implementing sign-in. Keep the existing transport and package layout. A second Kubernetes client, a separate phone query builder and a wholesale navigation rewrite would each duplicate working behavior without resolving that dependency.

## M4 and M5 implementation

The Mac Swift package and the iPhone Xcode project build KdeckKit from the same directory. The iPhone target shares Workspace, LogModel, Connections, GoogleConnect, ActionSheet and Demo with the Mac executable. Mac-only sections isolate CLI commands and file panels. GoogleSession owns token refresh, and Discovery resolves a ClusterTarget into a verified endpoint. Native connections derive the Logging binding from that same target and identity.

The phone scene suspends watches, log work and reviews on backgrounding. A network path change triggers a fresh session generation. On return the workload and selected page stay in place while the latest resource state is fetched. See [the verification record](VERIFICATION.md) for the remaining device checks.
