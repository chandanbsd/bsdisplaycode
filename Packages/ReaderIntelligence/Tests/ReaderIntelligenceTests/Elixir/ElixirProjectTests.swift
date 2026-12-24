import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("ElixirProjects")
struct ElixirProjectTests {
    private static let manifest = """
    defmodule Shop.MixProject do
      use Mix.Project

      @version "1.2.0"

      def project do
        [app: :shop, version: @version, elixir: "~> 1.15 or ~> 1.17", deps: deps(), aliases: aliases()]
      end

      def application, do: [mod: {Shop.Application, []}, extra_applications: [:logger]]

      defp deps do
        [
          {:phoenix, "~> 1.7.14"},
          {:jason, "== 1.4.4", only: [:dev, :test]}, # {:no, "1.0"}
          {:core, in_umbrella: true},
          {:local, path: "../local"},
          {:fork, github: "me/fork", branch: "main"},
          {:renamed, "~> 1.0", hex: :original, only: :test}
        ] ++ extra()
      end

      defp aliases, do: [setup: ["deps.get"]]
    end
    """
    private static let lock = """
    %{
      "fork": {:git, "https://github.com/me/fork.git", "abc", [branch: "main"]},
      "phoenix": {:hex, :phoenix, "1.7.14", "\(String(repeating: "A", count: 64))", [:mix], [{:plug, "~> 1.14", [hex: :plug, repo: "hexpm", optional: false]}], "hexpm", "\(String(repeating: "b", count: 64))"},
      "old": {:hex, :old, "0.1.0", "\(String(repeating: "c", count: 64))", [:mix], []},
      "secret": {:hex, :secret, "1.0.0", "x", [:mix], [], "hexpm:acme", "y"},
    }
    """

    @Test("Reads what mix.exs and mix.lock write down")
    func manifests() throws {
        let summary = ElixirProjectSummary(manifests: [
            "shop/mix.exs": Self.manifest, "mix.exs": "defmodule Top do\n  def project, do: [apps_path: \"apps\", deps: [{:credo, \"1.7.0\"}]]\nend",
            "mix.lock": Self.lock, "deps/phoenix/mix.exs": Self.manifest, ".tool-versions": "erlang 27.1\nelixir 1.17.3-otp-27 # x\n",
            "other/mix.exs": "IO.puts 1",
        ])
        #expect(summary.projects.map(\.name) == ["mix.exs", "shop"])
        #expect(summary.projects[0].appsPath == "apps" && summary.projects[0].dependencies.map(\.exactVersion) == ["1.7.0"])
        let shop = summary.projects[1]
        #expect(shop.version == "1.2.0" && shop.elixir == "~> 1.15 or ~> 1.17" && shop.startModule == "Shop.Application")
        #expect(shop.dependencies.map(\.name) == ["phoenix", "jason", "core", "local", "fork", "renamed"])
        #expect(shop.dependencies.map(\.source) == [.hex, .hex, .umbrella, .path("local"), .git("https://github.com/me/fork"), .hex])
        #expect(shop.dependencies[1].environments == ["dev", "test"] && shop.dependencies[5].package == "original")
        #expect(summary.version(of: shop.dependencies[0], in: shop) == "1.7.14")
        #expect(summary.version(of: shop.dependencies[1], in: shop) == "1.4.4")
        let locked = try #require(summary.lockFile(forFile: "shop/lib/a.ex"))
        #expect(locked.packages.map(\.package) == ["phoenix", "old", "secret"] && locked.gitApps == ["fork"] && locked.count == 4)
        #expect(locked.packages[0].innerChecksum == String(repeating: "a", count: 64))
        #expect(locked.packages.map { $0.outerChecksum != nil } == [true, false, false])
        #expect(locked.packages.map(\.repository) == ["hexpm", "hexpm", "hexpm:acme"])
        #expect(summary.toolchain(forFile: "shop/lib/a.ex") == .release("1.17.3", note: nil))
    }

    @Test("Chooses the Elixir release that a project states", arguments: [
        ("1.17.3-otp-27", nil, "1.17.3"), ("1.18.0-rc.0", nil, "1.18.0-rc.0"), (nil, "~> 1.14", "1.14.0"), (nil, ">= 1.12.3 and < 2.0.0", "1.12.3"),
        ("ref:main", "~> 1.16", "1.16.0"), ("main", nil, nil), (nil, nil, nil),
    ] as [(String?, String?, String?)])
    func toolchain(exact: String?, requirement: String?, expected: String?) {
        switch ElixirToolchain.select(exact: exact, requirement: requirement) {
        case .release(let version, let note):
            #expect(version == expected)
            #expect((note == nil) == (requirement == nil))
        case .unavailable(let reason):
            #expect(expected == nil && reason.contains("states no Elixir version"))
        }
    }

    @Test("Packages are asked for a module in the order in which they probably have it")
    func order() {
        let packages = ["ecto", "ecto_sql", "phoenix", "phoenix_html", "phoenix_live_view", "plug", "swoosh"].map {
            MixLockedPackage(app: $0, package: $0, version: "1.0.0", innerChecksum: nil, outerChecksum: nil, repository: "hexpm")
        }
        func likely(_ module: String) -> [String] { ElixirModules.order(packages, for: module).filter(\.isLikely).map(\.package.package) }
        #expect(likely("Phoenix.LiveView.Socket") == ["phoenix_live_view", "phoenix", "phoenix_html"])
        #expect(likely("Phoenix.Component").first == "phoenix_live_view")
        #expect(likely("Phoenix.HTML.Form").first == "phoenix_html")
        #expect(likely("Ecto.Migration") == ["ecto_sql", "ecto"])
        #expect(likely("Ecto.Query") == ["ecto", "ecto_sql"])
        #expect(likely("Swoosh.Email") == ["swoosh"] && likely("Unknown").isEmpty)
        #expect(ElixirModules.areStandard("Enum") && ElixirModules.areStandard("Mix.Task") && ElixirModules.areStandard("KeyError"))
        #expect(!ElixirModules.areStandard("Plug.Conn") && !ElixirModules.areStandard("Shop.NotFoundError"))
    }

    @Test("Applications are where a workspace starts, but not those of fetched dependencies")
    func entryPoints() async throws {
        let application = "defmodule Shop.Application do\n  use Application\n  def start(_, _), do: :ok\nend\n"
        let workspace = try await OpenWorkspace([
            "mix.exs": Self.manifest, "lib/application.ex": application, "deps/other/mix.exs": Self.manifest, "deps/other/lib/a.ex": application,
        ])
        #expect(workspace.overview.elixir.entryPoints.map(\.title) == ["Shop.Application"])
        #expect(workspace.overview.elixir.entryPoints.map(\.filePath) == ["lib/application.ex"])
        #expect(workspace.overview.elixir.projects.count == 1)
    }
}
