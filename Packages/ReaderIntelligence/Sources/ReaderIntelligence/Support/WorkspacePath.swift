import Foundation

/// Paths of folders and files relative to a workspace, where the workspace itself is an empty path.
enum WorkspacePath {
    /// Whether `path` is `directory` or something in it.
    static func contains(_ path: String, in directory: String) -> Bool {
        directory.isEmpty || path == directory || path.hasPrefix(directory + "/")
    }

    /// `relative` as seen from `directory`, with `.` and `..` resolved. A path that leaves the workspace keeps
    /// its `..`, so it matches no file.
    static func joining(_ directory: String, _ relative: String) -> String {
        var parts = directory.split(separator: "/").map(String.init)
        for part in relative.split(separator: "/") where part != "." {
            if part == "..", let last = parts.last, last != ".." {
                parts.removeLast()
            } else {
                parts.append(String(part))
            }
        }
        return parts.joined(separator: "/")
    }

    /// The folder of a file and every folder around it, innermost first.
    static func ancestors(of path: String) -> [String] {
        var directory = (path as NSString).deletingLastPathComponent
        var result = [directory]
        while !directory.isEmpty {
            directory = (directory as NSString).deletingLastPathComponent
            result.append(directory)
        }
        return result
    }
}
