# Mac review regression notes

These checks use sample data or a mock API. See [verification](VERIFICATION.md) for what still needs a foreground window or a disposable cluster.

## Workload filter and selection

**Symptom**  The narrowed StatefulSet preview still showed the hidden Deployment’s status in the footer.

**Cause**  The list applied the filters while the selected workload lookup searched every row. The footer could render before a selection change.

**Fix**  Use the same filter predicate for visible rows and the overview selection. Detail navigation keeps its own identity. The packaged check switches kinds with a Deployment selected and verifies that Show Logs is unavailable.

Rule: Resolve overview actions and status against the visible selection.

## Live and History selection

**Symptom**  Changing the source in Live could leave a previous Pod's History rows and Load Older cursor behind. A Pod shortcut could trigger the same problem while the Logs view was closed.

**Cause**  Query invalidation depended on a mounted view observing changes in History.

**Fix**  Invalidate the affected query in the model when a source changes, clear its paging and selection state, and reject Load Older without a valid submitted query and cursor. Exercise both the inline picker and the Pod shortcut.

The One Pod scope requires a selection for both Return and the Search button. When no Pod is selected, the empty state asks for that choice. Explicitly opening current output from a Pod or container leaves Previous and History even if the source is unchanged.

**Rule**  Every results page must belong to the same submitted query and account as its cursor.

## Live coverage and container restarts

**Symptom**  An absent source looked like a silent stream. With many replicas, the user could not tell which eight sources were selected. A restart could mix two Previous snapshots.

**Cause**  The Pod name could outlive the Pod, the view observed several overlapping controls, and a previous instance could change underneath a running stream.

**Fix**  Track the selected Pod by UID. Track the container and restart count in the stream request. Replace the old buffer and inbox when a selected instance changes. Show the included sources and distinguish missing coverage from no matching output.

**Rule**  A reused Pod name cannot silently retarget an explicitly selected live source.

## Actions that outlive their review

**Symptom**  Leaving a Deployment during submission could allow a delayed operation to update an unrelated detail page.

**Cause**  The approval task was independent of the sheet. The original workspace generation check ran only after the request.

**Fix**  Tie the task to its sheet, validate the current review, identity and Deployment before dispatch, and check the session again before routing the response. The mock API delays both the check and the write to exercise both sides of dispatch.

**Rule**  Cancel work that has not been sent. Never infer that a request already sent to a cluster was undone by closing a view.

## Cluster details and commands

**Symptom**  An unavailable cluster could display sample node counts. Menus offered actions that had no target in the current view.

**Cause**  Absence of an API client was treated as sample mode and command availability was scattered across controls.

**Fix**  Require explicit sample mode before displaying sample values. Derive command availability from the connection, current page, selection, stale state and available log matches.

**Rule**  Check connected, sample, loading, disconnected, failed and deleted-resource states separately.

## Narrow Mac windows

**Symptom**  With a wide sidebar the Image column pushed the Logs shortcut offscreen. The identity strip abbreviated the resource kind in the middle of the label.

**Fix**  Keep the direct Logs action visible, adapt the Image column to available width, and prioritize the namespace in the detail header.

History uses a compact Search button when its full title would truncate. The accessible name remains Search History. Compact Rollouts rows preserve the image tag.

**Rule**  Test a 1,000-point window with a 320-point sidebar and realistic resource names, including custom History ranges, a selected Pod and a large replica count.
