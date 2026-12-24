import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("ElixirFrameworks")
struct ElixirFrameworkTests {
    private func check(_ workspace: OpenWorkspace, _ cases: [(text: String, path: String, expected: String)]) async throws {
        for (text, path, expected) in cases {
            let destination = try await workspace.follow(text, path)
            #expect(destination == expected, "\(text) led to \(destination)")
        }
    }

    @Test("Phoenix routes lead through scopes and pipelines to controller actions and LiveViews")
    func phoenix() async throws {
        let workspace = try await OpenWorkspace([
            "lib/web.ex": """
            defmodule Web do
              def router do
                quote do
                  use Phoenix.Router, helpers: false
                  import Phoenix.LiveView.Router
                end
              end
              def controller do
                quote do
                  use Phoenix.Controller, formats: [:html]
                end
              end
              defmacro __using__(which), do: apply(__MODULE__, which, [])
            end
            """,
            "lib/web/router.ex": """
            defmodule Web.Router do
              use Web, :router
              import Web.Auth
              pipeline :browser do
                plug :accepts, ["html"]
                plug :locale
              end

              scope "/", Web do
                pipe_through [:browser, :signed_in]
                get "/", PageController, :home
                live "/orders/live", OrderLive.Index, :index
                resources "/orders", OrderController, only: [:index, :show] do
                  post "/pay", OrderController, :pay
                end
              end

              scope "/api", Web.API, as: :api do
                scope "/v1" do
                  pipe_through :api
                  resources "/users", UserController, except: [:new, :edit, :delete]
                end
              end

              def locale(conn, _), do: conn
              defp get(a, b), do: {a, b}
            end
            """,
            "lib/web/controllers/page_controller.ex": """
            defmodule Web.PageController do
              use Web, :controller
              plug :guard when action in [:home]
              def home(conn, _), do: render(conn, :home)
              def old(conn, _), do: render(conn, "old.html", x: 1)
              defp guard(conn, _), do: conn
            end
            """,
            "lib/web/controllers/page_html/home.html.heex": "<p>", "lib/web/templates/page/old.html.eex": "<p>",
            "lib/web/controllers/order_controller.ex": """
            defmodule Web.OrderController do
              def index(conn, _), do: conn
              def show(conn, _), do: conn
              def pay(conn, _), do: conn
            end
            """,
            "lib/web/api/user_controller.ex": "defmodule Web.API.UserController do\n  def index(conn, _), do: conn\n  def create(conn, _), do: conn\nend\n",
            "lib/web/auth.ex": "defmodule Web.Auth do\n  def signed_in(conn, _), do: conn\nend\n",
            "lib/web/live/order_live/index.ex": "defmodule Web.OrderLive.Index do\n  use Phoenix.LiveView\nend\n",
        ])
        let (router, page, order) = ("lib/web/router.ex", "lib/web/controllers/page_controller.ex", "lib/web/controllers/order_controller.ex")
        let users = "lib/web/api/user_controller.ex"
        try await check(workspace, [
            ("\"/\", PageController", router, "\(page):4"), (":home\n", router, "\(page):4"), ("PageController", router, "\(page):1"),
            ("\"/orders/live\"", router, "lib/web/live/order_live/index.ex:1"), ("OrderLive.Index", router, "lib/web/live/order_live/index.ex:1"),
            ("\"/orders\"", router, "candidates \(order):2 \(order):3"), (":show]", router, "\(order):3"), ("\"/pay\"", router, "\(order):4"),
            ("\"/users\"", router, "candidates \(users):2 \(users):3"), ("UserController", router, "\(users):1"),
            (":browser,", router, "\(router):4"), (":signed_in", router, "lib/web/auth.ex:2"), (":locale", router, "\(router):25"), (":guard", page, "\(page):6"),
            (":home)", page, "lib/web/controllers/page_html/home.html.heex:1"), ("\"old.html\"", page, "lib/web/templates/page/old.html.eex:1"),
        ])
        #expect(try await workspace.follow(":api\n", router).hasPrefix("none: Nothing in the workspace is declared for 'api'"))
        #expect(await workspace.routes() == [
            "GET / → PageController.home", "ROUTE /orders/live → OrderLive.Index", "GET /orders → OrderController.index",
            "GET /orders/:id → OrderController.show", "POST /pay → OrderController.pay", "GET /api/v1/users → UserController.index",
            "GET /api/v1/users/:id → UserController.show", "POST /api/v1/users → UserController.create",
            "PATCH /api/v1/users/:id → UserController.update",
        ])
        // In a list a route is shown whole, and never with an arity like a function.
        let titles = await workspace.intelligence.symbols(matching: "/orders").map(\.listTitle)
        #expect(titles.contains("GET /orders/:id → OrderController.show") && titles.contains("ROUTE /orders/live → OrderLive.Index"))
        #expect(workspace.overview.frameworks.map(\.displayName) == ["Phoenix", "Phoenix LiveView"])
    }

    @Test("Events of templates and messages of processes lead to the clause that handles them")
    func events() async throws {
        let workspace = try await OpenWorkspace([
            "lib/live.ex": """
            defmodule Live do
              use Phoenix.LiveView
              alias Phoenix.LiveView.JS
              def render(assigns), do: ~H\"\"\"
              <button phx-click="save">s</button>
              <b phx-click={JS.push("remove") |> JS.hide()} phx-blur={hide() |> JS.push("left")} />
              \"\"\"
              def handle_event("save", _, socket), do: {:noreply, socket}
              def handle_event("remove", _, socket), do: {:noreply, socket}
              def handle_event("left", _, socket), do: {:noreply, socket}
            end
            """,
            "lib/other_live.ex": "defmodule OtherLive do\n  use Phoenix.LiveView\n  def handle_event(\"save\", _, s), do: s\nend\n",
            "lib/other_live.html.heex": "<form phx-submit=\"save\" phx-change=\"gone\"></form>\n",
            "lib/server.ex": """
            defmodule Server do
              use GenServer
              def get(id), do: GenServer.call(__MODULE__, {:get, id})
              def stop, do: __MODULE__ |> GenServer.cast(:stop)
              def init(_) do
                send(self(), :tick)
                Process.send_after(self(), :tock, 100)
                {:ok, nil}
              end
              def handle_call({:get, id}, _, s), do: {:reply, id, s}
              def handle_cast(:stop, s), do: {:stop, :normal, s}
              def handle_info(:tick, s), do: {:noreply, s}
              def handle_info(:tock, s), do: {:noreply, s}
            end
            """,
        ])
        let (live, server) = ("lib/live.ex", "lib/server.ex")
        try await check(workspace, [
            ("\"save\"", live, "\(live):8"), ("\"remove\"", live, "\(live):9"), ("\"left\"", live, "\(live):10"),
            ("\"save\"", "lib/other_live.html.heex", "lib/other_live.ex:3"), (":get, id})", server, "\(server):10"), (":stop)", server, "\(server):11"),
            (":tick)", server, "\(server):12"), (":tock,", server, "\(server):13"),
        ])
        #expect(try await workspace.follow("\"gone\"", "lib/other_live.html.heex").hasPrefix("none:"))
        #expect(workspace.overview.frameworks.map(\.displayName) == ["OTP and ExUnit", "Phoenix LiveView"])
    }

    @Test("Ecto fields, associations and tables lead to schemas and migrations")
    func ecto() async throws {
        let workspace = try await OpenWorkspace([
            "lib/order.ex": """
            defmodule Order do
              use Ecto.Schema
              import Ecto.Changeset
              schema "orders" do
                field :total, :integer
                has_many :items, Item, foreign_key: :order_ref
              end
              def changeset(order, attrs) do
                order |> cast(attrs, [:total, :nope]) |> validate_required([:total])
              end
            end
            """,
            "lib/item.ex": """
            defmodule Item do
              use Ecto.Schema
              schema "items" do
                field :total, :integer
                belongs_to :order, Order
                field :order_ref, :id
              end
            end
            """,
            "lib/repo.ex": "defmodule Repo do\n  use Ecto.Repo, otp_app: :shop\nend\n",
            "lib/orders.ex": """
            defmodule Orders do
              import Ecto.Query
              def list do
                Repo.all(from o in Order, preload: [:items]) |> Repo.preload([:order])
              end
              def get(id), do: Repo.get(Order, id)
            end
            """,
            "priv/repo/migrations/1_orders.exs": """
            defmodule CreateOrders do
              use Ecto.Migration
              def change do
                create table(:orders) do
                  add :total, :integer
                end
                create table("items") do
                  add :order_id, references(:orders)
                end
              end
            end
            """,
        ])
        let (order, item, orders, migration) = ("lib/order.ex", "lib/item.ex", "lib/orders.ex", "priv/repo/migrations/1_orders.exs")
        try await check(workspace, [
            (":total, :nope", order, "\(order):5"), (":total])", order, "\(order):5"), (":order_ref", order, "\(item):6"),
            ("\"orders\"", order, "\(migration):4"), ("\"items\"", item, "\(migration):7"), (":items]", orders, "\(order):6"),
            (":order]", orders, "\(item):5"), (":orders) do", migration, "\(order):1"), (":orders)\n", migration, "\(order):1"),
            ("\"items\"", migration, "\(item):1"),
        ])
        #expect(try await workspace.follow(":nope", order).hasPrefix("none: No field named 'nope'"))
        #expect(try await workspace.follow("get(Order", orders).contains("no mix.lock"))
        #expect(workspace.overview.frameworks.map(\.displayName) == ["Ecto"])
    }

    @Test("A project's own functions are not taken for a framework's")
    func ownFunctions() async throws {
        let workspace = try await OpenWorkspace([
            "lib/a.ex": """
            defmodule A do
              use Phoenix.Router
              def run, do: Client.get("/orders", B, :show)
            end
            defmodule Client do
              def get(a, b, c), do: {a, b, c}
            end
            defmodule B do
              def show, do: 1
            end
            """,
        ])
        #expect(try await workspace.follow("\"/orders\"", "lib/a.ex").hasPrefix("none:"))
        #expect(await workspace.routes().isEmpty)
    }
}
