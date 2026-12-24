import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("ElixirLexer")
struct ElixirLexerTests {
    private func tokens(_ source: String, isTemplate: Bool = false) -> [String] {
        ElixirLexer.tokenize(source, isTemplate: isTemplate).map { "\($0.kind) \($0.text == "\n" ? "⏎" : $0.text)" }
    }

    @Test("Tells names, modules, atoms, keys, attributes and numbers apart")
    func words() {
        #expect(tokens("@spec total?(Shop.Order.t(), x: 1_0.5e-3, a: :ok) :: %{\"k\": :\"a b\"}") == [
            "attribute @spec", "identifier total?", "punctuation (", "alias Shop.Order", "punctuation .", "identifier t", "punctuation (",
            "punctuation )", "punctuation ,", "key x", "number 1_0.5e-3", "punctuation ,", "key a", "atom ok", "punctuation )",
            "punctuation ::", "punctuation %", "punctuation {", "key k", "atom a b", "punctuation }",
        ])
        #expect(tokens("foo!=1 and ?a in [?\\n, :+, :<>]") == [
            "identifier foo", "punctuation !=", "number 1", "keyword and", "number ?a", "keyword in", "punctuation [", "number ?\\n",
            "punctuation ,", "atom +", "punctuation ,", "atom <>", "punctuation ]",
        ])
        #expect(tokens("map.end") == ["identifier map", "punctuation .", "identifier end"])
    }

    @Test("Code in strings, and strings in that code")
    func interpolation() {
        #expect(tokens(#""a #{f("b #{c}")} d" <> ~s(e #{g}) <> ~S(#{h})"#) == [
            "stringPart \"a ", "punctuation #{", "identifier f", "punctuation (", "stringPart \"b ", "punctuation #{", "identifier c",
            "punctuation }", "stringPart \"", "punctuation )", "punctuation }", "stringPart  d\"", "punctuation <>", "stringPart ~s(e ",
            "punctuation #{", "identifier g", "punctuation }", "stringPart )", "punctuation <>", "string ~S(#{h})",
        ])
        #expect(tokens("\"\"\"\n  a \"\"\" b\n  \"\"\"\nx") == ["string \"\"\"\n  a \"\"\" b\n  \"\"\"", "lineEnd ⏎", "identifier x"])
        #expect(tokens("~r/a\\/#{b}/iu") == ["stringPart ~r/a\\/", "punctuation #{", "identifier b", "punctuation }", "stringPart /iu"])
    }

    @Test("A line ends an expression unless the next one goes on with it")
    func lineEnds() {
        #expect(tokens("a\n|> b\n\n# c\nd =\n  e(\n    1,\n    2\n  )\n") == [
            "identifier a", "punctuation |>", "identifier b", "comment # c", "lineEnd ⏎", "identifier d", "punctuation =", "identifier e",
            "punctuation (", "number 1", "punctuation ,", "number 2", "punctuation )",
        ])
    }

    @Test("Tags, components and code in templates")
    func templates() {
        let source = """
        <!-- {no} -->
        <.link navigate={~p"/a"} class="b">{@name}</.link>
        <Layouts.app :let={x}><:col :for={y <- z} /></Layouts.app>
        <%= if a do %>b {c}<% end %>
        <script>{ raw }</script>
        """
        #expect(tokens(source, isTemplate: true).filter { !$0.hasPrefix("lineEnd") } == [
            "comment <!-- {no} -->", "tag <", "component link", "tagAttribute navigate", "punctuation {", "string ~p\"/a\"", "punctuation }",
            "tagAttribute class", "string \"b\"", "tag >", "punctuation {", "attribute @name", "punctuation }", "tag </", "component link", "tag >",
            "tag <", "alias Layouts", "punctuation .", "component app", "tagAttribute :let", "punctuation {", "identifier x", "punctuation }",
            "tag >", "tag <:col", "tagAttribute :for", "punctuation {", "identifier y", "punctuation <-", "identifier z", "punctuation }", "tag />",
            "tag </", "alias Layouts", "punctuation .", "component app", "tag >", "tag <%=", "identifier if", "identifier a", "keyword do",
            "tag %>", "punctuation {", "identifier c", "punctuation }", "tag <%", "keyword end", "tag %>", "tag <script", "tag >", "tag </script",
            "tag >",
        ])
    }

    @Test("Braces are only text in EEx, which makes files of any kind")
    func eex() {
        let source = "body { color: <%= @color %> }"
        func colors(_ language: LanguageID) -> [String] {
            LanguageRegistry.builtIn.highlight(source, as: language).map { (source as NSString).substring(with: NSRange(location: $0.offset, length: $0.length)) }
        }
        #expect(LanguageRegistry.builtIn.descriptor(forPath: "a/site.css.eex")?.id == .eex)
        #expect(colors(.eex) == ["<%=", "@color", "%>"])
        #expect(colors(.elixirTemplate).contains("color"))
    }

    @Test("Colors declarations, calls, documentation and templates in the code")
    func highlighting() {
        let source = """
        defmodule Shop.Order do
          @moduledoc "Orders"
          @limit 5
          def total(order), do: if(order.paid, do: @limit, else: Enum.sum(:items))
          defp view(assigns), do: ~H"<b>{@x}</b>"
        end
        """
        let spans = LanguageRegistry.builtIn.highlight(source, as: .elixir).map { span in
            "\(span.isLink ? "→" : "")\(span.role) \((source as NSString).substring(with: NSRange(location: span.offset, length: span.length)))"
        }
        #expect(spans == [
            "keyword defmodule", "type Shop.Order", "keyword do", "directive @moduledoc", "comment \"Orders\"", "identifier @limit", "number 5",
            "keyword def", "method total", "identifier order", "identifier do", "controlKeyword if", "→identifier order", "→identifier paid",
            "identifier do", "→identifier @limit", "identifier else", "→type Enum", "→method sum", "keyword :items", "keyword defp",
            "method view", "identifier assigns", "identifier do", "string ~H\"", "keyword <b", "keyword >", "→identifier @x", "keyword </b",
            "keyword >", "string \"", "keyword end",
        ].map { $0 == "controlKeyword if" ? "→controlKeyword if" : $0 })
    }

    @Test("Reads any part of a file without running over its end")
    func truncation() {
        let source = """
        defmodule A.B do
          use C, :d
          alias E.{F, G.H}
          @doc \"\"\"
          x #{y}
            \"\"\"
          @spec f(a :: %F{}, (b -> c)) :: t() when a: var
          def f(%F{a: b} = c, d \\\\ [e: 1]) when is_x(c) do
            with {:ok, z} <- g(c), do: z |> h.() |> i |> J.k(&l/2, fn x, _ -> x end)
            case b do ^d -> 1; <<s::binary-size(d), _::bits>> -> ~r/a\\/b/ end
            ~H\"\"\"
            <.m :for={n <- @o} p="q">{n.r}<%= if true do %>s<% else %><% end %></.m>
            \"\"\"
          end
          defimpl K, for: [L], do: (def m(_), do: %{n | o: 'p'})
        end
        """
        let units = Array(source.utf16)
        for length in 0...units.count {
            let part = String(decoding: units[..<length], as: UTF16.self)
            for (index, language) in [LanguageID.elixir, .elixirTemplate, .eex].enumerated() where index == 0 || length % 3 == 0 {
                for span in LanguageRegistry.builtIn.highlight(part, as: language) {
                    #expect(span.offset >= 0 && span.length > 0 && span.offset + span.length <= length)
                }
            }
        }
    }

    @Test("Nesting without end is cut short, and long lines take time that grows with their length", arguments: [
        "(", "[", "{", "fn -> ", "fn x -> ", "if a do ", "a(", "a.b(", "%{a: ", "\"#{", "a = ", "a, ", "a |> ", "& ", "case a do b -> ", "x <- ", "^", "a b ",
        "def a(", "defmodule A do ", "quote do ", "<<a::", "A.{", "@a ", "with a <- b, ", "<%= a do %>", "~H\"{", "not ", "- ", "\\\\ ",
    ])
    func hostile(piece: String) {
        let started = Date()
        let source = String(repeating: piece, count: 5_000)
        _ = ElixirLanguageProvider().index(source: source, path: "a.ex", contentHash: "")
        _ = ElixirLanguageProvider(languageID: .elixirTemplate).index(source: source, path: "a.heex", contentHash: "")
        #expect(Date().timeIntervalSince(started) < 10, "\(piece)")
    }
}
