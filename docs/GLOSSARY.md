# Words in kdeck

Use the same names in the Mac app, phone app, menus and accessibility labels. The [screen map](screens/INDEX.md) explains the ECS equivalents.

| Term | Meaning in kdeck | Avoid |
| --- | --- | --- |
| Connection | A saved way to reach a cluster using a particular identity | Account as a synonym for cluster |
| Kubeconfig | A file containing Kubernetes access settings and contexts | Importing credentials as an implied side effect of opening a file |
| Context | A named combination of cluster, user and optional default namespace | Assuming each context points to a different cluster |
| Cluster | The Kubernetes environment targeted by the connection | Inferring a Google project from a display name |
| Namespace | A scope within a cluster. Select one or more namespaces together. All Namespaces uses a cluster-wide list. | Hiding the namespace in a combined list |
| Google Kubernetes Engine (GKE) | Google’s managed Kubernetes service. Project, location and cluster identify a target. | Treating a region as interchangeable with a zone |
| Google account | The identity used for Google discovery, Kubernetes and Cloud Logging on this device | Inferring identity from the project |
| Project ID | Google Cloud’s project identifier used in requests | The project display name |
| Location | The region or zone of the selected GKE cluster | Treating a cluster name as unique |
| Connect to GKE | Sign in or reconnect and choose a Google cluster | Requiring the CLI for every connection |
| Sign Out | Remove the local Google sign-in and stop its active work | Revoking unrelated CLI credentials |
| Workload | An application or worker managed by a Kubernetes controller. M7 proposes a combined Deployment and StatefulSet list. | Calling it a Service |
| Kind / All kinds | The controller type / every supported type in the current view and namespace scope | Suggesting every Kubernetes resource is included |
| Deployment | A controller that maintains desired replicas and rolls out template changes | Using Deployment to mean one update |
| StatefulSet | A controller with stable numbered Pod identities across replacements | Promising application or data health |
| Ordinal | The number in a StatefulSet Pod name, such as 2 in ledger-2 | Using it as proof of the same Pod UID |
| Partitioned / OnDelete | Some ordinals can stay on an earlier revision / existing Pods pick up changes on replacement | Describing intentional revision differences as stalled |
| DaemonSet | A controller that places Pods on eligible nodes | Using all cluster nodes as its target count |
| Runs / Job / CronJob | Batch activity / one execution with possible retries / a schedule that creates Jobs | Counting completed runs as unavailable replicas |
| ReplicaSet / Revision | A group of replicas under a controller / the template revision recorded for a rollout | Promising a complete change history |
| Pod / Container | A scheduled group of containers / one running or terminated program instance within it | Task |
| Init container | A container used during Pod startup, which can have its own logs | Omitting it from Pod details |
| Health | Summary of readiness, status reasons and available measurements | Treating connectivity as application health |
| Ready / Desired | Replicas reporting ready / requested replica count | Running as a synonym for ready |
| Restarts | Aggregate restart count for the visible current containers, with coverage shown | Lifetime incident count |
| Updating / Complete | The controller is reconciling a change / observed rollout completion criteria are met | Counting a submitted change as complete |
| Stalled / Paused | The controller reports failed progress / the Deployment has been paused | Treating both as failures |
| Scaled to Zero | Zero desired replicas with scaling complete | Offline or crashed |
| Last Sync / Stale | Last successful synchronization / current state cannot be confirmed | An unlabeled cached result |
| Rollouts / Events | Retained revision evidence and current progress / recent Kubernetes reports | Permanent audit log |
| Logs / Live | Workload output / tail from current Kubernetes containers | Implying full retention |
| Previous | Logs from the preceding instance of the selected container in the same Pod | Previous rollout |
| History / Cloud Logging | Retained Google log entries / backend queried for them | Cloud history implied on a local cluster |
| Filter / Find | Narrow loaded rows as they arrive / highlight matches and move between them | Using either to submit a remote query |
| Search History / Load Older | Start a bounded cloud query / fetch its next page | Implying a known total |
| Pause / Resume | Stop following the newest row on screen / jump back to it | Implying the network stream has stopped |
| Show Payload / Copy | Inspect the original entry / copy selected text or the selected entry | Copying display ellipses or highlighting |
| Nodes / Pool | All machines in the cluster / provider label grouping machines | Current namespace |
| Cluster usage | Current CPU and memory divided by reporting capacity | Kubernetes requests |
| Usage history / Cloud Monitoring | Reported time series / GKE history provider | Live Kubernetes samples |
| Request / Limit | Reported resource reservation / configured ceiling | Measured consumption |
| Restart Rollout… | Review a Deployment template restart | Restarting a single Pod |
| Scale… | Review a change to the desired replica count | Silently overriding an autoscaler |

Use **Open Kubeconfig…**, **Choose Context**, **Choose Namespaces**, **Refresh**, **Show Logs**, **Show Pods**, **Back**, **Cancel**, **Retry** and **Clear Filter** consistently wherever the corresponding action appears.
