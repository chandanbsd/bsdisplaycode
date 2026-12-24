import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("WorkspaceDirectory")
struct WorkspaceDirectoryTests {
    private let folder: TemporaryDirectory

    init() throws { folder = try TemporaryDirectory() }

    private func write(_ data: Data, to path: String) throws {
        let url = folder.url.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    @Test("Lists the files with text in name order, without those of hidden, generated or linked folders")
    func listing() throws {
        for path in ["B10.swift", "B9.swift", "App.xcodeproj/project.pbxproj", "service/.python-version", "image.png",
                     ".git/config.json", "node_modules/x/index.json", "Tool.app/Info.plist"] {
            try write(Data("x".utf8), to: path)
        }
        try write(Data([0, 1, 2]), to: "data.unknown")
        try write(Data([0, 5, 22, 7]), to: "._B9.swift")
        try write(Data("name,total\n".utf8), to: "orders.csv")
        try write(Data("#!/bin/sh\n".utf8), to: "run")
        try write(Data("* text=auto\n".utf8), to: ".gitattributes")
        try write(Data(repeating: 0x61, count: PlainText.maxFileSize + 1), to: "huge.log")
        try write(Data(), to: "outside/secret.swift")
        try FileManager.default.createSymbolicLink(
            at: folder.url.appending(path: "link"), withDestinationURL: folder.url.appending(path: "outside")
        )
        let directory = try WorkspaceDirectory(root: folder.url)
        #expect(directory.paths == [
            ".gitattributes", "App.xcodeproj/project.pbxproj", "B9.swift", "B10.swift", "orders.csv", "outside/secret.swift", "run",
            "service/.python-version",
        ])
    }

    @Test("Decodes text by its byte order mark, and binary property lists as XML")
    func decoding() throws {
        for (mark, encoding) in [
            ([0xFF, 0xFE], String.Encoding.utf16LittleEndian), ([0xFE, 0xFF], .utf16BigEndian), ([0xEF, 0xBB, 0xBF], .utf8),
            ([0xFF, 0xFE, 0, 0], .utf32LittleEndian),
        ] as [([UInt8], String.Encoding)] {
            try write(Data(mark) + #require("let é = 1".data(using: encoding)), to: "a.swift")
            #expect(try WorkspaceDirectory(root: folder.url).text(at: "a.swift") == "let é = 1")
        }
        try write(PropertyListSerialization.data(fromPropertyList: ["Key": "Value"], format: .binary, options: 0), to: "a.plist")
        #expect(try WorkspaceDirectory(root: folder.url).text(at: "a.plist").contains("<key>Key</key>"))
    }
}
