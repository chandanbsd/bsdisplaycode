import Foundation

/// Conventions of Elixir's standard library and common frameworks, as data. A callee is a full name with its module, so
/// a project's own `get` or `cast` never matches.
enum ElixirFrameworkPacks {
    static let all = [otp, phoenix, liveView, ecto]

    private static func names(_ module: String, _ functions: [String]) -> [String] { functions.map { "\(module).\($0)" } }

    private static func label(
        _ id: String, _ description: String, _ callees: [String], at index: Int, in labelCallees: [String]
    ) -> FrameworkRelationRule {
        FrameworkRelationRule(
            id: "\(id)-\(index)", description: description, kind: .label, language: .elixir, callees: callees,
            argument: FrameworkArgumentSelector(index: index), labelCallees: labelCallees
        )
    }

    // MARK: Standard library

    static let otp = FrameworkRulePack(
        id: "elixir.otp", displayName: "OTP and ExUnit", license: "Apache-2.0",
        detection: FrameworkDetection(importNames: ["Agent", "ExUnit.Case", "GenServer", "Supervisor"]),
        relations: [
            label("otp.call", "Handled message", ["GenServer.call"], at: 1, in: ["def:handle_call"]),
            label("otp.cast", "Handled message", ["GenServer.cast"], at: 1, in: ["def:handle_cast"]),
            label("otp.send", "Handled message", ["Kernel.send", "Process.send", "Process.send_after"], at: 1, in: ["def:handle_info"]),
            FrameworkRelationRule(
                id: "exunit.setup", description: "Test setup", kind: .symbol, language: .elixir,
                callees: ["ExUnit.Callbacks.setup", "ExUnit.Callbacks.setup_all"], argument: FrameworkArgumentSelector(index: 0),
                symbolKinds: [.function]
            ),
        ],
        imports: [
            FrameworkImportRule(
                language: .elixir, module: "ExUnit.Case", imports: ["ExUnit.Assertions", "ExUnit.Callbacks", "ExUnit.Case"]
            ),
            FrameworkImportRule(
                language: .elixir, module: "ExUnit.CaseTemplate", imports: ["ExUnit.CaseTemplate", "ExUnit.Assertions", "ExUnit.Callbacks"]
            ),
        ]
    )

    // MARK: Phoenix

    private static let router = "Phoenix.Router"

