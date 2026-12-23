import Foundation

/// Which files code in a Java build can see: its own module, the modules it declares, and the source archives
/// of the releases it declares. Test scopes are visible to tests only.
struct JavaVisibility: Sendable {
    /// What one scope of a module can reach.
    fileprivate struct Reach {
        /// Directories of other modules in the workspace.
        var modules: Set<String> = []
        /// Downloaded source folders, each ending in `/`.
        var libraries: Set<String> = []
    }

    private var main: [String: Reach] = [:]
    private var test: [String: Reach] = [:]
    private var roots: Set<String> = []

    /// - Parameter libraries: The folder of each downloaded source archive.
    init(_ projects: [JavaProject] = [], libraries: [JavaRelease: String] = [:]) {
        let builds = projects.filter(\.isBuild)
        for build in builds {
            let root = build.directory
            roots.insert(root)
            if !build.isMaven {
                main[root, default: Reach()].modules.formUnion(
                    build.modules.map { $0.replacingOccurrences(of: ":", with: "/") }
                )
            }
            for dependency in build.dependencies where dependency.isActive {
                var reach = Reach()
                if let version = dependency.version {
                    reach.modules = Set(builds.filter {
                        $0.coordinate == dependency.module && $0.release == version
                    }.map(\.directory))
                }
                if let folder = dependency.release.flatMap({ libraries[$0] }) { reach.libraries = [folder + "/"] }
                if dependency.isTestOnly {
                    test[root, default: Reach()].formUnion(reach)
                } else {
                    main[root, default: Reach()].formUnion(reach)
                }
            }
        }
    }

    func allows(_ path: String, from source: String) -> Bool {
        if source.hasPrefix("/") { return isSameLibrary(path, source) }
        guard let origin = module(of: source) else { return !path.hasPrefix("/") && module(of: path) == nil }

        var pending = [origin]
        if source.contains("src/test/") {
            let reach = test[origin] ?? Reach()
            if reach.libraries.contains(where: path.hasPrefix) { return true }
            pending += reach.modules
        }
        let destination = path.hasPrefix("/") ? nil : module(of: path)
        var visited: Set<String> = []
        while let current = pending.popLast() {
            guard visited.insert(current).inserted else { continue }
            if current == destination { return true }
            let reach = main[current] ?? Reach()
            if reach.libraries.contains(where: path.hasPrefix) { return true }
            pending += reach.modules
        }
        return false
    }

    private func isSameLibrary(_ path: String, _ source: String) -> Bool {
        (Array(main.values) + Array(test.values)).contains { reach in
            reach.libraries.contains { source.hasPrefix($0) && path.hasPrefix($0) }
        }
    }

    /// The directory of the innermost build that holds `path`.
    private func module(of path: String) -> String? {
        roots.filter { $0.isEmpty || path.hasPrefix($0 + "/") }.max { $0.count < $1.count }
    }
}

fileprivate extension JavaVisibility.Reach {
    mutating func formUnion(_ other: Self) {
        modules.formUnion(other.modules)
        libraries.formUnion(other.libraries)
    }
}
