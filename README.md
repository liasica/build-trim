# Build Trim

监听本机各项目的构建产物，在构建结束或项目闲置后清理，释放磁盘空间。

需要 macOS 15 或以上版本。在 macOS 26 及以上版本中使用液态玻璃外观。

![概览](docs/overview.png)

![项目](docs/projects.png)

## 功能

- **概览**：各语言的占用空间、可清理空间、最近清理和最近变动。每种语言对应一个容器，宽度为占用空间，液面高度为其中可清理的比例。
- **项目**：全部构建产物目录，可按语言查看，可搜索、排除或删除。
- **立即清理**：按当前规则列出可清理的内容，可全选，也可按语言或目录选择，确认后删除。
- **清理日志**：按天列出每次清理的时间、项目、触发方式、依据和释放的空间。
- **应用内更新**：每天检查一次 GitHub 上的新版本，下载并核对 SHA-256 后自动安装。可在「设置」中关闭，或用菜单中的「检查更新…」手动更新。
- **后台监听**：关闭主窗口后继续运行，可从菜单栏图标打开。

## 支持的语言

| 语言 | 清理内容 | 清理条件 | 默认 |
| --- | --- | --- | --- |
| Rust | `target` 中的中间产物，保留可执行文件和库 | 旧构建的目标文件；中间产物超过 15 GB；14 天未编译 | 启用 |
| Go | `go-build` 编译缓存中最久没用的条目 | 缓存超过 30 GB | 启用 |
| Node.js | `node_modules`、`.next`、`.nuxt`、`.turbo`、`.svelte-kit`、`.angular`、`.parcel-cache` | 项目闲置 30 天 | 关闭 |
| Dart / Flutter | `build`、`.dart_tool` | 项目闲置 30 天 | 关闭 |
| Java / Kotlin | Gradle 的 `build`、`.gradle`、`.kotlin`、`.cxx`，Maven 的 `target` | 项目闲置 30 天 | 关闭 |
| Swift / Xcode | `.build`、`Pods`、`DerivedData` | 项目闲置 30 天 | 关闭 |
| Python | 有依赖清单的 `.venv`、`venv`，以及 `.tox`、`.nox` | 项目闲置 30 天 | 关闭 |
| C# / .NET | `bin`、`obj` | 项目闲置 30 天 | 关闭 |
| PHP | 有 `composer.lock` 的 `vendor` | 项目闲置 30 天 | 关闭 |
| C / C++ | CMake 的 `build`、`cmake-build-*` | 项目闲置 30 天 | 关闭 |
| Zig | `.zig-cache`、`zig-cache` | 项目闲置 30 天 | 关闭 |
| Elixir / Erlang | `_build`、Mix 的 `deps` | 项目闲置 30 天 | 关闭 |

清理条件和监听目录可在「设置」中修改。纳入 Git 的目录和有进程正在使用的项目不清理。文件直接删除，不移到废纸篓。

## 安装

从 [Releases](https://github.com/liasica/build-trim/releases/latest) 下载 `Build-Trim-<版本>.zip`，解压后把 `Build Trim.app` 移到「应用程序」文件夹。支持 Apple 芯片与 Intel。

应用没有经过 Apple 公证，首次打开会被拦下。在「系统设置」→「隐私与安全性」中点按「仍要打开」。

从源码安装需要 Xcode 26 或以上版本，应用安装到 `~/Applications/Build Trim.app`：

```bash
make install
```

## 命令行

预览已启用语言可清理的内容：

```bash
~/Applications/Build\ Trim.app/Contents/MacOS/BuildTrim --dry-run
```

清理一次：

```bash
~/Applications/Build\ Trim.app/Contents/MacOS/BuildTrim --clean
```

## 发布

修改 `Resources/Info.plist` 中的两处版本号并提交，然后执行：

```bash
make release
```

更新内容取自上个版本以来的 `feat`、`fix` 和 `perf` 提交。

## 数据

设置、清单和日志保存在 `~/Library/Application Support/Build Trim`。用 `--data <目录>` 可指定其他位置。

## 许可证

[MIT](LICENSE)
