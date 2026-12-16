import KdeckKit
import SwiftUI

struct NamespacePicker: View {
    @Bindable var space: Workspace
    @State private var draft: NamespaceDraft
    @State private var search = ""
    @State private var cursor: String?
    @FocusState private var searching: Bool

    init(space: Workspace) {
        self.space = space
        _draft = State(initialValue: NamespaceDraft(space.scope))
    }

    var body: some View {
        let manual = space.namespaces.isEmpty
        let available = Set(space.namespaces).union(space.scope.isAll ? [] : space.scope.targets).union(draft.names)
        let names = Namespaces.sorted(Array(available), search: manual ? "" : search)
        let showAll = (space.allAllowed || draft.all) && search.isEmpty
        let options = (showAll ? [""] : []) + names
        let candidate = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let canAdd = Namespaces.valid(candidate) && !draft.names.contains(candidate)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Choose Namespaces").font(.headline)
                Spacer()
                Text(space.connectionName).foregroundStyle(.secondary).lineLimit(1)
            }
            HStack {
                TextField(manual ? "Enter a namespace" : "Search namespaces", text: $search)
                    .textFieldStyle(.roundedBorder).focused($searching)
                    .onSubmit {
                        if let cursor, options.contains(cursor) {
                            draft.toggle(cursor)
                        } else if manual {
                            if canAdd { add(candidate) }
                        } else if let name = names.first {
                            draft.toggle(name)
                        }
                    }
                    .onChange(of: search) { cursor = nil }
                    .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                        guard !options.isEmpty else { return .ignored }
                        let down = press.key == .downArrow
                        let i = cursor.flatMap { options.firstIndex(of: $0) } ?? (down ? -1 : options.count)
                        cursor = options[min(options.count - 1, max(0, i + (down ? 1 : -1)))]
                        return .handled
                    }
                if manual {
                    Button("Add") { add(candidate) }.disabled(!canAdd)
                }
            }
            if manual {
                Text("Namespace discovery is unavailable. Add each namespace you can access.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if showAll {
                row("All Namespaces", value: "")
                Divider()
            }
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(names.filter { !Namespaces.system($0) }, id: \.self) { row($0, value: $0) }
                        if names.contains(where: Namespaces.system) {
                            Divider().padding(.vertical, 4)
                            Text("System").font(.subheadline.bold()).foregroundStyle(.secondary).padding(.leading, 8)
                            ForEach(names.filter(Namespaces.system), id: \.self) { row($0, value: $0) }
                        }
                    }
                }
                .overlay {
                    if names.isEmpty {
                        Text(manual ? "No namespaces added" : "No matching namespaces").foregroundStyle(.secondary)
                    }
                }
                .onChange(of: cursor) { if let cursor { reader.scrollTo(cursor) } }
            }.frame(height: min(320, max(80, CGFloat(available.count * 32 + 38))))
            Divider()
            HStack {
                Text(draft.all ? "All selected" : "\(draft.names.count) selected")
                    .foregroundStyle(.secondary).monospacedDigit()
                Button("Clear") { draft.clear() }.buttonStyle(.link).disabled(draft.scope == nil)
                Spacer()
                Button("Cancel") { space.showNamespace = false }.keyboardShortcut(.cancelAction)
                Button("Apply") {
                    guard let next = draft.scope else { return }
                    space.showNamespace = false
                    if next != space.scope { space.switchScope(next) }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command)
                    .disabled(draft.scope == nil || (manual && !candidate.isEmpty))
            }
        }.padding(16).frame(width: 360).onAppear { searching = true }
    }
    private func add(_ name: String) {
        draft.toggle(name)
        search = ""
        searching = true
    }
    private func row(_ label: String, value: String) -> some View {
        let checked = value.isEmpty ? draft.all : draft.names.contains(value)
        return Toggle(isOn: Binding(get: { checked }, set: { _ in draft.toggle(value) })) {
            Text(label).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }.toggleStyle(.checkbox)
            .padding(.horizontal, 8).frame(height: 32)
            .background(checked ? Color.accentColor.opacity(0.10) : .clear, in: .rect(cornerRadius: 8))
            .id(value)
            .overlay {
                if cursor == value {
                    RoundedRectangle(cornerRadius: 8).stroke(.tint, lineWidth: 2).allowsHitTesting(false)
                }
            }
            .help(label)
    }
}

struct ContextSheet: View {
    @Bindable var space: Workspace
    @State private var query = ""
    var body: some View {
        let options = space.connections.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        VStack(alignment: .leading, spacing: 16) {
            Text("Choose Context").font(.title2.bold())
            TextField("Search contexts", text: $query).textFieldStyle(.roundedBorder)
                .onSubmit { if let first = options.first { space.choose(first) } }
            List(options) { item in
                Button {
                    space.choose(item)
                } label: {
                    VStack(alignment: .leading) {
                        Text(item.name).fontWeight(.medium)
                        Text(item.server).font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }.overlay { if options.isEmpty { Text("No matching contexts").foregroundStyle(.secondary) } }
            HStack {
                Spacer()
                Button("Cancel") { space.showContext = false }.keyboardShortcut(.cancelAction)
            }
        }.padding(20).frame(width: 500, height: 420)
    }
}

struct TrustSheet: View {
    @Bindable var space: Workspace
    let context: Connection
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Review Connection", systemImage: "checkmark.shield").font(.title2.bold())
            Text("Connect only if you trust this server and the referenced credentials.")
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
                InfoRow("Context", context.name)
                InfoRow("Server", context.server)
                InfoRow("Identity", context.account.or(context.userName))
                InfoRow("Credentials", context.auth)
                if context.google { InfoRow("Helper", (try? CLI.locate("gke-gcloud-auth-plugin")) ?? "Missing") }
                ForEach(context.files, id: \.self) { path in InfoRow("Read file", path) }
            }.textSelection(.enabled)
            Text("kdeck remembers this connection on this Mac. Your terminal’s context stays unchanged.").font(.callout)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { space.pending = nil }.keyboardShortcut(.cancelAction)
                Button("Connect") { space.connect(context) }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 520)
    }
}
struct ClusterInfo: View {
    let space: Workspace
    @State private var version = "Checking…"
    @State private var nodes = "Checking…"
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Cluster Details").font(.headline)
            Grid(alignment: .leading, verticalSpacing: 12) {
                InfoRow("Context", space.connectionName)
                InfoRow("Server", space.active?.server ?? "Sample cluster")
                InfoRow("Account", space.active?.account.or(space.active?.userName ?? "") ?? Demo.binding.account)
                InfoRow("Kubernetes", version)
                InfoRow("Nodes", nodes)
            }.textSelection(.enabled)
        }.padding(20).frame(width: 400).task(id: space.api.map(ObjectIdentifier.init)) {
            if space.demo {
                version = "Sample"
                nodes = "3 of 3 ready"
                return
            }
            guard let api = space.api else {
                version = space.loading ? "Connecting…" : "Unavailable"
                nodes = version
                return
            }
            version = (try? await api.get("version").gitVersion.text) ?? "Unavailable"
            if let list = try? await api.list("api/v1/nodes").0 {
                let ready = list.filter {
                    $0.status.conditions.list.contains { $0.type.text == "Ready" && $0.status.text == "True" }
                }.count
                nodes = "\(ready) of \(list.count) ready"
            } else {
                nodes = "Unavailable"
            }
        }
    }
}
