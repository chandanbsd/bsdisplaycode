import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("ConfigHighlighting")
struct ConfigHighlightingTests {
    private let registry = LanguageRegistry.builtIn

    /// The colored parts of a source in order, such as `identifier name`. Links come last, on top of the colors.
    private func colors(_ source: String, _ language: LanguageID, links: Bool = false) -> [String] {
        registry.highlight(source, as: language).filter { $0.isLink == links }.map {
            "\($0.role.rawValue) \((source as NSString).substring(with: NSRange(location: $0.offset, length: $0.length)))"
        }
    }

    @Test("Recognizes configuration files by name, start and extension", arguments: [
        ("Dockerfile", LanguageID.dockerfile), ("dockerfile.dev", .dockerfile), ("Dockerfile-prod", .dockerfile), ("api.Dockerfile", .dockerfile),
        ("Containerfile", .dockerfile), ("Containerfile.build", .dockerfile), ("Dockerfile.dockerignore", .ignoreList),
        ("Dockerfile.md", .markdown), (".dockerignore", .ignoreList), (".containerignore", .ignoreList), ("docker-compose.yml", .yaml),
        ("web.container", .unitFile), ("data.volume", .unitFile), ("app.service", .unitFile), ("registries.conf", .toml),
        (".env", .environment), (".env.local", .environment), ("prod.env", .environment), ("Pipfile", .toml), ("Pipfile.lock", .json),
        ("Cargo.lock", .lockfile), ("gradle.properties", .gradle), ("application.properties", .properties), ("application.yml", .yaml),
        ("nginx.conf", .serverConfig), ("Caddyfile", .serverConfig), ("main.tf", .hcl), ("entrypoint.sh", .shell), ("Makefile", .makefile),
        (".editorconfig", .ini), (".gitmodules", .ini), (".prettierrc", .yaml), ("tsconfig.json", .json), (".tool-versions", .toolVersions),
        ("schema.sql", .javaResource),
    ])
    func recognition(name: String, language: LanguageID) {
        #expect(registry.descriptor(forPath: "app/\(name)")?.id == language)
    }

    @Test("Looks into hidden folders of configuration, and leaves out units that are no text")
    func folders() {
        for name in [".github", "app/.devcontainer", ".circleci"] {
            #expect(LanguageRegistry.shouldEnterDirectory(at: name, isPackage: false))
        }
        #expect(registry.exportVisibility(ofPath: ".github/workflows/ci.yml") == .shown)
        #expect(registry.visibility(ofPath: ".gitlab-ci.yml") == .shownIfText)
        #expect(registry.visibility(ofPath: "disk.image") == .shownIfText)
    }