    static let phoenix = FrameworkRulePack(
        id: "elixir.phoenix", displayName: "Phoenix", license: "MIT",
        detection: FrameworkDetection(importNames: ["Phoenix.Controller", "Phoenix.Endpoint", "Phoenix.Router"]),
        relations: [
            FrameworkRelationRule(
                id: "phoenix.route", description: "Phoenix route", kind: .route, language: .elixir,
                callees: names(router, ["connect", "delete", "get", "head", "options", "patch", "post", "put", "trace"]),
                argument: FrameworkArgumentSelector(index: 0), handlerArgument: FrameworkArgumentSelector(index: 1),
                handlerMember: FrameworkArgumentSelector(index: 2)
            ),
            FrameworkRelationRule(
                id: "phoenix.match", description: "Phoenix route", kind: .route, language: .elixir, callees: names(router, ["match"]),
                argument: FrameworkArgumentSelector(index: 1), handlerArgument: FrameworkArgumentSelector(index: 2),
                handlerMember: FrameworkArgumentSelector(index: 3)
            ),
            FrameworkRelationRule(
                id: "phoenix.resources", description: "Phoenix route", kind: .route, language: .elixir, callees: names(router, ["resources"]),
                argument: FrameworkArgumentSelector(index: 0), handlerArgument: FrameworkArgumentSelector(index: 1),
                actions: [
                    FrameworkRouteAction(name: "index", method: "GET", path: ""),
                    FrameworkRouteAction(name: "edit", method: "GET", path: "/:id/edit"),
                    FrameworkRouteAction(name: "new", method: "GET", path: "/new"),
                    FrameworkRouteAction(name: "show", method: "GET", path: "/:id"),
                    FrameworkRouteAction(name: "create", method: "POST", path: ""),
                    FrameworkRouteAction(name: "update", method: "PATCH", path: "/:id"),
                    FrameworkRouteAction(name: "delete", method: "DELETE", path: "/:id"),
                ]
            ),
            FrameworkRelationRule(
                id: "phoenix.forward", description: "Phoenix route", kind: .route, language: .elixir, callees: names(router, ["forward"]),
                argument: FrameworkArgumentSelector(index: 0), handlerArgument: FrameworkArgumentSelector(index: 1)
            ),
            label("phoenix.pipeline", "Phoenix pipeline", names(router, ["pipe_through"]), at: 0, in: names(router, ["pipeline"])),
            // A router also pipes through functions that it imports.
            FrameworkRelationRule(
                id: "phoenix.plug", description: "Function plug", kind: .symbol, language: .elixir,
                callees: ["Phoenix.Controller.Pipeline.plug", "Phoenix.Router.pipe_through", "Phoenix.Router.plug", "Plug.Builder.plug"],
                argument: FrameworkArgumentSelector(index: 0), symbolKinds: [.function]
            ),
        ] + ["Phoenix.Controller.render", "Phoenix.Controller.render!"].map { (callee: String) in
            FrameworkRelationRule(
                id: "\(callee.lowercased())", description: "Phoenix template", kind: .resource, language: .elixir, callees: [callee],
                argument: FrameworkArgumentSelector(index: 1),
                targetPatterns: [
                    "**/{module}_html/{value}.html.heex", "**/{module}_html/{value}.heex", "**/templates/{module}/{value}.html.heex",
                    "**/templates/{module}/{value}.heex", "**/templates/{module}/{value}.eex", "**/templates/{module}/{value}.html.eex",
                ], moduleSuffix: "Controller"
            )
        },
        imports: [
            FrameworkImportRule(language: .elixir, module: router, imports: [router, "Phoenix.Controller", "Plug.Conn"]),
            FrameworkImportRule(
                language: .elixir, module: "Phoenix.Controller", imports: ["Phoenix.Controller", "Phoenix.Controller.Pipeline", "Plug.Conn"]
            ),
            FrameworkImportRule(language: .elixir, module: "Phoenix.Endpoint", imports: ["Phoenix.Endpoint", "Phoenix.Socket", "Plug.Builder", "Plug.Conn"]),
            FrameworkImportRule(language: .elixir, module: "Phoenix.Channel", imports: ["Phoenix.Channel", "Phoenix.Socket"]),
            FrameworkImportRule(language: .elixir, module: "Plug.Builder", imports: ["Plug.Builder", "Plug.Conn"]),
            FrameworkImportRule(language: .elixir, module: "Plug.Router", imports: ["Plug.Router", "Plug.Builder", "Plug.Conn"]),
        ],
        scopes: [
            FrameworkScopeRule(
                language: .elixir, callees: names(router, ["scope"]), path: FrameworkArgumentSelector(index: 0, label: "path"),
                module: FrameworkArgumentSelector(index: 1, label: "alias")
            ),
        ]
    )

    // MARK: LiveView

    private static let events = [
        "blur", "change", "click", "click-away", "focus", "keydown", "keyup", "submit", "viewport-bottom", "viewport-top", "window-blur",
        "window-focus", "window-keydown", "window-keyup",
    ].map { "attribute:phx-\($0)" }

