import Foundation

/// Names a license by its text, for packages that state it no other way.
enum LicenseText {
    /// Phrases that a license has. One whose text repeats another's comes before it.
    private static let phrases: [(String, String)] = [
        ("apache license version 2.0", "Apache-2.0"), ("mozilla public license version 2.0", "MPL-2.0"),
        ("gnu affero general public license", "AGPL-3.0"), ("gnu lesser general public license", "LGPL"),
        ("gnu general public license", "GPL"), ("permission is hereby granted, free of charge", "MIT"),
        ("permission to use, copy, modify, and/or distribute this software for any purpose", "ISC"),
        ("permission to use, copy, modify, and distribute this software for any purpose", "ISC"),
        ("neither the name of", "BSD-3-Clause"), ("redistribution and use in source and binary forms", "BSD-2-Clause"),
        ("this is free and unencumbered software", "Unlicense"),
    ]

    static func identifier(of text: String) -> String? {
        let words = text.lowercased().split { $0.isWhitespace }.joined(separator: " ")
            .replacingOccurrences(of: "license, version", with: "license version")
        let found = phrases.filter { words.contains($0.0) }.map(\.1)
        guard let first = found.first else { return nil }
        // Some packages put parts under Apache and parts under MIT, with both texts in one file.
        return first == "Apache-2.0" && found.contains("MIT") ? "Apache-2.0 AND MIT" : first
    }
}
