import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("ElixirSourceStore")
struct ElixirSourceStoreTests {
    /// A package as Hex publishes it: an uncompressed archive around a compressed one.
    private static func package(_ name: String, _ files: [String: String]) -> (tar: Data, inner: String) {
        let metadata = Data("{<<\"name\">>,<<\"\(name)\">>}.\n{<<\"licenses\">>,[<<\"MIT\">>,<<\"Apache-2.0\">>]}.\n".utf8)
        let contents = ArchiveFixture.tarGz(files)
        let tar = ArchiveFixture.tar([
            ("VERSION", Data("3".utf8)), ("CHECKSUM", Data("X".utf8)), ("metadata.config", metadata), ("contents.tar.gz", contents),
        ])
        return (tar, ContentHash.hex(of: Data("3".utf8) + metadata + contents))
    }

    private static let web = package("web", [
        "lib/web.ex": """
        defmodule Web do
          defmacro __using__(_), do: 1
          @doc "Starts."
          def start(opts \\\\ []), do: hidden(opts)
          defp hidden(x), do: x
        end
        """,
        "lib/web/conn.ex": "defmodule Web.Conn do\n  @type t :: map\n  @callback init(term) :: term\n  def send(conn, status), do: {conn, status}\nend\n",
        "test/web_test.exs": "defmodule WebTest do\nend\n", "mix.exs": "",
    ])
    private static let webSQL = package("web_sql", ["lib/a.ex": "defmodule Web.SQL do\n  def query, do: 1\n  for n <- [:a, :b] do\n    def unquote(n)(x), do: x\n  end\nend\n"])
    private static let elixir = ArchiveFixture.zip([
        "lib/elixir/lib/enum.ex": "defmodule Enum do\n  def map(list, fun), do: {list, fun}\n  def map(list), do: list\nend\n",
        "lib/elixir/lib/kernel.ex": "defmodule Kernel do\n  defmacro if(condition, clauses), do: {condition, clauses}\nend\n",
        "lib/elixir/ebin/Elixir.Enum.beam": "x",
    ])

    private func transport() -> FakeTransport {
        let transport = FakeTransport()
        transport.serve("https://repo.hex.pm/tarballs/web-1.2.0.tar", Self.web.tar)
        transport.serve("https://repo.hex.pm/tarballs/web_sql-0.1.0.tar", Self.webSQL.tar)
        transport.serve("https://builds.hex.pm/builds/elixir/builds.txt", text: """
        v1.17.3-otp-27 abc 2024-09-18T12:46:00Z 00
        v1.17.3 abc 2024-09-18T12:42:02Z \(ContentHash.hex(of: Self.elixir))
        """)
        transport.serve("https://builds.hex.pm/builds/elixir/v1.17.3.zip", Self.elixir)
        return transport
    }

    private func lock(_ outer: String? = ContentHash.hex(of: web.tar), inner: String = web.inner) -> String {
        let end = outer.map { ", \"hexpm\", \"\($0)\"" } ?? ""
        return """
        %{
          "web": {:hex, :web, "1.2.0", "\(inner)", [:mix], []\(end)},
          "web_sql": {:hex, :web_sql, "0.1.0", "\(Self.webSQL.inner)", [:mix], [], "hexpm", "\(ContentHash.hex(of: Self.webSQL.tar))"},
          "secret": {:hex, :secret, "1.0.0", "x", [:mix], [], "hexpm:acme", "y"},
          "forked": {:git, "https://x", "a", []}
        }
        """
    }

    private func summary(
        _ lock: String?, tools: String? = "elixir 1.17.3\n", deps: String = "{:web, \"~> 1.0\"}, {:web_sql, \"~> 0.1\"}"
    ) -> ElixirProjectSummary {
        var files = ["mix.exs": "defmodule M do\n  def project, do: [app: :m, deps: [\(deps)]]\nend\n"]
        files["mix.lock"] = lock
        files[".tool-versions"] = tools
        return ElixirProjectSummary(manifests: files)
    }

    private func follow(_ name: String, _ store: ElixirSourceStore, _ summary: ElixirProjectSummary) async throws -> String {
        switch await store.locate(ExternalSymbolReference(language: .elixir, dotted: name), fromFile: "lib/a.ex", summary: summary) {
        case .found(let location):
            let line = try LibraryLookupLine(fileURL: location.fileURL, offset: location.offset)
            return "\(location.packageName) \(location.version) \(location.license): \(line)\(location.note.map { " [\($0)]" } ?? "")"
        case .unavailable(let reason): return reason
        }
    }

