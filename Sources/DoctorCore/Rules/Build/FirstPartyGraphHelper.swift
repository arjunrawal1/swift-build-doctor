import Foundation

/// Cycle-safe graph helpers over first-party modules within a build scope.
enum FirstPartyGraphHelper {
    struct Chain {
        let modules: [ModuleID]
        let totalSwiftLines: Int

        var depth: Int { modules.count }
    }

    static func firstPartyDAG(model: BuildModel, summary: ScopeSummary) -> (
        nodes: Set<ModuleID>,
        outgoing: [ModuleID: [ModuleID]],
        incoming: [ModuleID: [ModuleID]]
    ) {
        let nodes = Set(
            summary.scope.modules.filter { id in
                guard let module = model.modules[id] else { return false }
                return module.origin.isFirstParty
            }
        )
        var outgoing = [ModuleID: [ModuleID]]()
        var incoming = [ModuleID: [ModuleID]]()
        for id in nodes {
            outgoing[id] = []
            incoming[id] = []
        }
        for id in nodes {
            guard let module = model.modules[id] else { continue }
            var seen = Set<ModuleID>()
            for dep in module.dependencies {
                guard dep.module != id,
                      nodes.contains(dep.module),
                      summary.scope.applies(dep.platforms, to: id),
                      seen.insert(dep.module).inserted
                else { continue }
                outgoing[id, default: []].append(dep.module)
                incoming[dep.module, default: []].append(id)
            }
            outgoing[id]?.sort()
        }
        for key in incoming.keys {
            incoming[key]?.sort()
        }
        return (nodes, outgoing, incoming)
    }

    /// Computes the deepest and heaviest dependency chains (from top-level consumer down to leaf).
    static func criticalChains(model: BuildModel, summary: ScopeSummary) -> (deepest: Chain?, heaviest: Chain?) {
        let (nodes, outgoing, _) = firstPartyDAG(model: model, summary: summary)
        guard !nodes.isEmpty else { return (nil, nil) }

        let lines = summary.swiftLinesByModule
        var depthMemo = [ModuleID: [ModuleID]]()
        var weightMemo = [ModuleID: (weight: Int, path: [ModuleID])]()

        func bestDepth(from node: ModuleID, visiting: inout Set<ModuleID>) -> [ModuleID] {
            if let cached = depthMemo[node] { return cached }
            visiting.insert(node)
            var bestChild = [ModuleID]()
            for next in outgoing[node] ?? [] where !visiting.contains(next) {
                let candidate = bestDepth(from: next, visiting: &visiting)
                if candidate.count > bestChild.count ||
                    (candidate.count == bestChild.count && lexLess(candidate, bestChild))
                {
                    bestChild = candidate
                }
            }
            visiting.remove(node)
            let result = [node] + bestChild
            depthMemo[node] = result
            return result
        }

        func bestWeight(from node: ModuleID, visiting: inout Set<ModuleID>) -> (weight: Int, path: [ModuleID]) {
            if let cached = weightMemo[node] { return cached }
            visiting.insert(node)
            var bestChild: (weight: Int, path: [ModuleID]) = (0, [])
            for next in outgoing[node] ?? [] where !visiting.contains(next) {
                let candidate = bestWeight(from: next, visiting: &visiting)
                if candidate.weight > bestChild.weight ||
                    (candidate.weight == bestChild.weight && lexLess(candidate.path, bestChild.path))
                {
                    bestChild = candidate
                }
            }
            visiting.remove(node)
            let total = (lines[node] ?? 0) + bestChild.weight
            let result = (total, [node] + bestChild.path)
            weightMemo[node] = result
            return result
        }

        var deepestPath = [ModuleID]()
        var heaviestResult: (weight: Int, path: [ModuleID]) = (0, [])

        for node in nodes.sorted() {
            var visitingDepth = Set<ModuleID>()
            let dPath = bestDepth(from: node, visiting: &visitingDepth)
            if dPath.count > deepestPath.count ||
                (dPath.count == deepestPath.count && lexLess(dPath, deepestPath))
            {
                deepestPath = dPath
            }

            var visitingWeight = Set<ModuleID>()
            let wRes = bestWeight(from: node, visiting: &visitingWeight)
            if wRes.weight > heaviestResult.weight ||
                (wRes.weight == heaviestResult.weight && lexLess(wRes.path, heaviestResult.path))
            {
                heaviestResult = wRes
            }
        }

        let deepest: Chain? = deepestPath.isEmpty
            ? nil
            : Chain(modules: deepestPath, totalSwiftLines: deepestPath.reduce(0) { $0 + (lines[$1] ?? 0) })
        let heaviest: Chain? = heaviestResult.path.isEmpty
            ? nil
            : Chain(modules: heaviestResult.path, totalSwiftLines: heaviestResult.weight)
        return (deepest, heaviest)
    }

    /// Returns `true` when `moduleName` already participates in an `*Interface` / `*Impl`
    /// split in the project graph (e.g. a companion `<Name>Impl` or `<Name>Implementation`
    /// target already exists, or `<Name>` itself ends in `Impl`/`Implementation`).
    static func hasCompanionImpl(moduleName: String, in allModuleNames: Set<String>) -> Bool {
        if moduleName.hasSuffix("Impl") || moduleName.hasSuffix("Implementation") {
            return true
        }
        let stem: String
        if moduleName.hasSuffix("Interface") {
            stem = String(moduleName.dropLast("Interface".count))
        } else if moduleName.hasSuffix("Interfaces") {
            stem = String(moduleName.dropLast("Interfaces".count))
        } else {
            stem = moduleName
        }
        guard !stem.isEmpty else { return false }
        return allModuleNames.contains("\(stem)Impl")
            || allModuleNames.contains("\(stem)Implementation")
    }

    private static func lexLess(_ lhs: [ModuleID], _ rhs: [ModuleID]) -> Bool {
        if rhs.isEmpty { return !lhs.isEmpty }
        for (a, b) in zip(lhs, rhs) {
            if a != b { return a < b }
        }
        return lhs.count < rhs.count
    }
}
