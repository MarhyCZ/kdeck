/// Empty drafts are invalid. Only an explicit All Namespaces choice uses
/// Kubernetes' cluster-wide path (the empty namespace segment).
public struct NamespaceScope: Sendable, Equatable {
    public static let all = Self(targets: [""])
    public static let standard = Self(targets: ["default"])
    public let targets: [String]
    public var isAll: Bool { self == .all }
    public var showsNamespaces: Bool { isAll || targets.count > 1 }
    public var label: String {
        if isAll { return "All Namespaces" }
        return targets.count == 1 ? targets[0] : "\(targets.count) namespaces"
    }
    public var summary: String { isAll ? label : targets.joined(separator: ", ") }

    private init(targets: [String]) { self.targets = targets }

    public init?(_ names: Set<String>) {
        guard !names.isEmpty, names.allSatisfy(Namespaces.valid) else { return nil }
        targets = Namespaces.sorted(Array(names))
    }

    /// Older versions saved a single string, including "" for All Namespaces.
    public init?(stored: Any?) {
        let values: [String]
        if let single = stored as? String {
            values = [single]
        } else if let list = stored as? [String] {
            values = list
        } else {
            return nil
        }
        if values == [""] { self = .all } else { self.init(Set(values)) }
    }

    public func contains(_ namespace: String) -> Bool { isAll || targets.contains(namespace) }
}

/// The popover owns this draft until Apply, independently of search results.
public struct NamespaceDraft: Sendable {
    public private(set) var names: Set<String>
    public private(set) var all: Bool

    public init(_ scope: NamespaceScope) {
        all = scope.isAll
        names = all ? [] : Set(scope.targets)
    }
    public var scope: NamespaceScope? { all ? .all : NamespaceScope(names) }

    public mutating func clear() {
        names.removeAll()
        all = false
    }
    public mutating func toggle(_ name: String) {
        if name.isEmpty {
            names.removeAll()
            all.toggle()
        } else if Namespaces.valid(name) {
            all = false
            if !names.insert(name).inserted { names.remove(name) }
        }
    }
}