    static let liveView = FrameworkRulePack(
        id: "elixir.live-view", displayName: "Phoenix LiveView", license: "MIT",
        detection: FrameworkDetection(importNames: ["Phoenix.Component", "Phoenix.LiveComponent", "Phoenix.LiveView", "Phoenix.LiveView.Router"]),
        relations: [
            FrameworkRelationRule(
                id: "live.route", description: "LiveView route", kind: .route, language: .elixir, callees: ["Phoenix.LiveView.Router.live"],
                argument: FrameworkArgumentSelector(index: 0), handlerArgument: FrameworkArgumentSelector(index: 1)
            ),
            label("live.event", "LiveView event", events, at: 0, in: ["def:handle_event"]),
            // `JS.push("save")`, or after another command `|> JS.push("save")`.
            label("live.push", "LiveView event", ["Phoenix.LiveView.JS.push"], at: 0, in: ["def:handle_event"]),
            label("live.push", "LiveView event", ["Phoenix.LiveView.JS.push"], at: 1, in: ["def:handle_event"]),
        ],
        imports: [
            FrameworkImportRule(language: .elixir, module: "Phoenix.Component", imports: ["Phoenix.Component", "Phoenix.Component.Declarative"]),
        ] + ["Phoenix.LiveView", "Phoenix.LiveComponent"].map {
            FrameworkImportRule(
                language: .elixir, module: $0,
                imports: ["Phoenix.LiveView", "Phoenix.Component", "Phoenix.Component.Declarative", "Phoenix.LiveView.Helpers"]
            )
        }
    )

    // MARK: Ecto

    private static func field(_ id: String, _ callees: [String], _ argument: FrameworkArgumentSelector) -> FrameworkRelationRule {
        FrameworkRelationRule(
            id: "ecto.\(id)", description: "Ecto field", kind: .field, language: .elixir, callees: callees, argument: argument
        )
    }

    private static let changesets = [
        "assoc_constraint", "cast_assoc", "cast_embed", "check_constraint", "delete_change", "fetch_change", "fetch_field", "force_change",
        "foreign_key_constraint", "get_change", "get_field", "no_assoc_constraint", "optimistic_lock", "prepare_changes", "put_assoc",
        "put_change", "put_embed", "unique_constraint", "unsafe_validate_unique", "update_change", "validate_acceptance", "validate_change",
        "validate_confirmation", "validate_exclusion", "validate_format", "validate_inclusion", "validate_length", "validate_number",
        "validate_required", "validate_subset",
    ]
    private static let associations = names("Ecto.Schema", ["belongs_to", "has_many", "has_one", "many_to_many"])

    static let ecto = FrameworkRulePack(
        id: "elixir.ecto", displayName: "Ecto", license: "Apache-2.0",
        detection: FrameworkDetection(importNames: ["Ecto.Changeset", "Ecto.Migration", "Ecto.Query", "Ecto.Repo", "Ecto.Schema"]),
        relations: [
            field("cast", ["Ecto.Changeset.cast"], FrameworkArgumentSelector(index: 2)),
            field("changeset", names("Ecto.Changeset", changesets), FrameworkArgumentSelector(index: 1)),
            field("preload", ["Ecto.Repo.preload", "Ecto.assoc", "Ecto.Query.API.assoc"], FrameworkArgumentSelector(index: 1)),
            field("query-preload", ["Ecto.Query.from"], FrameworkArgumentSelector(label: "preload")),
            field("foreign-key", associations, FrameworkArgumentSelector(label: "foreign_key")),
            field("references", associations, FrameworkArgumentSelector(label: "references")),
            FrameworkRelationRule(
                id: "ecto.table", description: "Ecto table", kind: .table, language: .elixir,
                callees: ["Ecto.Migration.references", "Ecto.Migration.table"], argument: FrameworkArgumentSelector(index: 0),
                tableNameMember: "schema"
            ),
            label("ecto.schema", "Ecto migration", ["Ecto.Schema.schema"], at: 0, in: ["Ecto.Migration.table"]),
        ] + (1...3).map { (index: Int) in
            field("query-preload-\(index)", ["Ecto.Query.preload"], FrameworkArgumentSelector(index: index))
        },
        imports: [
            FrameworkImportRule(language: .elixir, module: "Ecto.Migration", imports: ["Ecto.Migration"]),
        ]
    )
}
