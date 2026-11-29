// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Wire

/// A window's elements as rendered for one read: each element with its element ID and line text.
/// Revisions follow one another: each read is matched against the window's previous revision, so
/// an element keeps its ID for as long as it exists.
public struct Revision: Sendable {
    public let window: Window
    public let appName: String
    public let lineage: String
    public let complete: Bool
    public let roots: [Rendered]
    /// Every element in tree order, with its depth.
    public let lines: [Line]

    public struct Rendered: Sendable {
        public let id: ElementID
        /// The element without its children, which are `children` here.
        public let element: Element
        /// The line after the ID.
        public let text: String
        public let children: [Rendered]
    }

    public struct Line: Sendable, Equatable {
        public let id: ElementID
        public let depth: Int
        public let text: String
        public let parent: ElementID?
    }

    /// Renders `read`, giving each element the ID it had in `previous` when the two are the same
    /// element, and a new ID from `ids` otherwise.
    ///
    /// Matching works one sibling list at a time, top down, and only under parents that matched:
    /// first the common prefix by identity, then the rest by identity through a dictionary. If
    /// matched elements changed order, those on the longest increasing run of old positions keep
    /// their IDs and the others count as new. An element that moved to another parent is new too,
    /// so a view an app reuses for another row cannot carry a stale ID across.
    public init(_ read: WindowRead, previous: Revision?, ids: inout ElementIDs, cut: (String) -> String = { $0 }) {
        let sameLineage = previous?.lineage == read.lineage
        window = read.window
        appName = read.appName
        lineage = read.lineage
        complete = read.complete
        let elements = Self.simplified(read.roots)
        roots = Self.match(old: sameLineage ? previous?.roots ?? [] : [], new: elements, ids: &ids, cut: cut)
        var lines: [Line] = []
        Self.flatten(roots, depth: 0, parent: nil, into: &lines)
        self.lines = lines
    }

    /// A saved value's path (or a failed export) is presentation. Compare what the app
    /// disclosed before treating a difference in the printed tree as evidence of input.
    func hasSameContent(as other: Revision) -> Bool {
        func equal(_ lhs: [Rendered], _ rhs: [Rendered]) -> Bool {
            guard lhs.count == rhs.count else { return false }
            for (left, right) in zip(lhs, rhs) {
                if left.text != right.text || left.element.value != right.element.value {
                    guard left.element.value != nil || right.element.value != nil,
                        ElementText.line(left.element) == ElementText.line(right.element)
                    else { return false }
                }
                if !equal(left.children, right.children) { return false }
            }
            return true
        }
        return equal(roots, other.roots)
    }

    /// The rendered element with this ID.
    public func element(_ id: ElementID) -> Rendered? {
        firstElement { $0.id == id }
    }

    /// Visit the tree in printed order, stopping at the first match.
    func firstElement(where matches: (Rendered) -> Bool) -> Rendered? {
        func find(_ nodes: [Rendered]) -> Rendered? {
            for node in nodes {
                if matches(node) { return node }
                if let found = find(node.children) { return found }
            }
            return nil
        }
        return find(roots)
    }

    public var ids: Set<ElementID> { Set(lines.map(\.id)) }

    private static func match(
        old: [Rendered], new: [Element], ids: inout ElementIDs, cut: (String) -> String
    ) -> [Rendered] {
        if old.isEmpty { return new.map { fresh($0, ids: &ids, cut: cut) } }
        var result: [Rendered] = []
        result.reserveCapacity(new.count)
        var prefix = 0
        while prefix < min(old.count, new.count), let identity = new[prefix].identity,
            old[prefix].element.identity == identity
        {
            result.append(inherit(old[prefix], new[prefix], ids: &ids, cut: cut))
            prefix += 1
        }
        if prefix == new.count { return result }
        // Later old duplicates overwrite earlier ones; a later new duplicate finds nothing left.
        var remaining: [ElementIdentity: (offset: Int, node: Rendered)] = [:]
        for offset in prefix..<old.count {
            if let identity = old[offset].element.identity { remaining[identity] = (offset, old[offset]) }
        }
        let rest = Array(new[prefix...])
        var positions: [(index: Int, offset: Int)] = []
        var claimed: Set<ElementIdentity> = []
        for (index, element) in rest.enumerated() {
            guard let identity = element.identity, !claimed.contains(identity), let hit = remaining[identity] else {
                continue
            }
            claimed.insert(identity)
            positions.append((index, hit.offset))
        }
        let kept = Set(longestIncreasingRun(positions))
        for (index, element) in rest.enumerated() {
            if let identity = element.identity, kept.contains(index), let hit = remaining.removeValue(forKey: identity)
            {
                result.append(inherit(hit.node, element, ids: &ids, cut: cut))
            } else {
                result.append(fresh(element, ids: &ids, cut: cut))
            }
        }
        return result
    }