    @Test("YAML keys, values, anchors, tags, blocks and comments")
    func yaml() {
        let source = """
        %YAML 1.2
        --- # start
        name: web # the name
        "quoted key": 'it''s'
        count: 3
        on: true
        base: &base !custom
          url: http://host:80/#x
        copy: *base
        script: |-
          key: value
            # not a comment

          "open
        list: [a, {b: 1.5}, "c, d"]
        - loose
        """
        #expect(colors(source, .yaml) == [
            "directive %YAML 1.2", "directive ---", "comment # start", "identifier name", "string web", "comment # the name",
            "identifier \"quoted key\"", "string 'it''s'", "identifier count", "number 3", "identifier on", "keyword true", "identifier base",
            "type &base", "directive !custom", "identifier url", "string http://host:80/#x", "identifier copy", "type *base",
            "identifier script", "keyword |-", "string   key: value\n    # not a comment\n\n  \"open", "identifier list", "string a",
            "identifier b", "number 1.5", "string \"c, d\"", "string loose",
        ])
        #expect(colors(source, .yaml, links: true) == ["identifier *base"])
    }

    @Test("Dockerfile instructions, flags, images, variables and heredocs")
    func dockerfile() {
        let source = """
        # escape=`
        FROM --platform=linux/arm64 alpine AS base
        ARG VERSION='1 2'
        RUN echo "$VERSION" '$VERSION' `
          # note
          && ls
        COPY <<-END /x
          FROM y
          END
        """
        #expect(colors(source, .dockerfile) == [
            "directive # escape=`", "keyword FROM", "identifier --platform=linux/arm64", "type alpine", "keyword AS", "type base", "keyword ARG",
            "identifier VERSION", "string '1 2'", "keyword RUN", "string \"$VERSION\"", "identifier $VERSION", "string '$VERSION'",
            "comment # note", "keyword COPY", "string   FROM y\n  END",
        ])
        #expect(colors(source, .dockerfile, links: true) == ["identifier VERSION"])
    }

    @Test("Formats in which every line stands on its own")
    func lines() {
        #expect(colors("# c\nexport A=${B}/x\n", .environment) == [
            "comment # c", "keyword export ", "identifier A", "string ${B}/x", "identifier ${B}",
        ])
        #expect(colors("! c\n  a.b = c\n", .properties) == ["comment ! c", "identifier a.b", "string = c"])
        #expect(colors("# c\n*.log\n!keep.log\n", .ignoreList) == ["comment # c", "directive !keep.log"])
        #expect(colors("elixir 1.17.3-otp-27 # c\n", .toolVersions) == ["identifier elixir", "number 1.17.3-otp-27", "comment # c"])
        #expect(colors("server {\n  root \"/a b\"; # c\n  set $x 1;\n}\n", .serverConfig) == [
            "identifier server", "identifier root", "string \"/a b\"", "comment  # c", "identifier set", "identifier $x",
        ])
    }

    @Test("Shell scripts, Makefiles, HCL and JSON with comments")
    func patterns() {
        #expect(colors("#!/bin/sh\nif [ $# -gt 1 ]; then echo \"it's\" a#b # c\nfi\ncat <<EOF\ndon't\nEOF\nrun() { :; }\n", .shell) == [
            "comment #!/bin/sh", "controlKeyword if", "identifier $#", "controlKeyword then", "string \"it's\"", "comment # c",
            "controlKeyword fi", "string <<EOF\ndon't\nEOF", "method run",
        ])
        #expect(colors("CC := gcc\nall: main.o # c\n\t$(CC) -o $@\ninclude x.mk\n", .makefile) == [
            "identifier CC", "method all", "comment # c", "identifier $(CC)", "identifier $@", "directive include",
        ])
        #expect(colors("resource \"a\" \"b\" {\n  count = 2 // c\n  on = true\n}\n", .hcl) == [
            "keyword resource", "string \"a\"", "string \"b\"", "identifier count", "number 2", "comment // c", "identifier on", "keyword true",
        ])
        #expect(colors("{ // c\n \"url\": \"http://x\" /* d */ }", .json) == [
            "comment // c", "identifier \"url\"", "string \"http://x\"", "comment /* d */",
        ])
    }

    @Test("Reads any part of a configuration file without running over its end", arguments: [
        LanguageID.yaml, .dockerfile, .unitFile, .toml, .environment, .properties, .serverConfig, .shell, .makefile, .hcl,
    ])
    func malformed(language: LanguageID) {
        let source = """
        a: &x {b: [1, "é", 'c'], *x : |
          text
        - "open\\
        --- >-
        ? {{ .Values.name | quote }}
        FROM a AS b\\
        # comment
        COPY --from= [ "x", 'y
        ENV A=$ B=${ C=${A
        RUN <<EOF
        [Section]
        Key=-a.service:, \\
        x = { path = "a/b.c" }
        [[t]
        """
        let units = Array(source.utf16)
        let provider = registry.provider(for: language)
        for length in 0...units.count {
            let part = String(decoding: units[..<length], as: UTF16.self)
            for span in registry.highlight(part, as: language) { #expect(span.offset >= 0 && span.offset + span.length <= length) }
            _ = provider?.index(source: part, path: "f", contentHash: "")
        }
    }

    @Test("Deeply nested and very long values are read in time that grows with their size")
    func hostileYAML() {
        let started = Date()
        for source in [
            String(repeating: "[", count: 200_000), String(repeating: "{a: ", count: 60_000), String(repeating: "- ", count: 100_000),
            String(repeating: "a: ", count: 60_000), String(repeating: "\"", count: 100_000), "k: |\n" + String(repeating: "\n", count: 200_000),
            String(repeating: "x: &a *a\n", count: 20_000),
        ] {
            _ = registry.highlight(source, as: .yaml)
        }
        #expect(Date().timeIntervalSince(started) < 20)
    }
}
