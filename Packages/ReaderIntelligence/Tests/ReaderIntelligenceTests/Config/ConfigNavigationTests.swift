import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("ConfigNavigation")
struct ConfigNavigationTests {
    @Test("Dockerfile stages, arguments and copied files lead to where they come from")
    func dockerfile() async throws {
        let dockerfile = """
        # syntax=docker/dockerfile:1
        ARG NODE=20
        FROM node:${NODE}-alpine AS Deps
        WORKDIR /app
        COPY package.json scripts ./
        RUN --mount=type=bind,from=0,source=/x,target=/y \\
            # a comment between lines
            echo $NODE $HOME

        FROM deps AS build
        ENV PORT=8080 MODE="prod"
        COPY --from=deps /app/node_modules ./node_modules
        COPY ["conf/nginx.conf", "/etc/nginx/"]
        RUN <<EOF
        FROM nowhere AS trap
        EOF

        FROM nginx:1.27
        COPY --from=nginx:1.27 /a /b
        COPY --from=build --chown=1:1 /app/dist /srv
        EXPOSE ${PORT}
        CMD ["node", "server.js", "$PORT"]
        """
        let workspace = try await OpenWorkspace([
            "web/Dockerfile.prod": dockerfile, "web/package.json": "{}", "conf/nginx.conf": "", "web/scripts/run.sh": "",
        ])
        let path = "web/Dockerfile.prod"
        for (text, expected) in [
            ("NODE}-alpine", "\(path):2"), ("package.json", "web/package.json:1"), ("scripts ./", "none: 'scripts' is a folder"),
            ("0,source", "\(path):3"), ("NODE $HOME", "\(path):2"), ("deps AS build", "\(path):3"), ("deps /app", "\(path):3"),
            ("conf/nginx.conf", "conf/nginx.conf:1"), ("build --chown", "\(path):10"), ("PORT}", "\(path):11"),
            ("PORT\"]", "\(path):11"), ("nginx:1.27 /a", "none: There is no"), ("HOME", "none: There is no"),
        ] {
            let destination = try await workspace.follow(text, path)
            #expect(destination.hasPrefix(expected), "\(text) led to \(destination)")
        }
        let outline = await workspace.intelligence.outline(of: path)
        #expect(outline.map(\.declaration.name) == ["NODE", "Deps", "build", "nginx:1.27"])
        #expect(outline[2].children.map(\.declaration.name) == ["PORT", "MODE"])
        let stage = try #require(outline.first { $0.declaration.name == "Deps" })
        #expect(await workspace.intelligence.references(to: stage.declaration).map(\.line) == [6, 10, 12])
    }

    @Test("Stages that start from the same image are told apart by their number")
    func unnamedStages() async throws {
        let workspace = try await OpenWorkspace(["Containerfile": """
        FROM golang:1.23
        FROM golang:1.23
        COPY --from=0 /bin/a /a
        COPY --from=1 /bin/b /b
        """])
        #expect(try await workspace.follow("0 /bin", "Containerfile") == "Containerfile:1")
        #expect(try await workspace.follow("1 /bin", "Containerfile") == "Containerfile:2")
    }