    private static func inherit(
        _ old: Rendered, _ element: Element, ids: inout ElementIDs, cut: (String) -> String
    ) -> Rendered {
        var bare = element
        bare.children = []
        return Rendered(
            id: old.id, element: bare, text: ElementText.line(element, cut: cut),
            children: match(old: old.children, new: element.children, ids: &ids, cut: cut))
    }

    /// A new element and its whole subtree get new IDs, in tree order.
    private static func fresh(_ element: Element, ids: inout ElementIDs, cut: (String) -> String) -> Rendered {
        let id = ids.next()
        var bare = element
        bare.children = []
        return Rendered(
            id: id, element: bare, text: ElementText.line(element, cut: cut),
            children: element.children.map { fresh($0, ids: &ids, cut: cut) })
    }

    /// The indexes (into `positions`) on one longest run whose offsets increase: those keep their IDs.
    /// When the offsets already increase, all of them.
    static func longestIncreasingRun(_ positions: [(index: Int, offset: Int)]) -> [Int] {
        guard !positions.isEmpty else { return [] }
        if zip(positions, positions.dropFirst()).allSatisfy({ $0.offset < $1.offset }) {
            return positions.map(\.index)
        }
        // Patience sorting: tails[k] is the position ending the best run of length k + 1.
        var tails: [Int] = []
        var previous = [Int](repeating: -1, count: positions.count)
        for (position, entry) in positions.enumerated() {
            var low = 0
            var high = tails.count
            while low < high {
                let middle = (low + high) / 2
                if positions[tails[middle]].offset < entry.offset { low = middle + 1 } else { high = middle }
            }
            if low > 0 { previous[position] = tails[low - 1] }
            if low == tails.count { tails.append(position) } else { tails[low] = position }
        }
        var run: [Int] = []
        var position = tails.last ?? -1
        while position >= 0 {
            run.append(positions[position].index)
            position = previous[position]
        }
        return run.reversed()
    }

    private static func flatten(_ nodes: [Rendered], depth: Int, parent: ElementID?, into lines: inout [Line]) {
        for node in nodes {
            lines.append(Line(id: node.id, depth: depth, text: node.text, parent: parent))
            flatten(node.children, depth: depth + 1, parent: node.id, into: &lines)
        }
    }

    /// Containers that say nothing are left out: a group with no text, no state and no children is
    /// dropped, and one with a single child gives way to that child.
    static func simplified(_ elements: [Element]) -> [Element] {
        elements.flatMap { element -> [Element] in
            var element = element
            element.children = simplified(element.children)
            guard structuralRoles.contains(element.role), !element.focused,
                ElementText.states(element).isEmpty, ElementText.detail(element, cut: { $0 }).isEmpty
            else { return [element] }
            return element.children.count <= 1 ? element.children : [element]
        }
    }

    private static let structuralRoles: Set<String> = [
        "AXGroup", "AXUnknown", "AXLayoutArea", "AXLayoutItem", "AXSplitGroup",
    ]
}

/// The session's element IDs: one counter that never goes back, so an ID names one element for a
/// whole conversation, across apps, windows and full re-reads.
public struct ElementIDs: Sendable, Equatable {
    public private(set) var nextValue: Int

    public init(startingAt nextValue: Int = 0) {
        self.nextValue = nextValue
    }

    public mutating func next() -> ElementID {
        defer { nextValue += 1 }
        return ElementID(nextValue)
    }
}
