import Foundation

/// Conventions of Lua frameworks, as data. A callee is named from the module or global table that has it, so a project's
/// own `get` never matches.
enum LuaFrameworkPacks {
    static let all = [lapis, love]

    private static let application = "lapis.Application"
    private static let methods = ["delete", "get", "match", "post", "put"]

    static let lapis = FrameworkRulePack(
        id: "lua.lapis", displayName: "Lapis", license: "MIT", detection: FrameworkDetection(importNames: ["lapis"]),
        relations: [
            // `app:get("/orders", handler)`, and with a name first `app:get("orders", "/orders", handler)`.
            FrameworkRelationRule(
                id: "lapis.route", description: "Lapis route", kind: .route, language: .lua, callees: methods.map { "\(application).\($0)" },
                argument: FrameworkArgumentSelector(index: -2), handlerArgument: FrameworkArgumentSelector(index: -1)
            ),
            FrameworkRelationRule(
                id: "lapis.enable", description: "Lapis feature", kind: .resource, language: .lua, callees: ["\(application).enable"],
                argument: FrameworkArgumentSelector(index: 0), targetPatterns: ["**/{value}.lua", "**/views/{value}.*"]
            ),
        ],
        results: [FrameworkResultRule(language: .lua, callees: [application], type: application)]
    )

    static let love = FrameworkRulePack(
        id: "lua.love", displayName: "LÖVE", license: "Zlib", detection: FrameworkDetection(fileNames: ["conf.lua"]),
        relations: [
            FrameworkRelationRule(
                id: "love.file", description: "LÖVE file", kind: .resource, language: .lua,
                callees: ["love.filesystem.lines", "love.filesystem.load", "love.filesystem.read", "love.graphics.newShader"],
                argument: FrameworkArgumentSelector(index: 0), targetPatterns: ["{value}", "**/{value}"]
            ),
        ]
    )
}