    @Test("Compose files lead to services, volumes, builds, stages and files, also across files of one folder")
    func compose() async throws {
        let workspace = try await OpenWorkspace([
            "compose.yaml": """
            x-env: &defaults
              restart: always
            services:
              web:
                <<: *defaults
                build:
                  context: ./web
                  dockerfile: prod.Dockerfile
                  target: runtime
                env_file: .env
                depends_on:
                  db:
                    condition: service_healthy
                volumes: [data:/var/lib, "./nginx.conf:/etc/nginx.conf:ro"]
              worker:
                build: worker
                image: registry.example.com/app/worker.py
                network_mode: "service:web"
                extends:
                  file: common.yml
                  service: base
              db:
                image: postgres:16
                networks:
                  - back
            volumes:
              data:
            networks: {back: {}}
            """,
            "compose.override.yaml": "services:\n  web:\n    depends_on: [cache, worker]\n",
            "common.yml": "services:\n  base:\n    image: alpine\n",
            "web/prod.Dockerfile": "FROM alpine AS base\nFROM base AS runtime\n", "worker/Containerfile": "FROM alpine\n",
            ".env": "A=1", "nginx.conf": "",
        ])
        let path = "compose.yaml"
        for (text, expected) in [
            ("*defaults", "\(path):1"), ("./web", "web/prod.Dockerfile:1"), ("prod.Dockerfile", "web/prod.Dockerfile:1"),
            ("runtime", "web/prod.Dockerfile:2"), (".env", ".env:1"), ("db:\n        condition", "\(path):22"),
            ("data:/var", "\(path):27"), ("./nginx.conf", "nginx.conf:1"), ("worker\n    image", "worker/Containerfile:1"),
            ("registry.example.com", "none: There is no"), ("web\"", "\(path):4"), ("common.yml", "common.yml:1"),
            ("base", "common.yml:2"), ("back\n", "\(path):28"),
        ] {
            let destination = try await workspace.follow(text, path)
            #expect(destination.hasPrefix(expected), "\(text) led to \(destination)")
        }
        #expect(try await workspace.follow("cache", "compose.override.yaml").hasPrefix("none: No 'cache' is declared under 'services'"))
        #expect(try await workspace.follow("worker", "compose.override.yaml") == "\(path):15")
        let outline = await workspace.intelligence.outline(of: path)
        #expect(outline.map(\.declaration.name) == ["x-env", "services", "volumes", "networks"])
        #expect(outline[1].children.map(\.declaration.name) == ["web", "worker", "db"])
    }

    @Test("Pipelines lead to the jobs they need and to the workflows and actions of the repository")
    func pipelines() async throws {
        let workspace = try await OpenWorkspace([
            ".github/workflows/ci.yml": """
            on: [push]
            jobs:
              build:
                runs-on: ubuntu-latest
                steps:
                  - uses: actions/checkout@v4
                  - uses: ./.github/actions/setup
                  - run: |
                      needs: nothing
                      ./scripts/run.sh
              test:
                needs: build
                uses: ./.github/workflows/test.yml
              deploy: {needs: [build, test]}
            """,
            ".github/workflows/test.yml": "on: workflow_call\n", ".github/actions/setup/action.yml": "name: Setup\n",
            ".gitlab-ci.yml": ".base: {image: ruby}\nrspec:\n  extends: .base\n  needs: [lint]\nlint:\n  script: rake\n",
            ".circleci/config.yml": "jobs:\n  unit: {}\nworkflows:\n  main:\n    jobs:\n      - unit\n",
        ])
        let path = ".github/workflows/ci.yml"
        for (text, expected) in [
            ("actions/checkout", "none: There is no"), ("./.github/actions/setup", ".github/actions/setup/action.yml:1"),
            ("nothing", "none: There is no"), ("build\n    uses", "\(path):3"), ("./.github/workflows/test.yml", ".github/workflows/test.yml:1"),
            ("test]", "\(path):11"),
        ] {
            let destination = try await workspace.follow(text, path)
            #expect(destination.hasPrefix(expected), "\(text) led to \(destination)")
        }
        #expect(try await workspace.follow(".base\n", ".gitlab-ci.yml") == ".gitlab-ci.yml:1")
        #expect(try await workspace.follow("lint]", ".gitlab-ci.yml") == ".gitlab-ci.yml:5")
        #expect(try await workspace.follow("unit\n", ".circleci/config.yml") == ".circleci/config.yml:2")
    }

