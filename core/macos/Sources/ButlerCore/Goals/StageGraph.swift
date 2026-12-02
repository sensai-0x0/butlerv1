import Foundation

/// An acyclic stage-dependency graph. Built once per blueprint or plan; immutable afterwards.
/// Every list it returns follows the original stage declaration order, so output is deterministic.
public struct StageGraph: Sendable, Equatable {
    public enum GraphError: Error, Equatable, Sendable {
        case duplicateStage(String)
        case unknownDependency(stage: String, dependency: String)
        case selfDependency(String)
        case cycle([String])
    }

    public let order: [String]
    private let parents: [String: [String]]
    private let children: [String: [String]]

    public init(_ stages: [GoalBlueprint.Stage]) throws {
        try self.init(edges: stages.map { ($0.id, $0.dependsOn) })
    }

    /// `edges` pairs each stage id with the ids it depends on, in declaration order.
    public init(edges: [(id: String, dependsOn: [String])]) throws {
        var seen = Set<String>()
        for edge in edges {
            guard seen.insert(edge.id).inserted else { throw GraphError.duplicateStage(edge.id) }
        }
        var parents: [String: [String]] = [:]
        var children: [String: [String]] = [:]
        for edge in edges {
            for dep in edge.dependsOn {
                if dep == edge.id { throw GraphError.selfDependency(dep) }
                guard seen.contains(dep) else {
                    throw GraphError.unknownDependency(stage: edge.id, dependency: dep)
                }
            }
            parents[edge.id] = edge.dependsOn
        }
        let order = edges.map(\.id)
        for id in order {
            children[id] = order.filter { (parents[$0] ?? []).contains(id) }
        }
        if let cycle = Self.findCycle(order: order, parents: parents) { throw GraphError.cycle(cycle) }
        self.order = order
        self.parents = parents
        self.children = children
    }

    public func directDependencies(of id: String) -> [String] { parents[id] ?? [] }
    public func directDependents(of id: String) -> [String] { children[id] ?? [] }

    /// Every stage `id` transitively depends on, in declaration order.
    public func ancestors(of id: String) -> [String] { reach(from: id, along: parents) }

    /// Every stage that transitively depends on `id`, in declaration order.
    public func descendants(of id: String) -> [String] { reach(from: id, along: children) }

    /// A dependency-respecting order (Kahn's algorithm, ties broken by declaration order).
    public var topologicalOrder: [String] {
        var remaining = Dictionary(uniqueKeysWithValues: order.map { ($0, Set(parents[$0] ?? [])) })
        var result: [String] = []
        while let next = order.first(where: { remaining[$0]?.isEmpty == true }) {
            result.append(next)
            remaining[next] = nil
            for key in remaining.keys { remaining[key]?.remove(next) }
        }
        return result
    }

    private func reach(from id: String, along edges: [String: [String]]) -> [String] {
        var found = Set<String>()
        var stack = edges[id] ?? []
        while let next = stack.popLast() {
            if found.insert(next).inserted { stack.append(contentsOf: edges[next] ?? []) }
        }
        return order.filter(found.contains)
    }

    private static func findCycle(order: [String], parents: [String: [String]]) -> [String]? {
        var state: [String: Int] = [:] // 1 = on path, 2 = done
        func visit(_ node: String, _ path: [String]) -> [String]? {
            state[node] = 1
            for next in parents[node] ?? [] {
                if state[next] == 1, let start = path.firstIndex(of: next) { return Array(path[start...]) + [next] }
                if state[next] == nil, let found = visit(next, path + [next]) { return found }
            }
            state[node] = 2
            return nil
        }
        for id in order where state[id] == nil {
            if let found = visit(id, [id]) { return found }
        }
        return nil
    }

    public static func == (lhs: StageGraph, rhs: StageGraph) -> Bool {
        lhs.order == rhs.order && lhs.parents == rhs.parents
    }
}