    @Test("Opens packages at the locked version, and Elixir at the stated one")
    func sources() async throws {
        let folder = try TemporaryDirectory()
        let transport = transport()
        let store = ElixirSourceStore(directory: folder.url, transport: transport)
        let summary = summary(lock())
        for (name, expected) in [
            ("Web.start/0", "web 1.2.0 MIT AND Apache-2.0: def start(opts \\\\ []), do: hidden(opts)"),
            ("Web.Conn", "web 1.2.0 MIT AND Apache-2.0: defmodule Web.Conn do"), ("t:Web.Conn.t", "web 1.2.0 MIT AND Apache-2.0: @type t :: map"),
            ("Web.Conn.init/1", "web 1.2.0 MIT AND Apache-2.0: @callback init(term) :: term"),
            ("Enum.map/1", "Elixir 1.17.3 Apache-2.0: def map(list), do: list"),
            ("Kernel.if/2", "Elixir 1.17.3 Apache-2.0: defmacro if(condition, clauses), do: {condition, clauses}"),
            // The first module that has the function is the one.
            ("Enum.send/2|Web.Conn.send/2", "web 1.2.0 MIT AND Apache-2.0: def send(conn, status), do: {conn, status}"),
            ("Web.SQL.query/0", "web_sql 0.1.0 MIT AND Apache-2.0: def query, do: 1"),
            ("Web.SQL.a/1", "web_sql 0.1.0 MIT AND Apache-2.0: def unquote(n)(x), do: x [This code defines 'a' and functions like it.]"),
        ] {
            let found = try await follow(name, store, summary)
            #expect(found == expected, "\(name) led to \(found)")
        }
        #expect(try await follow("Web.missing/0", store, summary).contains("was not found in 'Web'"))
        #expect(!FileManager.default.fileExists(atPath: folder.url.appending(path: "packages/web/1.2.0/test").path))

        // Another store finds it on the device, without a network.
        transport.goOffline()
        let offline = ElixirSourceStore(directory: folder.url, transport: transport)
        #expect(try await follow("Web.start/0", offline, summary).hasPrefix("web 1.2.0"))
    }

    @Test("Refuses what does not match its checksum, and accepts the older kind of checksum")
    func checksums() async throws {
        let folder = try TemporaryDirectory()
        let store = ElixirSourceStore(directory: folder.url, transport: transport())
        let wrong = String(repeating: "0", count: 64)
        #expect(try await follow("Web.start/0", store, summary(lock(wrong))).contains("does not match its published SHA-256"))
        #expect(try await follow("Web.start/0", store, summary(lock(nil, inner: wrong))).contains("does not match"))
        #expect(!FileManager.default.fileExists(atPath: folder.url.appending(path: "packages/web/1.2.0").path))
        #expect(try await follow("Web.start/0", store, summary(lock(nil))).hasPrefix("web 1.2.0"))
    }

    @Test("A version that only mix.exs fixes is checked against Hex")
    func withoutLock() async throws {
        let folder = try TemporaryDirectory()
        let transport = transport()
        transport.serve("https://hex.pm/api/packages/web/releases/1.2.0", text: "{\"checksum\": \"\(ContentHash.hex(of: Self.web.tar))\"}")
        let store = ElixirSourceStore(directory: folder.url, transport: transport)
        #expect(try await follow("Web.start/0", store, summary(nil, deps: "{:web, \"== 1.2.0\"}")).hasPrefix("web 1.2.0"))
        #expect(try await follow("Web.start/0", store, summary(nil, deps: "{:web, \"~> 1.2\"}")).contains("no mix.lock"))
    }

    @Test("Says why a source cannot be opened")
    func reasons() async throws {
        let folder = try TemporaryDirectory()
        let transport = transport()
        let store = ElixirSourceStore(directory: folder.url, transport: transport)
        #expect(try await follow("Enum.map/2", store, summary(lock(), tools: nil)).contains("states no Elixir version"))
        #expect(try await follow("Enum.map/2", store, summary(lock(), tools: "elixir 1.2.3")).contains("no build of Elixir 1.2.3"))
        #expect(try await follow("Secret.x/0", store, summary(lock())).contains("private repository 'hexpm:acme'"))
        #expect(try await follow("Forked.x/0", store, summary(lock())).contains("takes from Git"))
        #expect(try await follow("Nowhere.x/0", store, summary(lock())).contains("No package in mix.lock"))
        // Names of packages come from the opened project, and must not lead out of the folder.
        let hostile = "%{\"web\": {:hex, :\"../../web\", \"1.2.0\", \"x\", [:mix], [], \"hexpm\", \"y\"}}"
        let refused = try await follow("Web.start/0", store, summary(hostile))
        #expect(refused.contains("does not accept"), "\(refused)")
        transport.goOffline()
        #expect(try await follow("Web.start/0", store, summary(lock())).contains("Connect once"))
    }

    @Test("Downloads what the projects depend on, and reports what could not be had")
    func downloads() async throws {
        let folder = try TemporaryDirectory()
        let transport = transport()
        let store = ElixirSourceStore(directory: folder.url, transport: transport)
        let failures = await store.downloadDependencies(
            of: summary(lock(), deps: "{:web, \"~> 1.0\"}, {:secret, \"~> 1.0\"}, {:forked, git: \"x\"}")
        )
        #expect(failures.keys.sorted() == ["secret"])
        transport.goOffline()
        #expect(try await follow("Enum.map/2", store, summary(lock())).hasPrefix("Elixir 1.17.3"))
    }

    @Test("Erlang's modules lead to their documentation")
    func erlang() throws {
        let lock = MixParser.lockFile("%{\"telemetry\": {:hex, :telemetry, \"1.3.0\", \"x\", [:rebar3], [], \"hexpm\", \"y\"}}", at: "mix.lock")
        let ets = try #require(ErlangDocumentation.fallback(for: ":ets.new/2", lockFile: lock))
        #expect(ets.symbolName == ":ets.new/2" && ets.links.map(\.url.absoluteString) == ["https://www.erlang.org/doc/man/ets.html"])
        let telemetry = try #require(ErlangDocumentation.fallback(for: ":telemetry.execute/3", lockFile: lock))
        #expect(telemetry.reason.contains("telemetry 1.3.0") && telemetry.links.map(\.url.absoluteString) == ["https://hexdocs.pm/telemetry/1.3.0"])
        #expect(ErlangDocumentation.fallback(for: "Enum.map/2", lockFile: lock) == nil)
    }
}
