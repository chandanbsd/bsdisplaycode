import Foundation

/// Entries grouped by name, and under each name by the file they came from. A name such as `run` or
/// `__init__` can have tens of thousands of entries in a large project, so taking one file out must touch
/// only that file's entries and never scan the rest.
struct NameIndex<Element: Sendable>: Sendable {
    private var buckets: [String: [String: [Element]]] = [:]

    var names: Dictionary<String, [String: [Element]]>.Keys { buckets.keys }

    /// Everything filed under `name`, in a stable order (by file).
    subscript(name: String) -> [Element] {
        guard let files = buckets[name] else { return [] }
        return files.count == 1 ? files.values.first ?? [] : files.sorted { $0.key < $1.key }.flatMap(\.value)
    }

    /// Everything one file has under `name`, without looking at the others.
    func entries(named name: String, in file: String) -> [Element] {
        buckets[name]?[file] ?? []
    }

    mutating func insert(_ element: Element, name: String, file: String) {
        buckets[name, default: [:]][file, default: []].append(element)
    }

    mutating func remove(file: String, names: some Sequence<String>) {
        for name in Set(names) {
            buckets[name]?[file] = nil
            if buckets[name]?.isEmpty == true { buckets[name] = nil }
        }
    }
}
