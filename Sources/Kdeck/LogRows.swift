import KdeckKit
import SwiftUI

struct LogRows: View {
    @Bindable var logs: LogModel
    @State private var gestureStart: (y: CGFloat, request: UUID?)?
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("Time (UTC)").frame(width: 84, alignment: .leading)
                Text("Message").frame(maxWidth: .infinity, alignment: .leading)
                Text("Pod").frame(width: 192, alignment: .leading)
                Text("Container").frame(width: 100, alignment: .leading)
            }.font(.callout.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal, 16).frame(height: 32)
                .background(.quaternary.opacity(0.35))
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(logs.visible) { row in
                            HStack(alignment: .top, spacing: 12) {
                                Text(row.clock).frame(width: 84, alignment: .leading).foregroundStyle(.secondary).help(
                                    row.timestamp)
                                highlighted(row.message).frame(maxWidth: .infinity, alignment: .leading).lineLimit(
                                    logs.wrap ? nil : 1)
                                Text(row.pod).lineLimit(1).truncationMode(.middle).frame(
                                    width: 192, alignment: .leading
                                ).help(row.pod).foregroundStyle(.secondary)
                                Text(row.container).lineLimit(1).frame(width: 100, alignment: .leading).help(
                                    row.container
                                ).foregroundStyle(.secondary)
                            }.font(.system(.callout, design: .monospaced))
                                .padding(.horizontal, 16).padding(.vertical, 8)
                                .background(row.id == logs.selection ? Color.accentColor.opacity(0.2) : .clear)
                                .overlay(alignment: .bottom) { Divider().opacity(0.45) }
                                .contentShape(Rectangle()).id(row.id)
                                .accessibilityElement(children: .combine)
                                .accessibilityAddTraits(row.id == logs.selection ? .isSelected : [])
                                .accessibilityAction { logs.selection = row.id }
                                .accessibilityAction(named: "Show Payload") { logs.inspected = row }
                                .onTapGesture(count: 2) { logs.inspected = row }
                                .onTapGesture { logs.selection = row.id }
                                .contextMenu {
                                    Button("Show Payload") { logs.inspected = row }
                                    Button("Copy Entry") { copyText(row.original) }
                                    Button("Copy Pod Name") { copyText(row.pod) }
                                }
                        }
                    }
                }
                .focusable().focusEffectDisabled()
                .onKeyPress(.return) {
                    logs.inspected = logs.selected
                    return .handled
                }
                .onMoveCommand { direction in
                    guard direction == .up || direction == .down, !logs.visible.isEmpty else { return }
                    let i = logs.visible.firstIndex { $0.id == logs.selection } ?? -1
                    let row = logs.visible[min(logs.visible.count - 1, max(0, i + (direction == .up ? -1 : 1)))]
                    logs.selection = row.id
                    logs.reveal(row.id)
                }
                .onCopyCommand { logs.selected.map { [NSItemProvider(object: $0.original as NSString)] } ?? [] }
                .onScrollPhaseChange { _, phase, context in
                    let geometry = context.geometry
                    if phase == .interacting {
                        gestureStart = (geometry.contentOffset.y, logs.scrollRequest?.token)
                    } else if phase == .idle, let start = gestureStart {
                        gestureStart = nil
                        logs.scrolled(
                            start: start.y, end: geometry.contentOffset.y,
                            distanceToBottom: geometry.contentSize.height - geometry.visibleRect.maxY)
                        if logs.tail == .following, !logs.history, start.request != logs.scrollRequest?.token,
                            let last = logs.visible.last
                        {
                            reader.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
                .onChange(of: logs.scrollRequest) {
                    guard let request = logs.scrollRequest else { return }
                    if gestureStart == nil || request.anchor == .center {
                        reader.scrollTo(request.row, anchor: request.anchor)
                    }
                }
                .onChange(of: logs.filter) { gestureStart = nil }
                .onChange(of: logs.tail) { gestureStart = nil }
            }
        }
    }
    func highlighted(_ line: String) -> Text {
        guard !logs.find.isEmpty else { return Text(verbatim: line) }
        var string = AttributedString(line)
        if let range = string.range(of: logs.find, options: .caseInsensitive) {
            string[range].backgroundColor = Color.yellow.opacity(0.4)
        }
        return Text(string)
    }
}

struct LoggingSetup: View {
    let space: Workspace
    let logs: LogModel
    var monitoring = false
    @State private var draft = CloudBinding()
    @State private var warning = ""
    @Environment(\.dismiss) var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(monitoring ? "Connect Cloud Monitoring" : "Connect Cloud Logging").font(.title2.bold())
            Text(
                "Confirm the Google Cloud CLI account and cluster for logs and metrics on \(space.connectionName). The selected account can have different permissions from Kubernetes."
            )
            Form {
                TextField("Google account", text: $draft.account)
                TextField("Project ID", text: $draft.project)
                TextField("Region or zone", text: $draft.location)
                TextField("Cluster name", text: $draft.cluster)
            }
            if draft.account != space.active?.account && !draft.account.isEmpty {
                Text("Check the account. It differs from the cluster identity.").foregroundStyle(.orange)
            }
            if !warning.isEmpty { Text(warning).foregroundStyle(.orange) }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Connect") {
                    logs.resetHistory()
                    logs.config = draft
                    space.binding = draft
                    dismiss()
                }.disabled(!draft.valid || mismatch).keyboardShortcut(.defaultAction)
            }
            if mismatch {
                Text("These fields differ from the GKE context. Verify the project, location and cluster.")
                    .foregroundStyle(.orange)
            }
        }.padding(24).frame(width: 512).task {
            if let config = logs.config {
                draft = config
                return
            }
            if let known { draft = known }
            do { draft.account = try await CLI.account() } catch { warning = error.localizedDescription }
        }
    }
    var known: CloudBinding? {
        guard let parts = space.active?.gkeParts else { return nil }
        return CloudBinding(project: parts[1], location: parts[2], cluster: parts[3])
    }
    var mismatch: Bool {
        guard let known else { return false }
        return known.project != draft.project || known.location != draft.location || known.cluster != draft.cluster
    }
}
