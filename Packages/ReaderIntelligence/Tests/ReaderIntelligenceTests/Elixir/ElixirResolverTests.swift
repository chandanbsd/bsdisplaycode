import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("ElixirResolver")
struct ElixirResolverTests {
    @Test("Declarations have their arity, documentation and place in the module")
    func declarations() async throws {
        let fixture = await SourceFixture(["lib/order.ex": """
        defmodule Shop.Order do
          @moduledoc \"\"\"
          An order.
          \"\"\"
          use GenServer
          @behaviour Shop.Priced
          @type t :: %__MODULE__{}
          @limit 10
          defstruct [:id, total: 0]

          @doc "Adds up."
          @spec total(t()) :: integer
          def total(order, opts \\\\ [])
          def total(%{total: nil}, _), do: 0
          def total(order, _opts) when is_map(order), do: order.total
          def total(a, b, c), do: a + b + c

          defp secret, do: 1
          defmacro check(x) do
            quote do: unquote(x)
          end
          defguard is_big(x) when x > 1
          defdelegate name(order), to: Shop.Names
          @callback price(t) :: integer

          defmodule Line do
            def add, do: 1
          end
        end

        defimpl String.Chars, for: Shop.Order do
          def to_string(o), do: o.id
        end
        """])
        let file = try #require(await fixture.index.file(at: "lib/order.ex"))
        #expect(file.declarations.map { "\($0.kind) \($0.listTitle)" } == [
            "module Shop.Order", "typeAlias t", "property @limit", "property id", "property total", "function total/2", "function total/3",
            "function secret/0", "macro check/1", "macro is_big/1", "function name/1", "method price/1", "module Shop.Order.Line",
            "function add/0", "extension defimpl String.Chars, for: Shop.Order", "function to_string/1",
        ])
        #expect(file.declarations[0].documentation == "An order.")
        #expect(file.declarations[5].documentation == "Adds up.")
        #expect(file.declarations[5].signature == "def total(order, opts \\\\ [])")
        #expect(file.declarations[6].documentation == nil)
        #expect(file.declarations[7].modifiers == ["private"])
        let outline = await fixture.index.outline(of: "lib/order.ex")
        #expect(outline.map(\.declaration.listTitle) == ["Shop.Order", "defimpl String.Chars, for: Shop.Order"])
        #expect(outline[0].children.last?.children.map(\.declaration.name) == ["add"])
    }

    @Test("Variables lead to the place that gives them their value")
    func variables() async {
        let source = """
        defmodule A do
          def run(list, {:ok, acc} = pair, opts \\\\ limit()) do
            total = Enum.sum(list)
            total = total + 1
            for item <- list, half = item / 2, do: half + total
            Enum.map(list, fn {key, ^acc} -> key; total -> total end)
            case pair do
              {:ok, value} when value > 1 -> value
              value ->
                value
            end
            with {:ok, a} <- fetch(list),
                 {:ok, b} <- fetch(a) do
              a + b
            else
              error -> error
            end
            <<size::8, rest::binary-size(size)>> = list
            if found = list do found end
            {rest, opts, item}
          end
        end
        """
        let fixture = await SourceFixture(["a.ex": source])
        for (name, snippet, line) in [
            ("list", "sum(list)", 2), ("total", "total + 1", 3), ("total", "half + total", 4), ("half", "do: half", 5), ("item", "item / 2", 5),
            ("acc", "^acc", 2), ("key", "-> key", 6), ("total", "-> total", 6), ("pair", "case pair", 2), ("value", "> 1 -> value", 8),
            ("value", "        value\n    end", 9), ("a", "fetch(a)", 12), ("b", "a + b", 13), ("error", "-> error", 16),
            ("size", "size(size)", 18), ("found", "do found", 19), ("rest", "{rest", 18), ("opts", "rest, opts", 2),
        ] {
            let place = await fixture.follow(name == "size" ? "size)" : name, in: snippet, "a.ex")
            #expect(place == "a.ex:\(line)", "\(name) in \(snippet) led to \(place)")
        }
        // What `for` binds is gone after it.
        #expect(await fixture.follow("item", in: "opts, item", "a.ex") == "unresolved")
        #expect(await fixture.follow("limit", in: "limit()", "a.ex") == "unresolved")
        #expect(await fixture.follow("sum", in: "Enum.sum", "a.ex") == "external Enum.sum/1")
    }

    @Test("Calls follow aliases, imports, arities, pipes and captures")
    func calls() async {
        let fixture = await SourceFixture([
            "lib/shop.ex": """
            defmodule Shop do
              alias Shop.{Order, Cart.Item}
              alias Shop.Order, as: O
              import Shop.Helpers, only: [format: 1]
              import Ecto.Query, only: [from: 2]

              def run(order) do
                order |> Order.total() |> format()
                O.total(order, [])
                Item.new
                Enum.map([order], &Order.total/1)
                Enum.map([order], &local/1)
                Order.total(order, 1, 2)
                local order
                from(o in Order, [])
                hidden(order)
                format(order, 1)
                length(order)
                :ets.new(:a, [])
                __MODULE__.local(order)
                order.total()
                %Order{total: 1}
                apply(Order, :total, [order])
              end

              defp local(%Order{} = order), do: order.total
              defp local(other, %{key: other}), do: other.missing
            end
            """,
            "lib/shop/order.ex": """
            defmodule Shop.Order do
              defstruct [:id, :total]
              def total(order), do: order
              def total(order, opts), do: {order, opts}
            end
            """,
            "lib/shop/cart/item.ex": "defmodule Shop.Cart.Item do\n  def new(attrs \\\\ %{}), do: attrs\nend\n",
            "lib/shop/helpers.ex": "defmodule Shop.Helpers do\n  def format(x), do: x\n  def hidden(x), do: x\nend\n",
        ])
        let (shop, order) = ("lib/shop.ex", "lib/shop/order.ex")
        for (name, snippet, expected) in [
            ("Order", "{Order,", "\(order):1"), ("Cart.Item", "Cart.Item}", "lib/shop/cart/item.ex:1"), ("total", "|> Order.total()", "\(order):3"),
            ("format", "|> format()", "lib/shop/helpers.ex:2"), ("O", "O.total", "\(order):1"), ("total", "O.total(order, [])", "\(order):4"),
            ("new", "Item.new", "lib/shop/cart/item.ex:2"), ("total", "&Order.total/1", "\(order):3"), ("local", "&local/1", "\(shop):26"),
            ("total", "Order.total(order, 1, 2)", "candidates \(order):3 \(order):4"), ("local", "local order\n", "\(shop):26"),
            ("from", "from(o", "external Ecto.Query.from/2"), ("hidden", "hidden(order)", "unresolved"), ("format", "format(order, 1)", "unresolved"),
            ("length", "length(order)", "external Kernel.length/1"), ("new", ":ets.new(", "external :ets.new/2"),
            ("local", "__MODULE__.local(", "\(shop):26"), ("total", "order.total()", "unresolved"), ("total", "%Order{total", "\(order):2"),
            ("total", "do: order.total", "\(order):2"), ("missing", "other.missing", "unresolved"), ("other", "key: other}), do: other", "\(shop):27"),
        ] {
            let place = await fixture.follow(name, in: snippet, shop)
            #expect(place == expected, "\(name) in \(snippet) led to \(place)")
        }
        let total = await fixture.declaration("Shop.Order.total/1", order)
        let hierarchy = await fixture.index.callHierarchy(for: total!)
        #expect(hierarchy.callers.map(\.line) == [8, 11])
        #expect(await fixture.index.references(to: total!).map(\.line) == [8, 11, 13])
    }

    @Test("`use` brings the aliases, imports and functions in a quote, through functions that it names or calls")
    func use() async {
        let fixture = await SourceFixture([
            "lib/web.ex": """
            defmodule Web do
              def html do
                quote do
                  use Phoenix.Component
                  unquote(helpers())
                end
              end

              defp helpers do
                quote do
                  import Web.Components
                  alias Web.Layouts, as: L
                end
              end

              defmacro __using__(which) when is_atom(which), do: apply(__MODULE__, which, [])
            end
            """,
            "lib/web/components.ex": "defmodule Web.Components do\n  def button(assigns), do: assigns\nend\n",
            "lib/web/layouts.ex": "defmodule Web.Layouts do\n  def app(assigns), do: assigns\nend\n",
            "lib/base.ex": """
            defmodule Base do
              defmacro __using__(_opts) do
                quote do
                  import Base
                  def injected(x), do: helper(x)
                end
              end
              def helper(x), do: x
            end
            """,
            "lib/page.ex": """
            defmodule Web.Page do
              use Web, :html
              use Base, only: 1
              def show(assigns), do: ~H\"\"\"
              <L.app><.button>{helper(@x)}</.button><.live_title /></L.app>
              \"\"\"
              def run, do: injected(1)
            end
            """,
            "lib/other.ex": "defmodule Other do\n  def run, do: Web.Page.injected(1)\n  def bare, do: button(1)\nend\n",
        ])
        let page = "lib/page.ex"
        for (name, snippet, expected) in [
            ("L", "<L.app>", "lib/web/layouts.ex:1"), ("app", "<L.app>", "lib/web/layouts.ex:2"), ("button", "<.button>", "lib/web/components.ex:2"),
            ("helper", "helper(@x)", "lib/base.ex:8"), ("live_title", "<.live_title", "external Phoenix.Component.live_title/1"),
            ("injected", "injected(1)", "lib/base.ex:5"),
        ] {
            let place = await fixture.follow(name, in: snippet, page)
            #expect(place == expected, "\(name) in \(snippet) led to \(place)")
        }
        #expect(await fixture.follow("injected", in: "Page.injected", "lib/other.ex") == "lib/base.ex:5")
        #expect(await fixture.follow("button", in: "do: button", "lib/other.ex") == "unresolved")
    }

    @Test("Protocols, behaviours and types")
    func hierarchies() async throws {
        let fixture = await SourceFixture([
            "a.ex": """
            defprotocol Size do
              @spec size(t) :: integer
              def size(x)
            end

            defmodule Priced do
              @callback price(term) :: Money.t()
            end

            defmodule Money do
              @type t :: %Money{cents: cents}
              @typep cents :: integer
              defstruct [:cents]
            end
            """,
            "b.ex": """
            defmodule Order do
              alias Money, as: M
              @behaviour Priced
              @impl true
              def price(_), do: %M{cents: 1}
              @spec sum([M.t()], String.t()) :: M.t()
              def sum(_, _), do: Size.size(1)
              defimpl Size do
                def size(_), do: 1
              end
            end

            defimpl Size, for: [List, Map] do
              def size(x), do: x
            end
            """,
        ])
        #expect(await fixture.follow("t()", in: "[M.t()]", "b.ex") == "a.ex:11")
        #expect(await fixture.follow("t()", in: "String.t()", "b.ex") == "external t:String.t")
        #expect(await fixture.follow("cents", in: "cents: cents}", "a.ex") == "a.ex:13")
        #expect(await fixture.follow("cents}", in: "cents: cents}", "a.ex") == "a.ex:12")
        #expect(await fixture.follow("size", in: "Size.size(1)", "b.ex") == "a.ex:3")
        let size = try #require(await fixture.declaration("Size", "a.ex"))
        #expect(await fixture.index.typeHierarchy(for: size).subtypes.map(\.line) == [8, 13])
        let priced = try #require(await fixture.declaration("Priced", "a.ex"))
        #expect(await fixture.index.typeHierarchy(for: priced).subtypes.map(\.title) == ["Order"])
        let order = try #require(await fixture.declaration("Order", "b.ex"))
        #expect(await fixture.index.typeHierarchy(for: order).supertypes.map(\.title) == ["Priced"])
    }

    @Test("Templates see their module's functions, and what it gives them")
    func templates() async {
        let fixture = await SourceFixture([
            "lib/page_html.ex": """
            defmodule PageHTML do
              import Shared
              embed_templates "page_html/*"

              attr :label, :string
              slot :inner_block
              def badge(assigns) do
                ~H\"\"\"
                <b :for={x <- @items}>{x.name} {@label}</b>
                \"\"\"
              end
              def title(x), do: x
            end
            """,
            "lib/page_html/home.html.heex": """
            <%= for order <- @orders do %>
              <.badge label={title(order)} />
              <.shared />
            <% end %>
            <span>{order}</span>
            """,
            "lib/shared.ex": "defmodule Shared do\n  def shared(assigns), do: assigns\nend\n",
            "lib/live.ex": """
            defmodule Live do
              def mount(_, _, socket), do: {:ok, socket |> assign(:orders, []) |> assign(total: 1)}
            end
            """,
            "lib/live.html.heex": "{@orders} {@total} {@nothing}\n",
        ])
        let home = "lib/page_html/home.html.heex"
        #expect(await fixture.follow("badge", in: "<.badge", home) == "lib/page_html.ex:7")
        #expect(await fixture.follow("title", in: "title(order)", home) == "lib/page_html.ex:12")
        #expect(await fixture.follow("order", in: "title(order)", home) == "\(home):1")
        #expect(await fixture.follow("shared", in: "<.shared", home) == "lib/shared.ex:2")
        #expect(await fixture.follow("order", in: "{order}", home) == "unresolved")
        #expect(await fixture.follow("label", in: "{@label}", "lib/page_html.ex") == "lib/page_html.ex:5")
        #expect(await fixture.follow("x.name", in: "{x.name", "lib/page_html.ex") == "lib/page_html.ex:9")
        #expect(await fixture.follow("orders", in: "@orders", "lib/live.html.heex") == "lib/live.ex:2")
        #expect(await fixture.follow("total", in: "@total", "lib/live.html.heex") == "lib/live.ex:2")
        #expect(await fixture.follow("nothing", in: "@nothing", "lib/live.html.heex") == "unresolved")
    }

    @Test("Modules of tests stay out of the way, and each branch of a condition keeps its own function")
    func duplicates() async {
        let fixture = await SourceFixture([
            "lib/a.ex": """
            defmodule A do
              if Version.match?(System.version(), "~> 1.15") do
                def run(x), do: B.go(x)
              else
                def run(x), do: C.go(x)
              end
              def again, do: run(1)
              defmodule Inner do
                def new, do: %Inner{}
              end
            end
            """,
            "test/support.ex": "defmodule B do\n  def go(x), do: x\nend\n", "test/a_test.exs": "defmodule ATest do\n  def t, do: B.go(1)\nend\n",
        ])
        #expect(await fixture.follow("go", in: "B.go", "lib/a.ex") == "external B.go/1")
        #expect(await fixture.follow("go", in: "B.go", "test/a_test.exs") == "test/support.ex:2")
        #expect(await fixture.follow("run", in: "run(1)", "lib/a.ex") == "candidates lib/a.ex:3 lib/a.ex:5")
        #expect(await fixture.follow("Inner", in: "%Inner", "lib/a.ex") == "lib/a.ex:8")
    }

    @Test("Queries bind their names, whose rows have the fields of a schema")
    func queries() async {
        let fixture = await SourceFixture([
            "lib/order.ex": """
            defmodule Order do
              use Ecto.Schema
              schema "orders" do
                field :total, :integer
                belongs_to :customer, Customer
              end
            end
            """,
            "lib/q.ex": """
            defmodule Q do
              import Ecto.Query
              def run(id) do
                from(o in Order, join: c in assoc(o, :customer), where: o.total > ^id and c.id == 1)
                from o in Order, select: o.customer
                Order |> where([x, customer: y], x.id == y.id) |> limit(1)
                o
              end
            end
            """,
        ])
        for (name, snippet, expected) in [
            ("o.total", "o.total", "lib/q.ex:4"), ("total", "o.total", "lib/order.ex:4"), ("c.id", "c.id", "lib/q.ex:4"),
            ("customer", "select: o.customer", "lib/order.ex:5"), ("y.id", "y.id", "lib/q.ex:6"), ("id", "^id", "lib/q.ex:3"),
            ("o\n", "  o\n", "unresolved"),
        ] {
            let place = await fixture.follow(name, in: snippet, "lib/q.ex")
            #expect(place == expected, "\(name) in \(snippet) led to \(place)")
        }
    }

    @Test("Test cases, views and controllers bring names in the ways of ExUnit and Phoenix")
    func conventions() async {
        let fixture = await SourceFixture([
            "test/support/conn_case.ex": """
            defmodule ConnCase do
              use ExUnit.CaseTemplate
              using do
                quote do
                  import Factory
                end
              end
            end
            """,
            "test/support/factory.ex": "defmodule Factory do\n  use ExMachina.Ecto\n  def order(x), do: x\nend\n",
            "test/a_test.exs": """
            defmodule ATest do
              use ConnCase, async: true
              test "x", %{conn: conn} do
                assert order(conn)
              end
            end
            """,
            "lib/web.ex": """
            defmodule Web do
              def live_view(opts \\\\ []) do
                quote do
                  import Shared
                end
              end
            end
            """,
            "lib/shared.ex": "defmodule Shared do\n  def badge(x), do: x\nend\n",
            "lib/page.ex": "defmodule Page do\n  use Web, live_view: []\n  def run, do: badge(1)\nend\n",
            "lib/web/views/order_view.ex": "defmodule Web.OrderView do\n  import Shared\nend\n",
            "lib/web/controllers/order_controller.ex": """
            defmodule Web.OrderController do
              def show(conn, _), do: render(conn, "show.html", order: 1)
              def index(conn, _), do: conn |> render(:index, %{orders: []})
            end
            """,
            "lib/web/templates/order/show.html.heex": "<.badge>{@order} {@orders}</.badge>",
        ])
        #expect(await fixture.follow("order", in: "order(conn)", "test/a_test.exs") == "test/support/factory.ex:3")
        #expect(await fixture.follow("conn", in: "order(conn)", "test/a_test.exs") == "test/a_test.exs:3")
        #expect(await fixture.follow("assert", in: "assert order", "test/a_test.exs") == "external ExUnit.Case.assert/1|ExMachina.Ecto.assert/1")
        #expect(await fixture.follow("badge", in: "badge(1)", "lib/page.ex") == "lib/shared.ex:2")
        let show = "lib/web/templates/order/show.html.heex"
        #expect(await fixture.follow("badge", in: "<.badge", show) == "lib/shared.ex:2")
        #expect(await fixture.follow("order", in: "@order}", show) == "lib/web/controllers/order_controller.ex:2")
        #expect(await fixture.follow("orders", in: "@orders", show) == "unresolved")
    }
}
