# 万象拼音 · macOS（原生 IMKit 前端，EVO 内核）

本目录提供万象拼音的原生 macOS 输入法前端，使用系统 `InputMethodKit`（`IMKInputController`），静态链接 `librime-evo` 并合并 Lua 与 Octagram 插件（静态关闭 LuaJIT JIT，兼容 Hardened Runtime，不依赖外部 `.dylib`）。

- 前端代码许可证：BSD 3-Clause（见 `LICENSE`）。第三方组件许可证随包附带（EVO/librime BSD、插件 BSD、LuaJIT MIT、方案 CC BY 4.0 等）。
- `distribution_code_name`：`wanxiang-ime-macos`
- 输入源 ID：`im.wanxiang.ime.macos.Hans`（简体）与 `.Hant`（繁体）
- 用户数据目录：`~/Library/Application Support/WanxiangIME/Rime`（独立于其他 Rime 前端，互不污染）
- 安装位置：`/Library/Input Methods/Wanxiang.app`

## 首次部署与使用流程

1. 安装 `.pkg`（或把 `Wanxiang.app` 放入 `/Library/Input Methods/`），注销并重新登录 macOS。
2. 首次启动后台输入法进程后，会自动部署内置的万象 EVO 专用方案（约 75MB 源文件，首次编译需要几十秒到几分钟）。状态栏图标在部署期间显示 `…`，完成后显示 `万`。
3. 菜单栏「万」图标菜单提供：
   - 输入方案切换
   - 中英文切换
   - 重新部署 / 同步用户数据
   - 下载语言模型（`wanxiang-lts-zh-hans.dlm`，约 288MB，从 CNB 或 GitHub Releases 下载并校验 `Rime::EvoGrammar/2` 文件头后触发加载；模型可选，不下载时内核自动回退原生组句）
   - 偏好设置（内嵌预编辑、横排/竖排候选、字号）
4. 常用快捷键：`Shift` 切换中英（由方案 `switches` 决定），`Command` 组合键透传给宿主应用，`Ctrl` + `` ` `` 或方案默认热键走 Rime 键事件处理。

## 本机构建（需 macOS 13+ 与 Xcode）

依赖：`brew install cmake ninja xcodegen`，以及 Xcode Command Line Tools。

```bash
cd platforms/macos
make test    # 编译内核+依赖+XCTest（含部署 nihao 冒烟测试）+ 通用包
make pkg     # 在 dist/ 生成 .pkg 和 .zip
```

也可分步执行：

```bash
bash scripts/build_app.sh            # 默认构建 Release arm64;x86_64
RUN_TESTS=1 bash scripts/build_app.sh
bash scripts/package_pkg.sh
```

### 本机开发快速安装（不打包 pkg）

```bash
cp -R build/DerivedData/Build/Products/Release/Wanxiang.app /Library/Input\ Methods/
# 注册并启用（需要管理员权限安装到 /Library/Input Methods）
"/Library/Input Methods/Wanxiang.app/Contents/MacOS/Wanxiang" --register-input-source
```

### 命令行维护参数

- `--register-input-source`：调用 `TISRegisterInputSource` 并启用主输入模式
- `--enable-input-source` / `--select-input-source` / `--disable-input-source`
- `--reload`：通知正在运行的万象后台重新部署
- `--quit`：退出后台进程
- `--version`：打印版本

## GitHub Actions 云端验证

仓库工作流 `.github/workflows/macos-build.yml` 在 `macos-15-intel`（自动选择最新 Xcode 26；公共 arm64 池排队较长时 Intel 池可立即跑通通用包编译与测试）（Apple Silicon）Runner 上自动执行：

1. 从 `shared/manifests/apple-evo-sources.json` 锁定 commit/SHA256 下载源码，交叉编译 universal 静态合并 EVO 库与依赖（含 `-all_load` 链接探针）。
2. 暂存并校验 EVO 专用方案，生成 `XcodeGen` 工程并编译 universal `Wanxiang.app`。
3. 执行 XCTest：按键映射、UTF-8 偏移转换、模型头校验、真实引擎部署与 `nihao` 上屏冒烟测试。
4. 生成 `.pkg` 和 `.zip` 构建产物并上传 artifact（默认 CI 为无签名包；发布正式包时配置 `CODE_SIGN_IDENTITY`、`INSTALLER_SIGN_IDENTITY` 和 Apple notarytool 凭据后再签名公证）。
