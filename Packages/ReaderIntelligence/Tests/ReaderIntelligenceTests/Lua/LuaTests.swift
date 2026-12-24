import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("Lua")
struct LuaTests {
    // MARK: - Lexer and colors

    @Test("Tells comments, long strings, numbers and operators apart")
    func lexer() {
        func tokens(_ source: String) -> [String] { LuaLexer.tokenize(source).map { "\($0.kind) \($0.text)" } }
        #expect(tokens("#!/usr/bin/lua\nlocal x <const> = 0x1p-3 // 2 --[==[ a\n]] ]==] ..'a\\'b' --- doc\n---- line") == [
            "comment #!/usr/bin/lua", "keyword local", "identifier x", "punctuation <", "identifier const", "punctuation >", "punctuation =",
            "number 0x1p-3", "punctuation //", "number 2", "comment --[==[ a\n]] ]==]", "punctuation ..", "string 'a\\'b'",
            "documentation --- doc", "comment ---- line",
        ])
        #expect(tokens("a[b[1]] = [[x]] .. 1..2 ~= 3LL goto done ::done::") == [
            "identifier a", "punctuation [", "identifier b", "punctuation [", "number 1", "punctuation ]", "punctuation ]", "punctuation =",
            "string [[x]]", "punctuation ..", "number 1", "punctuation ..", "number 2", "punctuation ~=", "number 3LL", "identifier goto",
            "identifier done", "punctuation ::", "identifier done", "punctuation ::",
        ])
        #expect(LuaLexer.tokenize("[=[\nab]=]")[0].luaStringContents == "ab")
    }

    @Test("Colors names by what they are, and links only what leads somewhere")
    func highlighting() {
        let source = "local m = require \"a.b\"\nfunction m.run(x) -- c\n  return self:go(x, \"/path\") + 1\nend\n"
        let spans = LanguageRegistry.builtIn.highlight(source, as: .lua).map { span in
            "\(span.isLink ? "→" : "")\(span.role) \((source as NSString).substring(with: NSRange(location: span.offset, length: span.length)))"
        }
        #expect(spans == [
            "keyword local", "identifier m", "→method require", "→string \"a.b\"", "keyword function", "→identifier m", "method run",
            "identifier x", "comment -- c", "controlKeyword return", "→keyword self", "→method go", "→identifier x", "→string \"/path\"", "number 1",
            "controlKeyword end",
        ])
    }

    // MARK: - Declarations

    @Test("Declarations have their table, documentation and signature")
    func declarations() async throws {
        let fixture = await SourceFixture(["order.lua": """
        --- Orders of a shop.
        ---@class Order: Model
        ---@field id integer
        local Order = { limit = 10, open = function(self) end }
        Order.__index = Order

        --- Makes one.
        --- With a line.
        ---@param total number
        function Order.new(total)
          local self = setmetatable({}, Order)
          self.total = total
          self.total = 0
          local hidden = 1
          return self
        end

        function Order:pay(amount) self.paid = amount end
        Order.items = {}
        Order.items.count = function() end
        local function helper() local function inner() end end
        local json = require("json")
        VERSION = "1"
        function run() end
        return Order
        """])
        let file = try #require(await fixture.index.file(at: "order.lua"))
        #expect(file.declarations.map { "\($0.kind) \($0.qualifiedName)" } == [
            "class Order", "property Order.id", "module Order", "property Order.limit", "function Order.open", "property Order.__index",
            "function Order.new", "property Order.total", "method Order.pay", "property Order.paid", "property Order.items",
            "function Order.items.count", "function helper", "variable VERSION", "function run",
        ])
        let new = try #require(file.declarations.first { $0.name == "new" })
        #expect(new.documentation == "Makes one.\nWith a line." && new.signature == "function Order.new(total)")
        #expect(file.declarations[0].conformances == ["Model"] && file.imports == ["json"])
    }

    // MARK: - Names

    @Test("Local variables follow Lua's scopes")
    func locals() async {
        let source = """
        local x = 1
        local x = x + 1
        local function f(a, ...)
          for i = 1, a do print(i, x) end
          for k, v in pairs(a) do local x = v; print(k, x) end
          repeat local done = f(a) until done
          while x do x = nil end
          if a then local b = a elseif b then print(b) end
          return function(a) return a end, a
        end
        local g = function() return g end
        print(i, g)
        """
        let fixture = await SourceFixture(["a.lua": source])
        for (name, snippet, line) in [
            ("x +", "= x + 1", 1), ("a do", "1, a do", 3), ("i,", "print(i, x)", 4), ("x)", "print(i, x)", 2), ("v;", "x = v;", 5), ("x)", "print(k, x)", 5),
            ("f(a)", "= f(a)", 3), ("done\n", "until done\n", 6), ("x do", "while x do", 2), ("x =", "do x = nil", 2), ("a end", "return a end", 9),
            ("a\nend", ", a\nend", 3), ("g)", "print(i, g)", 11),
        ] {
            let place = await fixture.follow(name, in: snippet, "a.lua")
            #expect(place == "a.lua:\(line)", "\(name) in \(snippet) led to \(place)")
        }
        #expect(await fixture.follow("b then", in: "elseif b then", "a.lua") == "external b")
        #expect(await fixture.follow("g end", in: "return g end", "a.lua") == "external g")
        #expect(await fixture.follow("i, g", in: "print(i, g)", "a.lua") == "external i")
        #expect(await fixture.follow("print", in: "print(i, g)", "a.lua") == "external print")
    }

    @Test("Members follow modules, fields, calls, metatables and `self`")
    func members() async {
        let fixture = await SourceFixture([
            "lua/shop/order.lua": """
            local Model = require("shop.model")
            local Order = setmetatable({}, { __index = Model })
            Order.__index = Order
            function Order.new(id)
              local o = setmetatable({ id = id }, Order)
              o.total = 0
              return o
            end
            function Order:add(n)
              self.total = self.total + n
              self:save()
              return self.id
            end
            return Order
            """,
            "lua/shop/model.lua": "local M = {}\nM.__index = M\nfunction M:save() end\nM.config = { path = \"x\" }\nreturn M\n",
            "lua/shop/init.lua": """
            local shop = {
              order = require "shop.order",
              util = require("shop.util"),
            }
            local function make() return shop.order.new(1) end
            local order = make()
            order:add(2)
            order:save()
            shop.order.config.path = "y"
            shop.util.trim("a")
            local ok, model = pcall(require, "shop.model")
            model.save()
            order.id = 3
            shop["order"].new()
            ;("%d"):format(1)
            string.format("%d", 1)
            return shop
            """,
            "lua/shop/util.lua": "return { trim = function(s) return s:gsub(\" \", \"\") end }\n",
            "main.lua": "local shop = require(\"shop\")\nshop.order.new():add(1)\nfunction Start() end\nGlobal = { deep = {} }\nfunction Global.deep.go() end\n",
            "other.lua": "Start()\nGlobal.deep.go()\nfunction use(thing) thing:save() thing.nothing() end\n",
        ])
        let (order, model, shop) = ("lua/shop/order.lua", "lua/shop/model.lua", "lua/shop/init.lua")
        for (name, snippet, path, expected) in [
            ("shop.model", "require(\"shop.model\")", order, "\(model):1"), ("total", "= self.total + n", order, "\(order):6"), ("save", "self:save", order, "\(model):3"),
            ("id", "return self.id", order, "\(order):5"), ("self", "self:save", order, "\(order):2"), ("Order", "}, Order)", order, "\(order):2"),
            ("add", "order:add(2)", shop, "\(order):9"), ("save", "order:save()", shop, "\(model):3"), ("path", "config.path", shop, "\(model):4"),
            ("trim", "util.trim", shop, "lua/shop/util.lua:1"), ("save", "model.save", shop, "\(model):3"), ("id", "order.id = 3", shop, "\(order):5"),
            ("new", "[\"order\"].new", shop, "\(order):4"), ("order", "[\"order\"]", shop, "\(shop):2"), ("format", "):format", shop, "external string.format"),
            ("format", "string.format", shop, "external string.format"), ("shop", "require(\"shop\")", "main.lua", "\(shop):1"),
            ("add", "new():add", "main.lua", "\(order):9"), ("Start", "Start()", "other.lua", "main.lua:3"), ("go", "deep.go()", "other.lua", "main.lua:5"),
            ("save", "thing:save", "other.lua", "candidates \(model):3"), ("nothing", "thing.nothing", "other.lua", "unresolved"),
        ] {
            let place = await fixture.follow(name, in: snippet, path)
            #expect(place == expected, "\(name) in \(snippet) led to \(place)")
        }
        let save = await fixture.declaration("M.save", model)
        #expect(await fixture.index.callHierarchy(for: save!).callers.map(\.filePath) == [shop, shop, order])
        let base = await fixture.declaration("M", model)
        #expect(await fixture.index.typeHierarchy(for: base!).subtypes.map(\.title) == ["Order"])
        let child = await fixture.declaration("Order", order)
        #expect(await fixture.index.typeHierarchy(for: child!).supertypes.map(\.title) == ["M"])
    }

    @Test("Annotations say what parameters, fields and results are")
    func annotations() async {
        let fixture = await SourceFixture([
            "types.lua": """
            ---@class Item
            ---@field price number

            ---@class Order : Base
            ---@field items Item[]
            ---@field first Item? the first one
            local Order = {}
            function Order:close() end
            ---@return Order? order, string error
            function find() end
            ---@class Base
            local Base = {}
            function Base:reopen() end
            """,
            "use.lua": """
            ---@param order Order|nil what to pay
            ---@param list table<string, Item>
            local function pay(order, list)
              order:close()
              print(order.first.price)
              order:reopen()
              find():close()
              ---@type Item
              local item = unknown()
              return item.price, list.price
            end
            """,
        ])
        for (name, snippet, expected) in [
            ("close", "order:close", "types.lua:8"), ("price", "first.price", "types.lua:2"), ("first", "order.first", "types.lua:6"),
            ("reopen", "order:reopen", "types.lua:13"), ("close", "find():close", "types.lua:8"), ("price", "item.price", "types.lua:2"),
            ("price", "list.price", "candidates types.lua:2"),
        ] {
            let place = await fixture.follow(name, in: snippet, "use.lua")
            #expect(place == expected, "\(name) in \(snippet) led to \(place)")
        }
        let order = await fixture.declaration("Order", "types.lua", kind: .class)
        #expect(await fixture.index.typeHierarchy(for: order!).supertypes.map(\.title) == ["Base"])
    }

    @Test("Modules are found from any folder, relative to a file, and by the names of a rockspec")
    func modules() async throws {
        let workspace = try await OpenWorkspace([
            "a/src/util.lua": "return {}", "b/src/util.lua": "return {}", "a/src/main.lua": "require('util')\ndofile('tools/setup.lua')\n",
            "c/x.lua": "require('util')\nrequire('shop.special')\nrequire('socket.http')\nrequire('nowhere')\n",
            "lib/game/init.lua": "require((...) .. '.player')\nrequire('./near')\n", "lib/game/player.lua": "", "lib/game/near.lua": "",
            "tools/setup.lua": "", "src/special-1.lua": "return {}",
            "shop-1.0-1.rockspec": """
            package = "shop"
            version = "1.0-1"
            source = { url = "git://x" }
            dependencies = { "lua >= 5.1, < 5.5", "luasocket ~> 3.0" }
            build = { type = "builtin", modules = { ["shop.special"] = "src/special-1.lua", shop = "src/shop.lua" } }
            """,
        ])
        for (text, path, expected) in [
            ("util", "a/src/main.lua", "a/src/util.lua:1"), ("tools/setup.lua", "a/src/main.lua", "tools/setup.lua:1"),
            ("util", "c/x.lua", "candidates a/src/util.lua:1 b/src/util.lua:1"), ("shop.special", "c/x.lua", "src/special-1.lua:1"),
            (".player", "lib/game/init.lua", "lib/game/player.lua:1"), ("./near", "lib/game/init.lua", "lib/game/near.lua:1"),
            ("socket.http", "c/x.lua", "documentation socket.http"),
        ] {
            let destination = try await workspace.follow(text, path)
            #expect(destination == expected, "\(text) led to \(destination)")
        }
        #expect(try await workspace.follow("nowhere", "c/x.lua").hasPrefix("none: 'nowhere' is not set in this workspace"))
        let summary = workspace.overview.lua
        #expect(summary.rockspecs.map(\.package) == ["shop"] && summary.rockspecs[0].dependencies.count == 2)
        #expect(summary.entryPoints.map(\.filePath) == ["a/src/main.lua"] && summary.version(forFile: "c/x.lua") == "5.1")
    }

    @Test("Names of Lua and of the programs that run it lead to their manuals", arguments: [
        ("string.format", "https://www.lua.org/manual/5.1/manual.html#pdf-string.format"), ("print", "https://www.lua.org/manual/5.1/manual.html#pdf-print"),
        ("io.open()", "https://www.lua.org/manual/5.1/manual.html#6.8"), ("vim.api.nvim_buf_get_lines", "https://neovim.io/doc/user/api.html#nvim_buf_get_lines()"),
        ("vim.keymap.set", "https://neovim.io/doc/user/lua.html#vim.keymap.set()"), ("love.graphics.print", "https://love2d.org/wiki/love.graphics.print"),
        ("socket.http.request", "https://luarocks.org/search?q=luasocket"),
    ])
    func documentation(name: String, address: String) {
        let summary = LuaProjectSummary(manifests: [
            ".luarc.json": "{ \"runtime.version\": \"LuaJIT\" }", "a.rockspec": "package = 'a'\ndependencies = { 'luasocket' }",
        ])
        #expect(LuaDocumentation.fallback(for: name, fromFile: "lua/a.lua", summary: summary)?.links.map(\.url.absoluteString) == [address])
        #expect(LuaDocumentation.fallback(for: "custom", fromFile: "lua/a.lua", summary: summary) == nil)
    }

    @Test("Lapis routes lead to their handlers, and LÖVE's files to files")
    func frameworks() async throws {
        let workspace = try await OpenWorkspace([
            "app.lua": """
            local lapis = require("lapis")
            local app = lapis.Application()
            app:enable("etlua")
            local function show(self) end
            app:get("/orders", show)
            app:match("order", "/orders/:id", show)
            app:post("/inline", function(self) end)
            local client = {}
            function client:get(a, b) end
            client:get("/own", show)
            return app
            """,
            "conf.lua": "love.filesystem.load(\"levels/one.lua\")()\n", "levels/one.lua": "",
        ])
        #expect(try await workspace.follow("\"/orders\"", "app.lua") == "app.lua:4")
        #expect(try await workspace.follow("\"/orders/:id\"", "app.lua") == "app.lua:4")
        #expect(try await workspace.follow("\"/own\"", "app.lua").hasPrefix("none: There is no"))
        #expect(try await workspace.follow("\"levels/one.lua\"", "conf.lua") == "levels/one.lua:1")
        #expect(await workspace.routes() == ["GET /orders → show", "ROUTE /orders/:id → show"])
        #expect(workspace.overview.frameworks.map(\.displayName) == ["Lapis", "LÖVE"])
    }

    // MARK: - Any text

    @Test("Reads any part of a file without running over its end")
    func truncation() {
        let source = """
        ---@class A: B
        ---@field x fun(a: string): C|nil, D
        local M <close> = setmetatable({ a = 1, ["b"] = function(...) return ... end; [1] = 2 }, { __index = N })
        function M.x.y:z(a, b) goto done; ::done:: self.q = a.b["c"][d]:e{ f = 1 }"g" end
        for i, j in pairs(t) do if not i then break elseif #j > 0 then else end end
        repeat local ok, r = pcall(require, "x") until ok or r and [==[ s ]==]
        a, b.c, d[1] = f(), function() end
        return M, 0x1F
        """
        let units = Array(source.utf16)
        for length in 0...units.count {
            let part = String(decoding: units[..<length], as: UTF16.self)
            for span in LanguageRegistry.builtIn.highlight(part, as: .lua) {
                #expect(span.offset >= 0 && span.length > 0 && span.offset + span.length <= length)
            }
        }
    }

    @Test("Nesting without end is cut short, and long lines take time that grows with their length", arguments: [
        "(", "[", "{", "f(", "f{", "a.b(", "function() ", "function f() ", "if a then ", "while a do ", "for a in b do ", "repeat ", "do ", "a[", "a = ",
        "a.", "a:b ", "a,", "not ", "- ", "a or ", "local ", "local a = ", "return ", "return function() ", "setmetatable(", "end ", "::", "--[[", "x = {a = ",
    ])
    func hostile(piece: String) {
        let started = Date()
        _ = LuaLanguageProvider().highlight(String(repeating: piece, count: 5_000))
        #expect(Date().timeIntervalSince(started) < 10, "\(piece)")
    }

    @Test("Code after something nested too deep is still read")
    func afterDeepNesting() async {
        let deep = String(repeating: "f(function() ", count: 2_000) + String(repeating: " end)", count: 2_000)
        let fixture = await SourceFixture(["a.lua": "local function f() end\n\(deep)\nfunction last() f() end\n"])
        #expect(await fixture.follow("f()", in: "last() f()", "a.lua") == "a.lua:1")
        #expect(await fixture.declaration("last", "a.lua") != nil)
    }

    @Test("Values that refer to each other in circles are followed to an end")
    func circles() async {
        let fixture = await SourceFixture([
            "a.lua": "local b = require('b')\nlocal M = setmetatable({}, { __index = b })\nM.x = b.y\nlocal z = z or M.x\nz.go()\nfunction M.f() return M.f() end\nM.f().g()\nreturn M\n",
            "b.lua": "local a = require('a')\nreturn setmetatable({ y = a.x }, { __index = a })\n",
        ])
        #expect(await fixture.follow("go", in: "z.go", "a.lua") == "external z.go")
        #expect(await fixture.follow("g()", in: ").g()", "a.lua") == "unresolved")
    }
}
