import Foundation

/// The folders the app keeps its files in.
enum StorageDirectory: String {
    // In Application Support, so they stay readable offline. Their names are part of what is already on devices.
    case repositories = "Repositories"
    case nuGetPackages = "Packages"
    case javaSources = "JavaSources"
    case pythonSources = "PythonSources"
    case swiftSources = "SwiftStdlib"
    case rustSources = "RustSources"
    case goSources = "GoSources"
    case elixirSources = "ElixirSources"
    case frameworkRules = "FrameworkRules"
    case conversations = "Conversations"
    // In Caches: iPadOS may delete an index to free space, and it is rebuilt without a network.
    case indexes = "Indexes"

    var url: URL {
        let base: URL = self == .indexes ? .cachesDirectory : .applicationSupportDirectory
        return base.appending(path: rawValue, directoryHint: .isDirectory)
    }

    /// Creates the folder and keeps it out of device backups. Most of it can be downloaded again, and conversations have
    /// code in them, which leaves the iPad only when the person asks.
    @discardableResult
    func create() throws -> URL {
        var url = url
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        return url
    }
}
