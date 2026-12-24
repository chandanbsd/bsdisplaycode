import Foundation

extension LanguageRegistry {
    /// Every format the reader knows. A folder from Files and a Git snapshot use this one list, so both expose the
    /// same files. Any other text is shown without colors.
    public static let builtIn = LanguageRegistry(descriptors: [
        // C# and Markdown, read by Roslyn and cmark-gfm.
        LanguageDescriptor(id: .csharp, fileExtensions: ["cs"]),
        LanguageDescriptor(
            id: .csharpProject,
            fileExtensions: ["csproj", "props", "targets"],
            symbolImageName: "shippingbox"
        ),
        LanguageDescriptor(
            id: .markdown,
            fileExtensions: ["md", "markdown"],
            symbolImageName: "doc.text",
            capabilities: [.markdownRendering]
        ),

        // Swift, C-family and the Apple ecosystem.
        LanguageDescriptor(
            id: .swift,
            fileExtensions: ["swift", "swiftinterface"],
            exactFileNames: ["Package.swift"],
            symbolImageName: "swift",
            capabilities: [.fileOutline]
        ),
        LanguageDescriptor(id: .objectiveC, fileExtensions: ["m", "h"], capabilities: [.fileOutline]),
        LanguageDescriptor(id: .objectiveCpp, fileExtensions: ["mm"], capabilities: [.fileOutline]),
        LanguageDescriptor(id: .c, fileExtensions: ["c"], capabilities: [.fileOutline]),
        LanguageDescriptor(
            id: .cpp,
            fileExtensions: ["cc", "cpp", "cxx", "hpp", "hxx", "hh"],
            capabilities: [.fileOutline]
        ),
        LanguageDescriptor(id: .metal, fileExtensions: ["metal"], symbolImageName: "square.stack.3d.up"),
        LanguageDescriptor(id: .xcodeProject, fileExtensions: ["pbxproj"], symbolImageName: "hammer"),
        LanguageDescriptor(id: .xcodeWorkspace, fileExtensions: ["xcworkspacedata"], symbolImageName: "hammer"),
        LanguageDescriptor(id: .xcodeScheme, fileExtensions: ["xcscheme"], symbolImageName: "slider.horizontal.3"),
        LanguageDescriptor(id: .xcconfig, fileExtensions: ["xcconfig"], symbolImageName: "gearshape"),
        LanguageDescriptor(
            id: .swiftPackageResolved,
            exactFileNames: ["Package.resolved"],
            symbolImageName: "shippingbox"
        ),
        LanguageDescriptor(id: .podfile, exactFileNames: ["Podfile", "Podfile.lock"], symbolImageName: "shippingbox"),
        LanguageDescriptor(id: .podspec, fileExtensions: ["podspec"], symbolImageName: "shippingbox"),
        LanguageDescriptor(
            id: .privacyManifest,
            fileExtensions: ["xcprivacy"],
            symbolImageName: "hand.raised",
            capabilities: [.resourcePreview]
        ),
        LanguageDescriptor(
            id: .entitlements,
            fileExtensions: ["entitlements"],
            symbolImageName: "key",
            capabilities: [.resourcePreview]
        ),
        LanguageDescriptor(
            id: .plist,
            fileExtensions: ["plist"],
            symbolImageName: "list.bullet.rectangle",
            capabilities: [.resourcePreview]
        ),
        LanguageDescriptor(
            id: .stringCatalog,
            fileExtensions: ["xcstrings"],
            symbolImageName: "globe",
            capabilities: [.resourcePreview]
        ),
        LanguageDescriptor(
            id: .strings,
            fileExtensions: ["strings"],
            symbolImageName: "globe",
            capabilities: [.resourcePreview]
        ),
        LanguageDescriptor(
            id: .stringsDict,
            fileExtensions: ["stringsdict"],
            symbolImageName: "globe",
            capabilities: [.resourcePreview]
        ),
        LanguageDescriptor(id: .storyboard, fileExtensions: ["storyboard"], symbolImageName: "rectangle.3.group"),
        LanguageDescriptor(id: .xib, fileExtensions: ["xib"], symbolImageName: "rectangle.3.group"),
        LanguageDescriptor(id: .coreDataModel, exactFileNames: ["contents"], symbolImageName: "cylinder.split.1x2"),
        LanguageDescriptor(
            id: .assetCatalog,
            exactFileNames: ["Contents.json"],
            symbolImageName: "photo.on.rectangle",
            capabilities: [.resourcePreview]
        ),

        // Java.
        LanguageDescriptor(id: .java, fileExtensions: ["java"], capabilities: [.fileOutline]),
        LanguageDescriptor(id: .maven, exactFileNames: ["pom.xml"], symbolImageName: "shippingbox"),
        LanguageDescriptor(
            id: .gradle,
            fileExtensions: ["gradle", "lockfile"],
            exactFileNames: ["build.gradle.kts", "settings.gradle.kts", "libs.versions.toml", "gradle.properties"],
            symbolImageName: "shippingbox"
        ),
        LanguageDescriptor(id: .javaResource, fileExtensions: ["sql", "jsp", "ftl", "xhtml"]),

        // Python.
        LanguageDescriptor(id: .python, fileExtensions: ["py", "pyi", "pyw"], capabilities: [.fileOutline]),
        LanguageDescriptor(id: .lockfile, fileExtensions: ["lock"], symbolImageName: "lock"),
        // Recognised by `isRequirementsFile`.
        LanguageDescriptor(id: .requirements, symbolImageName: "shippingbox"),
        LanguageDescriptor(id: .pythonVersion, exactFileNames: [".python-version"], symbolImageName: "gearshape"),

        // Rust. `Cargo.toml` and `Cargo.lock` are TOML like any other.
        LanguageDescriptor(id: .rust, fileExtensions: ["rs"], capabilities: [.fileOutline]),
        LanguageDescriptor(id: .rustToolchain, exactFileNames: ["rust-toolchain"], symbolImageName: "gearshape"),

        // Go.
        LanguageDescriptor(id: .go, fileExtensions: ["go"], capabilities: [.fileOutline]),
        LanguageDescriptor(id: .goModule, exactFileNames: ["go.mod", "go.work"], symbolImageName: "shippingbox"),
        LanguageDescriptor(id: .goChecksums, exactFileNames: ["go.sum", "go.work.sum"], symbolImageName: "lock"),
        LanguageDescriptor(id: .goVersion, exactFileNames: [".go-version"], symbolImageName: "gearshape"),

        // Elixir. `mix.lock` is a term of the language, as `mix.exs` is.
        LanguageDescriptor(id: .elixir, fileExtensions: ["ex", "exs"], exactFileNames: ["mix.lock"], capabilities: [.fileOutline]),
        LanguageDescriptor(id: .elixirTemplate, fileExtensions: ["heex"], symbolImageName: "doc.text"),
        LanguageDescriptor(id: .eex, fileExtensions: ["eex", "leex"], symbolImageName: "doc.text"),

        // Lua. Rockspecs and the settings of its tools are Lua too.
        LanguageDescriptor(
            id: .lua, fileExtensions: ["lua", "rockspec"], exactFileNames: [".busted", ".luacheckrc"], capabilities: [.fileOutline]
        ),

        // Page templates of Go and Rust projects.
        LanguageDescriptor(id: .template, fileExtensions: ["tmpl", "gotmpl", "gohtml", "tera", "hbs"], symbolImageName: "doc.text"),

        // Containers. A list of ignored files comes first, so that `Dockerfile.dockerignore` is one.
        LanguageDescriptor(
            id: .ignoreList,
            fileExtensions: ["dockerignore", "containerignore", "gitignore"],
            exactFileNames: [
                ".containerignore", ".dockerignore", ".eslintignore", ".gcloudignore", ".gitattributes", ".gitignore", ".helmignore",
                ".hgignore", ".ignore", ".npmignore", ".prettierignore", ".rgignore", ".stylelintignore", ".vercelignore", "codeowners",
            ],
            symbolImageName: "eye.slash"
        ),
        LanguageDescriptor(
            id: .dockerfile,
            fileExtensions: ["dockerfile", "containerfile"],
            fileNameStems: ["dockerfile", "containerfile"],
            symbolImageName: "shippingbox",
            capabilities: [.fileOutline]
        ),
        LanguageDescriptor(
            id: .unitFile,
            fileExtensions: Set(UnitFileReader.quadletKinds + UnitFileReader.systemdKinds),
            symbolImageName: "gearshape.2",
            capabilities: [.fileOutline]
        ),

        // Configuration of any project.
        LanguageDescriptor(
            id: .yaml,
            fileExtensions: ["yaml", "yml", "cff"],
            exactFileNames: [
                ".clang-format", ".clang-tidy", ".clangd", ".eslintrc", ".gemrc", ".prettierrc", ".stylelintrc", ".yamllint", "pubspec.lock",
            ],
            symbolImageName: "gearshape",
            capabilities: [.fileOutline]
        ),
        LanguageDescriptor(
            id: .toml,
            fileExtensions: ["toml"],
            // Podman and its libraries read these.
            exactFileNames: ["containers.conf", "registries.conf", "storage.conf", "pipfile"],
            symbolImageName: "gearshape",
            capabilities: [.fileOutline]
        ),
        LanguageDescriptor(
            id: .ini,
            fileExtensions: ["cfg", "ini", "desktop"],
            exactFileNames: [
                ".coveragerc", ".editorconfig", ".flake8", ".gitconfig", ".gitmodules", ".npmrc", ".pylintrc", ".pypirc", "pip.conf",
                "supervisord.conf",
            ],
            symbolImageName: "gearshape"
        ),
        LanguageDescriptor(
            id: .environment, fileExtensions: ["env"], exactFileNames: [".flaskenv"], fileNameStems: [".env"], symbolImageName: "gearshape"
        ),
        LanguageDescriptor(id: .properties, fileExtensions: ["properties"], symbolImageName: "gearshape"),
        LanguageDescriptor(id: .toolVersions, exactFileNames: [".tool-versions"], symbolImageName: "gearshape"),
        LanguageDescriptor(
            id: .serverConfig, fileExtensions: ["conf", "cnf"],
            exactFileNames: [".htaccess", "caddyfile", "ssh_config", "sshd_config"], symbolImageName: "gearshape"
        ),
        LanguageDescriptor(id: .hcl, fileExtensions: ["hcl", "nomad", "tf", "tfvars"], symbolImageName: "gearshape"),
        LanguageDescriptor(
            id: .shell, fileExtensions: ["bash", "ksh", "sh", "zsh"],
            exactFileNames: [".bash_aliases", ".bash_profile", ".bashrc", ".envrc", ".profile", ".zshenv", ".zshrc", "gradlew", "mvnw"],
            symbolImageName: "terminal"
        ),
        LanguageDescriptor(
            id: .makefile, fileExtensions: ["mk"], exactFileNames: ["gnumakefile"], fileNameStems: ["makefile"], symbolImageName: "hammer"
        ),

        // Formats any project can use.
        LanguageDescriptor(
            id: .json,
            fileExtensions: ["json", "json5", "jsonc", "jsonl", "code-workspace", "geojson", "ndjson", "webmanifest"],
            exactFileNames: [
                ".babelrc", ".firebaserc", ".jshintrc", ".swcrc", ".watchmanconfig", "bun.lock", "composer.lock", "deno.lock", "flake.lock",
                "pipfile.lock",
            ],
            symbolImageName: "curlybraces"
        ),
        LanguageDescriptor(id: .xml, fileExtensions: ["xml", "svg"]),
        LanguageDescriptor(id: .html, fileExtensions: ["html", "htm"], symbolImageName: "doc.text"),
        LanguageDescriptor(id: .text, fileExtensions: ["txt"], symbolImageName: "doc.plaintext"),
    ])
}