    @Test("Quadlet units lead to each other and to their files")
    func quadlet() async throws {
        let workspace = try await OpenWorkspace([
            "deploy/web.container": """
            [Unit]
            After=db.service network-online.target data-volume.service

            [Container]
            Image=app.build
            Volume=data.volume:/var/lib/data:Z
            Network=shop.network
            EnvironmentFile=-./web.env
            """,
            "deploy/db.container": "[Container]\nImage=postgres\n", "deploy/data.volume": "[Volume]\n", "deploy/shop.network": "[Network]\n",
            "deploy/app.build": "[Build]\nFile=../Containerfile\n", "deploy/web.env": "", "Containerfile": "FROM alpine\n",
        ])
        let path = "deploy/web.container"
        for (text, expected) in [
            ("db.service", "deploy/db.container:1"), ("network-online.target", "none: No unit in this workspace"),
            ("data-volume.service", "deploy/data.volume:1"), ("app.build", "deploy/app.build:1"), ("data.volume", "deploy/data.volume:1"),
            ("shop.network", "deploy/shop.network:1"), ("./web.env", "deploy/web.env:1"),
        ] {
            let destination = try await workspace.follow(text, path)
            #expect(destination.hasPrefix(expected), "\(text) led to \(destination)")
        }
        #expect(try await workspace.follow("../Containerfile", "deploy/app.build") == "Containerfile:1")
        let outline = await workspace.intelligence.outline(of: path)
        #expect(outline.map(\.declaration.name) == ["[Unit]", "[Container]"].map { $0.trimmingCharacters(in: ["[", "]"]) })
        #expect(outline[1].children.map(\.declaration.name) == ["Image", "Volume", "Network", "EnvironmentFile"])
    }

    @Test("TOML files have an outline of tables, and paths in them lead to files and folders")
    func toml() async throws {
        let workspace = try await OpenWorkspace([
            "Cargo.toml": """
            name = "top"
            [workspace]
            members = ["crates/core", "crates/*"]
            [package]
            readme = "docs/README.md"
            [dependencies]
            local = { path = "crates/core", version = "1.0" }
            [[bin]]
            path = "src/tool.rs"
            """,
            "crates/core/Cargo.toml": "[package]\nname = \"core\"\n", "docs/README.md": "", "src/tool.rs": "fn main() {}",
        ])
        for (text, expected) in [
            ("crates/core", "crates/core/Cargo.toml:1"), ("crates/*", "none: There is no"), ("docs/README.md", "docs/README.md:1"),
            ("src/tool.rs", "src/tool.rs:1"),
        ] {
            let destination = try await workspace.follow(text, "Cargo.toml")
            #expect(destination.hasPrefix(expected), "\(text) led to \(destination)")
        }
        let outline = await workspace.intelligence.outline(of: "Cargo.toml")
        #expect(outline.map(\.declaration.name) == ["name", "workspace", "package", "dependencies", "bin"])
        #expect(outline[3].children.map(\.declaration.name) == ["local"])
    }

    @Test("Kubernetes objects are found by name, and lock files add no symbols")
    func symbols() async throws {
        let workspace = try await OpenWorkspace([
            "k8s/web.yaml": """
            apiVersion: apps/v1
            kind: Deployment
            metadata:
              name: web
            ---
            apiVersion: v1
            kind: Service
            metadata: {name: web-service}
            spec: {}
            """,
            "blocks/lockers.yaml": "website-key: 1\n", "pnpm-lock.yaml": "packages:\n  web@1:\n    resolution: {}\n", "app.go": "package app\n\nfunc website() {}\nfunc name() {}\n",
        ])
        let found = await workspace.intelligence.symbols(matching: "web")
        #expect(found.map(\.name) == ["website", "web", "website-key", "web-service"])
        #expect(found.compactMap(\.signature).suffix(3) == ["Deployment web", "website-key: 1", "Service web-service"])
        // Code comes before the keys that every file has.
        #expect(await workspace.intelligence.symbols(matching: "name").map(\.language) == [.go, .yaml, .yaml])
        let outline = await workspace.intelligence.outline(of: "k8s/web.yaml")
        #expect(outline.last?.children.map(\.declaration.name) == ["apiVersion", "kind", "metadata", "spec"])
    }

    @Test("A project with more code than the index holds keeps its main configuration, and loses the rest first")
    func fullIndex() {
        let code = (0..<100).map { "src/f\($0).go" }
        let deep = (0..<20).map { "vendor/lib/x\($0).yaml" }
        let files = WorkspaceIndexBuilder.indexable(deep + code + ["compose.yaml", "notes.txt", "ci/a.toml"], capacity: 50)
        #expect(files.prefix(3) == ["compose.yaml", "ci/a.toml", "vendor/lib/x0.yaml"])
        #expect(files[5] == "src/f0.go" && files.last == "vendor/lib/x19.yaml" && files.count == 122)
    }
}
