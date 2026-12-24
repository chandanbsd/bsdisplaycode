import Foundation

/// Conventions of common Rust frameworks, as data. A callee is a full path, so a project's own `route` or `get`
/// never matches.
enum RustFrameworkPacks {
    static let all = [axum, actix, rocket, tokio, serde]

    private static let methods = ["delete", "get", "head", "options", "patch", "post", "put", "trace"]

    private static func paths(_ owner: String, _ names: [String]) -> [String] { names.map { "\(owner)::\($0)" } }

    // MARK: Axum

    static let axum = FrameworkRulePack(
        id: "rust.axum", displayName: "Axum", license: "Apache-2.0", detection: FrameworkDetection(importNames: ["axum"]),
        relations: [
            FrameworkRelationRule(
                id: "axum.route", description: "Axum route", kind: .route, language: .rust, callees: ["axum::Router::route"],
                argument: FrameworkArgumentSelector(index: 0), handlerArgument: FrameworkArgumentSelector(index: 1),
                handlerWrappers: methods + ["any"]
            ),
            FrameworkRelationRule(
                id: "axum.nest", description: "Axum nested routes", kind: .route, language: .rust,
                callees: paths("axum::Router", ["nest", "nest_service"]), argument: FrameworkArgumentSelector(index: 0),
                handlerArgument: FrameworkArgumentSelector(index: 1)
            ),
        ],
        results: [
            FrameworkResultRule(
                language: .rust,
                callees: paths("axum::Router", [
                    "default", "fallback", "fallback_service", "layer", "merge", "method_not_allowed_fallback", "nest",
                    "nest_service", "new", "reset_fallback", "route", "route_layer", "route_service", "with_state",
                    "without_v07_checks",
                ]), type: "axum::Router"
            ),
        ]
    )

    // MARK: Actix Web

    /// The methods that apps and scopes both have, which return what they are called on.
    private static let shared = ["app_data", "configure", "data", "default_service", "route", "service", "wrap", "wrap_fn"]

    static let actix = FrameworkRulePack(
        id: "rust.actix-web", displayName: "Actix Web", license: "Apache-2.0",
        detection: FrameworkDetection(importNames: ["actix_web"]),
        relations: [
            FrameworkRelationRule(
                id: "actix.attribute", description: "Actix route", kind: .route, language: .rust,
                callees: paths("actix_web", methods + ["connect", "route"]), argument: FrameworkArgumentSelector(index: 0)
            ),
            FrameworkRelationRule(
                id: "actix.route", description: "Actix route", kind: .route, language: .rust,
                callees: ["actix_web::App::route", "actix_web::Scope::route"], argument: FrameworkArgumentSelector(index: 0),
                handlerArgument: FrameworkArgumentSelector(index: 1), handlerWrappers: ["to"]
            ),
            FrameworkRelationRule(
                id: "actix.resource", description: "Actix resource", kind: .route, language: .rust,
                callees: ["actix_web::web::resource"], argument: FrameworkArgumentSelector(index: 0),
                handlerArgument: FrameworkArgumentSelector(index: 0), handlerWrappers: ["to"], handlerCalls: ["route", "to"]
            ),
            FrameworkRelationRule(
                id: "actix.scope", description: "Actix scope", kind: .route, language: .rust,
                callees: ["actix_web::web::scope"], argument: FrameworkArgumentSelector(index: 0),
                handlerArgument: FrameworkArgumentSelector(index: 0), handlerCalls: ["configure", "service"]
            ),
        ],
        results: [
            FrameworkResultRule(
                language: .rust,
                callees: paths("actix_web::App", shared + ["data_factory", "external_resource", "new"]), type: "actix_web::App"
            ),
            FrameworkResultRule(
                language: .rust, callees: ["actix_web::web::scope"] + paths("actix_web::Scope", shared + ["guard"]),
                type: "actix_web::Scope"
            ),
            FrameworkResultRule(
                language: .rust,
                callees: ["actix_web::web::resource"]
                    + paths("actix_web::Resource", ["app_data", "data", "default_service", "guard", "name", "route", "to", "wrap", "wrap_fn"]),
                type: "actix_web::Resource"
            ),
            FrameworkResultRule(
                language: .rust,
                callees: paths("actix_web::web", methods + ["method", "route", "to"])
                    + paths("actix_web::Route", ["guard", "method", "new", "service", "to", "wrap"]),
                type: "actix_web::Route"
            ),
        ]
    )

