import Foundation

/// How a set of Python files is laid out for `import`.
struct PythonImportScope: Hashable, Sendable {
    /// Directories that imports start from, relative to the workspace or library root. `""` is the root itself.
    let roots: [String]
    /// Whether a module that no root contains may be found by a unique path ending.
    let allowsSuffixMatch: Bool
    /// Whether a module that is not indexed is reported as `external`, so its file can be loaded next.
    let reportsUnloadedModules: Bool

    static func workspace(roots: [String]) -> PythonImportScope {
        PythonImportScope(roots: roots, allowsSuffixMatch: true, reportsUnloadedModules: false)
    }

    /// A library loads its files as they are needed. A suffix match among the few that are loaded could find the
    /// wrong module, so only the roots count.
    static func library(roots: [String]) -> PythonImportScope {
        PythonImportScope(roots: roots, allowsSuffixMatch: false, reportsUnloadedModules: true)
    }
}
