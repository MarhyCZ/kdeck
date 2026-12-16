# kdeck on Mac

Use native SwiftUI navigation, toolbar, table, inspector and sheet behavior. Follow the Mac’s current accent and appearance. Use the sidebar for context, the toolbar for scope and the detail area for the selected workload. Keep command equivalents visible in the menus.

- Use four aligned statistics in the overview and a single compact identity strip in detail. Allow long names to truncate in the middle with their full value available on hover.
- Center the workload tabs in one 36-point glass capsule. Inset the 28-point selection by 4 points on every side and make the whole segment clickable. A tab change updates the selection immediately. Defer construction of that page and cancel superseded work. Keep live streams and metric polling scoped to the visible page.
- Keep the native sidebar selection, the cluster name and its project and location legible. Collapse toolbar scope controls to icons and a count when space is tight.
- In Health, align the rollout and Pod panels. Use the same Pod order and hover selection in both charts. Give missing data a textual explanation.
- Rollout.tint assigns semantic status colors. Pair status with words. Reserve red for stalled progress, orange for warnings, blue for updates and green for completion. Scaled-to-zero and unavailable values are secondary.
- Use system text styles. Use monospaced digits for counts and timestamps, monospaced text for image references and messages, and selectable text for detailed payloads.
- Keep table rows compact. Use 20-point content margins, 16-point control groups and smaller gaps within a group. Use standard system surfaces in both appearances.
- Show a checkmark for the selected namespace and a focus outline for keyboard navigation. Order user namespaces before System in both search and browsing.
- Keep sample mode clearly labeled. Confirm all real writes in a dedicated sheet and show server-observed results in Rollouts.
- The Dock icon uses a blue background and two white vector layers to depict stacked resources. The build uses a flat icon from those layers if Icon Composer export is unavailable.
