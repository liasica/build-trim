import Foundation

enum Language: String, Codable, CaseIterable, Identifiable {
    case rust, go, node, dart, jvm, swift, python, dotnet, php, cpp, zig, beam

    var id: String { rawValue }

    var name: String {
        switch self {
        case .rust: "Rust"
        case .go: "Go"
        case .node: "Node.js"
        case .dart: "Dart / Flutter"
        case .jvm: "Java / Kotlin"
        case .swift: "Swift / Xcode"
        case .python: "Python"
        case .dotnet: "C# / .NET"
        case .php: "PHP"
        case .cpp: "C / C++"
        case .zig: "Zig"
        case .beam: "Elixir / Erlang"
        }
    }

    /// 自动清理时删除的内容
    var scope: String {
        switch self {
        case .rust: "`target` 中的中间产物，保留可执行文件和库"
        case .go: "`go-build` 编译缓存中最久没用的条目"
        case .node: "`node_modules`、`.next`、`.nuxt`、`.turbo`、`.svelte-kit`、`.angular`、`.parcel-cache`"
        case .dart: "`build`（含其中的安装包和符号文件）、`.dart_tool`"
        case .jvm: "Gradle 的 `build`（含其中的安装包）、`.gradle`、`.kotlin`、`.cxx`，Maven 的 `target`"
        case .swift: "`.build`、`Pods`、Xcode 的 `DerivedData`"
        case .python: "有依赖清单的 `.venv`、`venv`，以及 `.tox`、`.nox`"
        case .dotnet: "`bin`、`obj`"
        case .php: "有 `composer.lock` 的 `vendor`"
        case .cpp: "CMake 的 `build`、`cmake-build-*`"
        case .zig: "`.zig-cache`、`zig-cache`"
        case .beam: "`_build`、Mix 的 `deps`"
        }
    }

    /// 按编译单元或缓存条目清理，其余语言整目录删除
    var isPartial: Bool { self == .rust || self == .go }
}

/// 按目录名、同级工程文件和目录内的标记文件识别构建产物
struct Recognizer {
    let language: Language
    let folders: [String]
    let markers: [String]
    var inside: String?
}

enum Catalog {
    static let recognizers = [
        Recognizer(language: .node, folders: ["node_modules", ".next", ".nuxt", ".turbo", ".svelte-kit", ".angular", ".parcel-cache"],
                   markers: ["package.json"]),
        Recognizer(language: .dart, folders: ["build", ".dart_tool"], markers: ["pubspec.yaml"]),
        Recognizer(language: .cpp, folders: ["build", "cmake-build-*"], markers: ["CMakeLists.txt"], inside: "CMakeCache.txt"),
        Recognizer(language: .jvm, folders: ["build", ".gradle", ".kotlin", ".cxx"],
                   markers: ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"]),
        Recognizer(language: .jvm, folders: ["target"], markers: ["pom.xml"]),
        Recognizer(language: .swift, folders: [".build"], markers: ["Package.swift"]),
        Recognizer(language: .swift, folders: ["Pods"], markers: ["Podfile"]),
        Recognizer(language: .python, folders: [".venv", "venv"],
                   markers: ["pyproject.toml", "requirements.txt", "uv.lock", "poetry.lock", "Pipfile"], inside: "pyvenv.cfg"),
        Recognizer(language: .python, folders: [".tox", ".nox"], markers: ["tox.ini", "noxfile.py", "pyproject.toml"]),
        Recognizer(language: .dotnet, folders: ["bin", "obj"], markers: ["*.csproj", "*.fsproj", "*.vbproj"]),
        Recognizer(language: .php, folders: ["vendor"], markers: ["composer.lock"]),
        Recognizer(language: .zig, folders: [".zig-cache", "zig-cache"], markers: ["build.zig"]),
        Recognizer(language: .beam, folders: ["_build", "deps"], markers: ["mix.exs"]),
        Recognizer(language: .beam, folders: ["_build"], markers: ["rebar.config"])
    ]

    /// 不进入查找的目录
    static let skipped: Set<String> = ["node_modules", ".git", ".venv", "venv", "vendor", "Pods", ".cargo", ".rustup",
                                       "externals", "_actions", "_tool"]

    static let derivedData = Files.resolve("~/Library/Developer/Xcode/DerivedData")

    private static func matches(_ name: String, _ pattern: String) -> Bool {
        if pattern.hasPrefix("*") { return name.hasSuffix(pattern.dropFirst()) }
        if pattern.hasSuffix("*") { return name.hasPrefix(pattern.dropLast()) }
        return name == pattern
    }

    /// 识别目录所属的语言，`siblings` 为同级的全部名称，省略时按需读取
    static func recognize(_ path: String, siblings: Set<String>? = nil) -> Language? {
        if Rust.isTarget(path) { return .rust }
        let name = Files.name(path)
        let candidates = recognizers.filter { $0.folders.contains { matches(name, $0) } }
        guard !candidates.isEmpty, Files.isFolder(path) else { return nil }
        let siblings = siblings ?? Set(Files.names(Files.parent(path)))
        return candidates.first { rule in
            rule.markers.contains { marker in
                marker.hasPrefix("*") ? siblings.contains { matches($0, marker) } : siblings.contains(marker)
            } && (rule.inside.map { Files.exists(path + "/" + $0) } ?? true)
        }?.language
    }

    /// 查找目录下的全部构建产物，`since` 限定只进入此后有变动的子目录
    static func discover(_ folder: String, since: Date? = nil, known: (String) -> Bool = { _ in false },
                         found: (String, Language) -> Void) {
        let entries = Files.entries(folder)
        let siblings = Set(entries.map(\.name))
        for entry in entries where entry.isFolder {
            let path = folder + "/" + entry.name
            if known(path) { continue }
            if let language = recognize(path, siblings: siblings) {
                found(path, language)
            } else if !skipped.contains(entry.name) {
                if let since, let info = Files.info(path), info.changed < since { continue }
                discover(path, since: since, known: known, found: found)
            }
        }
    }

    /// 项目源文件的最近修改时间，不含构建产物和依赖
    static func newest(_ folder: String) -> Date {
        let entries = Files.entries(folder)
        let siblings = Set(entries.map(\.name))
        var result = Date.distantPast
        for entry in entries {
            let path = folder + "/" + entry.name
            if entry.isFolder {
                if skipped.contains(entry.name) || recognize(path, siblings: siblings) != nil { continue }
                result = max(result, newest(path))
            } else if entry.name != ".DS_Store", let info = Files.info(path) {
                result = max(result, info.modified)
            }
        }
        return result
    }

    /// 列出 Xcode 为各工程创建的派生数据目录
    static func derived() -> [String] {
        Files.names(derivedData).map { derivedData + "/" + $0 }.filter { Files.exists($0 + "/info.plist") }
    }
}