    // MARK: Rocket

    static let rocket = FrameworkRulePack(
        id: "rust.rocket", displayName: "Rocket", license: "Apache-2.0",
        detection: FrameworkDetection(importNames: ["rocket"]),
        relations: [
            FrameworkRelationRule(
                id: "rocket.attribute", description: "Rocket route", kind: .route, language: .rust,
                callees: paths("rocket", methods), argument: FrameworkArgumentSelector(index: 0, label: "uri")
            ),
            FrameworkRelationRule(
                id: "rocket.route", description: "Rocket route", kind: .route, language: .rust, callees: ["rocket::route"],
                argument: FrameworkArgumentSelector(index: 1, label: "uri")
            ),
            FrameworkRelationRule(
                id: "rocket.template", description: "Rocket template", kind: .resource, language: .rust,
                callees: ["rocket_dyn_templates::Template::render", "rocket_dyn_templates::Template::show"],
                argument: FrameworkArgumentSelector(index: 0), targetPatterns: ["**/templates/{value}.*"]
            ),
        ]
    )

    // MARK: Tokio

    /// Tokio connects code through ordinary names. What it needs is the types that its functions return.
    static let tokio = FrameworkRulePack(
        id: "rust.tokio", displayName: "Tokio", license: "Apache-2.0", detection: FrameworkDetection(importNames: ["tokio"]),
        results: [
            ("tokio::net::TcpListener", ["bind", "from_std"]), ("tokio::net::TcpStream", ["connect", "from_std"]),
            ("tokio::net::UdpSocket", ["bind", "from_std"]), ("tokio::net::UnixListener", ["bind"]),
            ("tokio::net::UnixStream", ["connect"]), ("tokio::fs::File", ["create", "open"]),
            ("tokio::fs::OpenOptions", ["new", "append", "create", "read", "truncate", "write"]),
            ("tokio::process::Command", ["new", "arg", "args", "env", "kill_on_drop", "stderr", "stdin", "stdout"]),
            ("tokio::runtime::Runtime", ["new"]), ("tokio::runtime::Handle", ["current"]),
            ("tokio::sync::Notify", ["new"]), ("tokio::sync::Semaphore", ["new"]), ("tokio::task::JoinSet", ["new"]),
            ("tokio::time::Instant", ["now"]),
        ].map { type, functions in
            FrameworkResultRule(language: .rust, callees: paths(type, functions), type: type)
        } + [
            FrameworkResultRule(language: .rust, callees: ["tokio::spawn", "tokio::task::spawn"], type: "tokio::task::JoinHandle"),
            FrameworkResultRule(language: .rust, callees: ["tokio::time::interval"], type: "tokio::time::Interval"),
        ]
    )

    // MARK: Serde

    /// The attributes in which a string names something in the code.
    static let serde = FrameworkRulePack(
        id: "rust.serde", displayName: "Serde", license: "Apache-2.0", detection: FrameworkDetection(importNames: ["serde"]),
        relations: ([
            ("with", "module", [.module, .struct]), ("serialize_with", "serializer", [.function, .method]),
            ("deserialize_with", "deserializer", [.function, .method]), ("default", "default value", [.function, .method]),
            ("skip_serializing_if", "condition", [.function, .method]), ("getter", "getter", [.function, .method]),
            ("from", "conversion", [.struct, .enum, .typeAlias]), ("try_from", "conversion", [.struct, .enum, .typeAlias]),
            ("into", "conversion", [.struct, .enum, .typeAlias]), ("remote", "remote type", [.struct, .enum, .typeAlias]),
        ] as [(String, String, [SymbolKind])]).map { label, description, kinds in
            FrameworkRelationRule(
                id: "serde.\(label)", description: "Serde \(description)", kind: .symbol, language: .rust, callees: ["serde"],
                argument: FrameworkArgumentSelector(label: label), symbolKinds: kinds
            )
        }
    )
}
