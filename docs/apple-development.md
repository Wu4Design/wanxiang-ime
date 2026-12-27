# 万象拼音 macOS 与 iOS 开发文档（EVO 内核）

> 适用分支：`feat/macos-ios-evo`
> 覆盖范围：`platforms/macos`、`platforms/ios`、`platforms/apple`、`shared/apple`、对应 GitHub Actions 工作流。

---

## 1. 目标与总体方案

本仓库原有的三个前端分别基于不同技术栈（Android：Fcitx5 系；Windows：小狼毫改；Linux：Fcitx5 模块），但它们共享同一个底层事实：**内核是 `librime-evo`，方案是 `rime-wanxiang-for-librime-evo` 专用分支，依赖 Lua 和 Octagram 两个插件**。

给 macOS 和 iOS 加原生支持时，有两条明显不同的路：

- **套壳鼠须管 Squirrel / 直接装官方方案**：macOS 装 Squirrel + 万象方案、iOS 装仓输入法 Hamster + 万象方案，今天就能用，但它们用的是标准 `librime`（非 EVO 内核），UI 也不是万象自己的。不属于本方案。
- **本方案（仓库原生支持）**：在仓库内新增独立的 `platforms/macos` 和 `platforms/ios`，两端都**从源码静态编译同一个 `librime-evo`（合并 Lua + Octagram，静态链入，无外部动态插件 `.dylib`）**，复用仓库统一的方案白名单打包脚本与品牌资源。

架构总览：

```
                       shared/manifests/apple-evo-sources.json
                                  (锁定源码 commit / SHA256 / 最低系统版本)
                                            |
                  platforms/apple/scripts/build_evo_sdk.py
        +-----------------------------------+-----------------------------------+
        | macOS: universal libWanxiangRime.a (arm64;x86_64)                     | iOS: device arm64 + sim universal .a -> WanxiangRime.xcframework
        v                                                                     v
shared/tools/bundle-wanxiang-scheme.py <── stage_scheme.py (白名单+必填校验) ── rime-data/ (方案源数据，约 75MB)
        |                                                                     |
        v                                                                     v
shared/apple/engine/WXRimeEngine.mm   (纯 Foundation C API 封装：setup / initialize / deploy / session / context) ──┐
shared/apple/engine/WXModelDownloader.mm (可选 .dlm 模型下载 + Rime::EvoGrammar/2 文件头校验)                      │
        |                                                                                                         |
        | macOS AppKit / IMKit                                                                       | iOS UIKit / UIInputViewController
        v                                                                                           v
platforms/macos: Wanxiang.app (IMKServer + WXInputController + WXCandidatePanel + 菜单/设置窗口)      platforms/ios: Wanxiang.app (宿主部署/下载/导入/导出) + WanxiangKeyboard.appex (只读键盘)
```

---

## 2. 目录与文件职责

### 2.1 共享部分

| 路径 | 职责 |
|---|---|
| `shared/manifests/apple-evo-sources.json` | 锁文件：EVO 核心、Lua、LuaJIT、Octagram、方案的 commit 与 tarball SHA256；LevelDB/marisa/yaml-cpp 的 gitlink commit；Boost 1.92 下载地址与 SHA256；最低部署版本（macOS 13.0、iOS 15.0）；官方 `.dlm` 下载源与 magic 字符串 |
| `platforms/apple/scripts/build_evo_sdk.py` | 下载并校验源码、编译依赖、给 Lua 插件打补丁、静态构建并合并 `libWanxiangRime.a`、逐架构 `-all_load` 链接探针、iOS 合成 XCFramework |
| `platforms/apple/scripts/stage_scheme.py` | 复用 `shared/tools/bundle-wanxiang-scheme.py` 的 `allowed()` / `REQUIRED` / `validate_zip()` 校验，输出 `rime-data/` 与 `rime-scheme-manifest.json` |
| `platforms/apple/scripts/make_icon.py` | 纯 Python 标准库生成 1024×1024 无 alpha 品牌占位图标 PNG（macOS 用 `sips`+`iconutil` 转 `.icns`，iOS 放单尺寸 AppIcon 目录） |
| `platforms/apple/scripts/test_apple_build.py` | 离线单测与工程配置静态检查（无需 macOS/Xcode 即可在 Linux/Windows 运行） |
| `shared/apple/engine/WXRimeEngine.h/.mm` | 唯一一份对 Rime C API 的封装：`WXRimeEngine` 单例、结构体 `data_size` 初始化与 `free_*` 配对、UTF-8 字节偏移转 UTF-16 `NSRange`、会话/候选/分页/选项/方案列表接口 |
| `shared/apple/engine/WXModelDownloader.h/.mm` | `NSURLSession` 下载 `.dlm`，检查大小与 `Rime::EvoGrammar/2\0`（19 字节含 NUL）文件头，原子替换用户目录旧模型（失败回滚备份） |

### 2.2 macOS（`platforms/macos/`）

- 产物：`Wanxiang.app`（安装到 `/Library/Input Methods/Wanxiang.app`），用 `pkgbuild` 生成 `.pkg` 并生成 `.zip`。
- `distribution_code_name`：`wanxiang-ime-macos`；`app_name`：`rime.wanxiang-ime.apple`（日志前缀规范 `rime.x`）。
- 用户数据目录：`~/Library/Application Support/WanxiangIME/Rime`（独立，不与鼠须管 `~/Library/Rime` 冲突）。
- 输入源 ID：
  - `im.wanxiang.ime.macos.Hans`（默认启用）
  - `im.wanxiang.ime.macos.Hant`
  - 修改位置：`Sources/WXInputSource.mm` 常量与 `scripts/generate_project.py` 的 `ComponentInputModeDict`（离线测试会交叉比对两者一致性，改一边不改另一边会报错）。

各源码文件：

- `Sources/main.mm`：`NSApplication` 入口、创建 `IMKServer`（连接名读 Info.plist `InputMethodConnectionName`），处理 CLI 维护参数（`--register-input-source` 等）。
- `Sources/WXInputController.mm`：`IMKInputController` 子类。要点：
  - `recognizedEvents` 只声明 `NSEventMaskKeyDown | NSEventMaskFlagsChanged`。
  - `Command` 按住的组合键直接 `return NO` 透传给宿主 App，绝不吞快捷键。
  - `flagsChanged` 修饰键：区分按下/释放（释放加 `kReleaseMask = 1<<30`），`kSuperMask = 1<<26`（注意不是 X11 `64`）；`CapsLock` 只在状态翻转时发送一次避免连跳两次。
  - 上屏：`commit_composition` / `process_key` 后先 `get_commit` → `client insertText:` → `free_commit`，commit 后**不立刻 `setMarkedText:@""`**（否则部分客户端会把刚插入的文字覆盖掉）；只有非上屏清空（如失焦/取消）才清 marked text。
  - `sel_start/sel_end` 是 UTF-8 字节偏移，必须先转 UTF-16 单位再传给 `setMarkedText:selectionRange:`。
  - 会话内设置 `soft_cursor=NO`。
- `Sources/WXCandidatePanel.mm`：非激活 `NSPanel`（`NSWindowStyleMaskNonactivatingPanel`，跨 Space 显示），自定义 `NSView` 绘制圆角深色背景、高亮候选色块、标签/正文/注音颜色分离，支持鼠标点选和滚轮翻页；按光标矩形（`attributesForCharacterIndex:lineHeightRectangle:`）定位并防出屏翻转。
- `Sources/WXRimeKeyMap.h/.mm`：macOS 虚拟键码/字符 → Rime keysym 与修饰掩码。
- `Sources/WXAppDelegate.mm`：全局 Rime 生命周期、后台线程首次/手动部署、状态栏菜单、方案选择/中英切换/同步/模型下载分发（通过本地通知转发给活跃 `WXInputController`）。
- `Sources/WXSettingsWindowController.mm`：纯代码 AppKit 偏好窗口（内嵌预编辑、横竖排、候选字号），存于 `NSUserDefaults`。

### 2.3 iOS（`platforms/ios/`）

产物结构：

```
Wanxiang.app (宿主 App)
├── rime-data/                        # 内置方案源文件（folder reference 原样拷贝）
├── PrivacyInfo.xcprivacy
└── PlugIns/
    └── WanxiangKeyboard.appex        # 键盘扩展（不内嵌 75MB 方案源文件，减少冷启动负担）
        └── PrivacyInfo.xcprivacy
```

- `distribution_code_name`：`wanxiang-ime-ios`。
- 共享数据根目录 `WXWorkspace.rootDirectory`：
  1. 优先 `NSFileManager containerURLForSecurityApplicationGroupIdentifier:`（App Group 容器）下的 `WanxiangRime/`。
  2. 未签名模拟器测试拿不到 App Group 容器时，回退到 App 沙盒 `Application Support/WanxiangRime`（离线测试自己传入临时目录 `rootDirectory`）。
  - 子目录约定：
    - `Shared/`：方案 yaml/dicts/data/lua（宿主从 bundle `rime-data` 复制到 `Shared.tmp-UUID`，再与旧目录交换，避免键盘读到半截目录）。
    - `UserData/`：Rime `user_data_dir`（编译产物 `build/`、`user.yaml`、userdb、`sync/`、`wanxiang-lts-zh-hans.dlm`）。

生命周期与状态同步：

```
宿主 App (WXWorkspace)
  prepareSharedData -> 后台编译部署 -> 写 .wanxiang-deployed 标记 + deployToken (UUID)

键盘扩展 (WXKeyboardViewController)
  viewDidLoad / viewWillAppear
    -> 检查 isWorkspaceReady（有标记 + 有 build 目录）
    -> 未就绪：候选栏提示「请先在万象拼音 App 中部署词库」，字母键直接走 textDocumentProxy 英文直输（键盘永远可用）
    -> 已就绪：后台队列 setup + initialize（不占主线程）
    -> 成功后主线程 createSession，记录 _deployTokenLoaded
    -> 每次 viewWillAppear 对比 deployToken，发现宿主重新部署过就销毁旧会话并新建会话
```

iOS 关键实现细节：

- `WXWorkspace.prepareAndDeployBundledSchemeAt:` 内置硬保护：如果当前 bundle 带 `NSExtension` 或 `CFBundlePackageType == XPC!`，直接返回错误拒绝部署，防止有人误在键盘扩展里触发编译把内存撑爆。
- 键盘扩展 `APPLICATION_EXTENSION_API_ONLY = YES`：源码不使用 `UIApplication.sharedApplication` 等非扩展安全 API（文件在 `Keyboard/` 内）。
- `RequestsOpenAccess` 默认 `false`：中文打字与读取 App Group 文件不需要完全访问权限；若将来要在键盘内直接 `openURL` 跳回宿主部署，构建时加 `OPEN_ACCESS=1`（或 `generate_project.py --open-access`）。
- 键盘键盘面：26 键 QWERTY + `123` 符号页、`中/英` 切换、`act_space`（候选中发 Rime space 选首选，否则直输空格）、`确认/换行` 动态标题、`shift` 临时大写、退格长按 `0.42s` 后 `0.09s` 连发（非重复计时链 + `TouchDown`/`TouchUp`/`TouchCancel` 配对）、候选栏 `‹` `›` 翻页、`🌐` 调 `advanceToNextInputMode`。
- 内存安全：收到 `UIApplicationDidReceiveMemoryWarningNotification` 立即 `clear_composition` + `destroy_session` 并清本地快照，后续按需重建会话。

---

## 3. 内核构建细节（最容易踩坑的部分）

### 3.1 为什么不用 librime-evo 官方 macOS 预编译 SDK？

`librime-evo` nightly 确实发布了 `rime-<sha>-macOS-universal.tar.bz2` 和 `rime-deps-...`，但它的 `Makefile` `release` 目标是 `-DBUILD_MERGED_PLUGINS=OFF -DENABLE_EXTERNAL_PLUGINS=ON`：**插件是外置动态库（`lib/rime-plugins/*.dylib`）**。这会带来两个问题：

1. iOS **不能使用**（Apple 禁止在 App/扩展里加载不在可执行文件或已签名 Framework 中的外部可执行插件）。
2. macOS 要开启 `disable-library-validation`、逐个签名 dylib，公证时也多一层麻烦。

所以我们两端统一用 **源码静态合并**（`BUILD_SHARED_LIBS=OFF`、`BUILD_STATIC=ON`、`BUILD_MERGED_PLUGINS=ON`、`ENABLE_EXTERNAL_PLUGINS=OFF`、`RIME_PLUGINS="lua octagram"`），最终只产出一个 `libWanxiangRime.a` / `WanxiangRime.xcframework`。

### 3.2 依赖闭包（已验证）

- 核心依赖只有：**Boost 1.92（仅头文件）+ LevelDB + marisa-trie + yaml-cpp**。
- LevelDB 编译时显式关闭第三方压缩/缓存库探测：`-DHAVE_CRC32C=FALSE -DHAVE_SNAPPY=FALSE -DHAVE_ZSTD=FALSE -DHAVE_TCMALLOC=FALSE`，避免 CI 机器上意外链到 Homebrew 的 `snappy`/`zstd` 导致目标机器缺库。
- iOS 交叉编译依赖时必带 `-DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY`：避免 CMake 的 `check_*` 测试去链接可执行 iOS 二进制导致配置阶段失败。
- 依赖最低 CMake 策略兼容：传 `-DCMAKE_POLICY_VERSION_MINIMUM=3.5`，兼容镜像里新版 CMake 4.x 与较老 marisa/yaml-cpp `cmake_minimum_required` 并存。

### 3.3 LuaJIT 补丁与关 JIT

上游 `librime-evo-lua/cmake/BuildLuaJIT.cmake.in` 有这几个问题（已在源码上核实）：

1. `APPLE` 分支硬编码 `-mmacosx-version-min=`，即使目标是 iOS 也会拼出无效 flag。
2. 不向 Makefile 传 `TARGET_SYS=iOS`。
3. `APPLE` 分支把 `luajit_host_cc` 写死为 `CMAKE_C_COMPILER`（iOS 交叉编译时这是目标编译器，产出的 `buildvm` 是 iOS 二进制，**在 macOS 主机上根本运行不了**！）。

`build_evo_sdk.py` 的 `patch_lua_plugin()` 用精确字符串替换（要求 `text.count(anchor) == 1`，上游一改就抛 `RuntimeError`）做：

- iOS：
  - `LuaJIT.cmake` 的 host 编译器改为 `${LUAJIT_HOST_CC}`（脚本生成 `/usr/bin/clang` wrapper 并编译运行 8 字节指针探针验证）。
  - `target_flags` 的 `-mmacosx-version-min` 替换为 `-miphoneos-version-min`（`CC` wrapper 也带 `-isysroot` 和对应系统最低版本 flag）。
  - 额外传 `TARGET_SYS=iOS`（LuaJIT Makefile 原生识别 `iOS`，设置 `LJVM_MODE=machasm`、`-fno-omit-frame-pointer`、`LUAJIT_TARGET_IPHONE=1` 等）。
- macOS：
  - **保留原 `luajit_host_cc = CMAKE_C_COMPILER`**，避免把空变量传进去。
  - `CC` 同样替换为 `@LUAJIT_TARGET_CC@`（统一静态 `.a` 目标 `libluajit.a`，不链接 `luajit` 命令行可执行文件，避开构建 strip 步骤）。
- 两端统一加 `-DLUAJIT_DISABLE_JIT` 编译宏，并在 `src/lib/lua.cc` 的 `Lua::Lua()` 打开标准库后执行 `if jit then jit.off(true, true) end`。

### 3.4 静态库合并与链接探针

直接把 4 个 `.a` 用 `ar -x` 解到同一目录会因同名 `.o`（例如不同子目录下同名源文件）互相覆盖而**静默丢对象文件**。脚本用纯 Python 顺序解析 `ar` 归档（支持 BSD `#1/` 长文件名、`//` 长名表、跳过旧符号索引 `__.SYMDEF`），把每个对象按全局递增序号重命名后再 `ar -q` + `ranlib` 打包。

之后立即做 **`-all_load` 链接探针**：对每个架构单独编译一个 `-dynamiclib` 链接合并后的 `.a` 和 Foundation 框架并跑 `otool -L`——如果有任何未解析符号（缺依赖、LuaJIT 对象没链全等）在这一步就会立刻失败，不会拖到后面 Xcode 链接才报错。

### 3.5 Rime 模块自动加载

静态链接下 `rime_api.cc` 在非 `RIME_BUILD_SHARED_LIBS` 分支会引用 `rime_require_module_core/dict/gears/levers` 以及 `RIME_EXTRA_MODULES`（由 `plugins_modules` 生成的 `lua`、`octagram`）对应的 `rime_require_module_*` 符号，从而把静态库里的模块对象从 `.a` 拉出来。前端链接时仍统一加 `-all_load`（两端 target 内静态库只有我们自己的合并库，系统库都是 `.tbd`，不受影响）以保留所有静态注册构造函数。

---

## 4. 工程生成方式（XcodeGen JSON）

仓库不手写 `.pbxproj`。`platforms/macos/scripts/generate_project.py` 和 `platforms/ios/scripts/generate_project.py` 用纯 Python 生成 **JSON 格式 XcodeGen spec**，再由 XcodeGen 2.49.1 生成 `.xcodeproj`：

- macOS 生成 `platforms/macos/WanxiangMac.xcodegen.json` → `WanxiangMac.xcodeproj`（scheme `WanxiangMac`）。
- iOS 生成 `platforms/ios/WanxiangIOS.xcodegen.json` → `WanxiangIOS.xcodeproj`（scheme `WanxiangIOS`，包含键盘扩展 target 和测试 target）。

关键写法与注意点：

1. 资源拷贝通过 `sources` 数组声明：`{"path": "build/stage/rime-data", "type": "folder"}` 是蓝色文件夹引用（保留目录名），没有顶层 `resources:` 字段（写了会被 XcodeGen 忽略）。
2. 每个 target 都显式提供 `CFBundleExecutable`、`CFBundlePackageType`、`CFBundleIdentifier` 等：XcodeGen 对 `bundle` 类型默认不生成 `CFBundleExecutable`，漏了 XCTest 包会无法加载。
3. 测试 target 不依赖 App target（不设置 `TEST_HOST`），以独立测试进程运行，所以测试里的方案资源通过 `[NSBundle bundleForClass:self.class].resourceURL` 读取（测试 target 自己也拷贝了 `rime-data` 文件夹）。
4. `Info.plist` 和 `.entitlements` 都生成在 `build/` 下，不放在源码目录里，避免被源码目录整体扫描误拷进 Bundle Resources。
5. App Group 与包 ID 覆盖参数：
   - 脚本参数：`--bundle-prefix`、`--app-group`、`--team-id`、`--open-access`（iOS）。
   - 构建环境变量：`BUNDLE_PREFIX`、`APP_GROUP`、`TEAM_ID`、`OPEN_ACCESS=1`（`build_app.sh` 和 `export_ipa.sh`）。
   - `.entitlements` 中写 `$(WANXIANG_APP_GROUP)`，由 Xcode 在签名处理 entitlements 时用 build setting `WANXIANG_APP_GROUP` 展开。

---

## 5. 本地 Mac 编译（你自己 Mac 上直接跑）

### 5.1 准备环境

- macOS 13+，安装 Xcode（建议 Xcode 16.4 或 Xcode 26.x；`xcodebuild -version` 能正常输出）并 `sudo xcodebuild -license accept`、装好 Command Line Tools。
- 建议安装 CMake 3.31 / Ninja / XcodeGen：

```bash
# Homebrew 方式（网络慢可只装缺的；xcodegen 也可直接下载官方 zip 安装）
brew install cmake ninja xcodegen
```

无 Homebrew 安装 XcodeGen 的手动方式：

```bash
curl -fL -o /tmp/xcodegen.zip https://github.com/yonaskolb/XcodeGen/releases/download/2.49.1/xcodegen.zip
rm -rf /tmp/xcodegen-unpack && mkdir -p /tmp/xcodegen-unpack
unzip -q /tmp/xcodegen.zip -d /tmp/xcodegen-unpack
sudo mkdir -p /usr/local/bin /usr/local/share/xcodegen
sudo cp "$(find /tmp/xcodegen-unpack -type f -name xcodegen | head -1)" /usr/local/bin/xcodegen
sudo cp -R "$(find /tmp/xcodegen-unpack -type d -name SettingPresets | head -1)" /usr/local/share/xcodegen/SettingPresets
sudo chmod +x /usr/local/bin/xcodegen
xcodegen --version
```

> 国内网络下载 codeload 源码 tarball 或 git 源码慢/断流时，`build_evo_sdk.py` 会自动重试 `codeload.github.com` 与 `ghproxy.net` 镜像，tarball 必须过 SHA256 校验才会采用。LevelDB 等 git 仓库依赖也会自动 fallback 到 `ghproxy.net` git 地址。

### 5.2 先跑 5 秒离线自检（任何系统都能跑）

```bash
python3 platforms/apple/scripts/test_apple_build.py
```

### 5.3 编译 macOS 版并打包

```bash
cd platforms/macos

# 完整流程：编译 EVO 静态库(arm64;x86_64) → 下载校验方案 → 生成 icns → XcodeGen → xcodebuild → .pkg + .zip
RUN_TESTS=1 bash scripts/build_app.sh
bash scripts/package_pkg.sh
```

产物：

- App：`platforms/macos/build/DerivedData/Build/Products/Release/Wanxiang.app`
- 安装包：`platforms/macos/dist/wanxiang-macos-<version>.pkg` 与 `.zip`

首次只重编前端（不重新编内核，省 10–20 分钟）：

```bash
SKIP_SDK=1 bash platforms/macos/scripts/build_app.sh
```

快速本机安装体验（开发者自签或本机直接运行）：

```bash
# 1. 拷入系统输入法目录（需管理员权限）
sudo ditto "build/DerivedData/Build/Products/Release/Wanxiang.app" "/Library/Input Methods/Wanxiang.app"
# 2. 注册并启用
sudo -u "$USER" "/Library/Input Methods/Wanxiang.app/Contents/MacOS/Wanxiang" --register-input-source
# 3. 注销当前 macOS 用户重新登录（首次装新 InputMethodKit 输入法建议执行），然后在输入法菜单选「万象拼音」
```

如果只想用开发者签名或公证分发：
- `build_app.sh` 支持环境变量 `CODE_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"`（未设时默认 `CODE_SIGNING_ALLOWED=NO`）。
- `package_pkg.sh` 支持 `INSTALLER_SIGN_IDENTITY="Developer ID Installer: ..."` 自动调 `productsign`。
- 公证需自行补 `xcrun notarytool submit ... --wait` 与 `xcrun stapler staple`（源码静态合并无第三方 dylib，公证最省事）。

### 5.4 编译 iOS 版并在模拟器跑测试

```bash
cd platforms/ios

# 默认：编 ios-device arm64 + ios-sim (arm64;x86_64) -> WanxiangRime.xcframework
# 并在 iOS 模拟器跑部署+nihao 冒烟测试，最后编 iphoneos Release 无签名 .app
RUN_TESTS=1 bash scripts/build_app.sh
```

输出：

- XCFramework：`platforms/ios/build/sdk/WanxiangRime.xcframework`
- 模拟器测试日志直接打到终端（XCTest 包含真实部署与打字测试，全量部署约需 1–3 分钟，属正常）
- 无签名真机包：`platforms/ios/dist/Wanxiang-ios-unsigned.zip`（仅供检查结构，**无签名包不能直接装进 iPhone**）

### 5.5 iOS 真机签名安装（三选一）

#### A. 用 Xcode 图形界面签名（最直观）

```bash
cd platforms/ios
python3 scripts/generate_project.py \
  --bundle-prefix com.yourname.wanxiang \
  --app-group group.com.yourname.wanxiang \
  --team-id YOUR_TEAM_ID
xcodegen generate --spec WanxiangIOS.xcodegen.json
open WanxiangIOS.xcodeproj
```

在 Xcode 左侧选中工程 → 分别选 `WanxiangIOS` 和 `WanxiangKeyboard` 两个 target → **Signing & Capabilities**：

1. 勾选 `Automatically manage signing`，选你的 Team。
2. 若报 App Groups 不存在：点 `+ Capability` → `App Groups` → 在列表里勾选/添加 `group.com.yourname.wanxiang`（两个 target 都要同一个 group）。
3. 选 `WanxiangIOS` scheme、连上 iPhone（开启开发者模式、信任电脑），按 `⌘R` 运行。
4. 手机解锁后到 `设置 → 通用 → 键盘 → 键盘 → 添加新键盘… → 第三方键盘` 勾选「万象拼音」，回宿主 App 点「部署」。

#### B. 命令行 archive + export 导出 IPA

先把 `build/sdk` 和 `build/stage` 准备好（跑过一次 `make build` 或 `SKIP_SDK=1` 后手动准备资源），然后：

```bash
TEAM_ID=YOUR_TEAM_ID EXPORT_METHOD=development \
BUNDLE_PREFIX=com.yourname.wanxiang \
APP_GROUP=group.com.yourname.wanxiang \
bash scripts/export_ipa.sh
```

`EXPORT_METHOD` 支持：
- `development`：开发证书直装已登记 UDID 设备
- `ad-hoc`：Ad Hoc 分发（Xcode 15+ 的 method 字符串就是 `ad-hoc`）
- `app-store-connect`（或写 `app-store`，脚本自动转换）：上传 App Store Connect 或 TestFlight

产物在 `platforms/ios/dist/<method>/`。脚本加了 `-allowProvisioningUpdates` 让 Xcode 自动更新描述文件。

#### C. 免费 Apple ID 7 天签名（重要限制）

免费 Apple ID 在 AltStore / Xcode Personal Team 下**无法开通 App Groups entitlement**。
没有 App Group 时，宿主 App 和键盘扩展各自处于不同沙盒：键盘读不到宿主部署的词库，只能停留在英文直输回退状态。
所以**自用手机中文输入请使用付费开发者账号（$99/年）并把 App Group 配对正确**；或者用公司/团队已开通 App Groups 的开发证书。

---

## 6. GitHub Actions 云端构建

工作流文件：

- `.github/workflows/macos-build.yml`（名称：`开发测试｜macOS 原生安装包（EVO）`）
- `.github/workflows/ios-build.yml`（名称：`开发测试｜iOS 键盘与宿主 App（EVO）`）

特点：

1. 触发条件：向非 `wanxiang` 正式分支 push 改动命中 `platforms/macos/**`、`platforms/ios/**`、`platforms/apple/**`、`shared/apple/**` 等路径，或 PR 命中这些路径，或手动 `workflow_dispatch`（支持开关测试、覆盖 bundle ID / App Group / Open Access）。
2. **不修改正式发布流程**：没有接入 `release.yml` / `prepare-unified-release.py` 的 `PLATFORMS`，Apple 改动不会影响现有 Android/Windows 正式发布指纹与 Release PR。
3. Runner 选择：默认 `macos-15-intel`。实测某些 GitHub 免费账号下公共 Apple Silicon arm64 池（`macos-15`、`macos-26`）排队可达数十分钟，而 `macos-15-intel` 秒级接单。本方案两个平台都编了双架构 slice（macOS `arm64;x86_64`，iOS 模拟器 `arm64;x86_64`），所以在 Intel Runner 上既能编译通用安装包，也能在本地 Intel 模拟器跑测试。若你有 arm64 大池配额，把 `runs-on` 改成 `macos-15` 或 `macos-26` 即可。
4. 工具安装：不用 `brew install cmake ninja xcodegen`（实测 Intel 镜像上 brew 会卡 15 分钟以上），直接复用镜像预装的 CMake/Ninja，并用 `curl` 下载固定版本 `XcodeGen 2.49.1` 按官方 `/usr/local` 布局安装。
5. 产物：只上传到 Actions artifacts（不上传 Release）。macOS 上传 `.pkg`/`.zip`/`SHA256SUMS.txt`；iOS 上传无签名 `Wanxiang-ios-unsigned.zip` 和 XCFramework/方案溯源清单。
6. Xcode 缓存提示：当前 CI 每次全量编 LevelDB/marisa/yaml-cpp 和 EVO。若后续想加速，可加 `actions/cache` 缓存 `build/sdk-work/sources`（下载源码缓存，安全），不建议跨 commit 缓存编译 build 目录（锁文件 commit 变了需要干净构建）。

---

## 7. 测试矩阵与验证边界

### 7.1 离线可自动跑的测试（本仓库已执行通过）

`platforms/apple/scripts/test_apple_build.py` 共 12 项：

- 锁文件字段与 SHA/commit 格式校验
- `ar` 归档解析：重复成员名、BSD `#1/` 长文件名、`//` 长名表、跳过符号索引，验证不丢字节
- `safe_extract_tar` 拦截 `../` 路径穿越与符号链接
- Lua 插件补丁：iOS / macOS 两分支锚点命中、关 JIT、iOS 不出现 `mmacosx` 标志、锚点漂移时立即报错
- 方案暂存：复用上游 `validate_zip`，拒绝 `.custom.yaml` 和非万象默认方案
- macOS 与 iOS XcodeGen spec：无非法顶层键（如 `resources`）、所有源码路径在磁盘存在、源码目录内无 `Info.plist` 误混入、`CFBundleExecutable`/`CFBundlePackageType` 存在、plist 类型可序列化、输入源 ID 与 `.mm` 常量一致、扩展类名与 `@interface` 一致、App Group 变量三处一致、开启/关闭 `RequestsOpenAccess` 符合参数
- `PrivacyInfo.xcprivacy` 与 `component.plist` XML plist 解析通过
- 所有 `.sh` 与 `postinstall` 通过 `bash -n` 语法检查

### 7.2 CI 上的真实编译与冒烟测试

- macOS XCTest（`WXMacTests`）：
  1. 修饰键/方向键/退格等映射常量测试
  2. `a你b` 混合中英文 UTF-8 字节偏移 → UTF-16 `NSRange` 测试
  3. `.dlm` 模型 magic 校验正反例测试
  4. **真实部署测试**：用内置方案在用户临时目录跑 `runDeploymentFullCheck`，输入 `nihao`，断言有候选或预编辑，选第 1 候选后断言产生上屏文本。
- iOS 模拟器 XCTest（`WXiOSTests`）：
  1. UTF-8 偏移测试与 `.dlm` magic 校验测试
  2. 在模拟器真实调用 `WXWorkspace` 部署内置方案，验证部署标记生成，输入 `nihao` 拿候选并选词上屏，切换 `ascii_mode` 验证无 JIT 的 Lua 内核运行正常。

### 7.3 必须在真机人工验证的项（代码无法替代）

- macOS：安装 `.pkg` 后注销重登能否在 Safari/终端/VS Code 正常上屏、候选窗跟随光标、`Command` 快捷键无丢失、切换输入法时不残留 marked text、深色/浅色背景可读性。
- iOS：真机安装后未部署提示跳转、宿主部署完成后键盘自动重载会话、连续快速打字、内存压力下键盘恢复、不同屏幕尺寸（小屏 SE 与大屏 Pro Max）键高、安全输入框（密码框 `IsASCIICapable=false` 不弹第三方键盘属于预期行为）、App Store 审核对隐私清单与键盘权限的核查。

---

## 8. 常见问题与排错（FAQ）

| 症状 | 原因与处理 |
|---|---|
| 构建 LuaJIT 时报 `Expected exactly one anchor, found 0` | 上游 `librime-evo-lua` 改了构建模板，锚点保护生效防止打错补丁。对照新版 `BuildLuaJIT.cmake.in` / `LuaJIT.cmake` 调整 `patch_lua_plugin` 中的字符串并重新验证。 |
| macOS 链接阶段报 `_rime_xxx` 或 leveldb/marisa 符号找不到 | 检查 `build/sdk/lib/libWanxiangRime.a` 是否为 universal、Xcode target `LIBRARY_SEARCH_PATHS` 是否含 `build/sdk/lib`、`OTHER_LDFLAGS` 是否含 `-all_load -lWanxiangRime`。 |
| iOS 模拟器链接报 `building for iOS Simulator, but linking in object file built for iOS` | `WanxiangRime.xcframework` 的 simulator slice 没编进去或被覆盖。重跑不带 `SKIP_SDK=1` 的 `build_app.sh`（会重新 `--make-xcframework`）。 |
| 装完 macOS `.pkg` 输入法列表里找不到万象 | 注销并重新登录 macOS；或运行 `/Library/Input\ Methods/Wanxiang.app/Contents/MacOS/Wanxiang --register-input-source`；仍不行检查「系统设置 → 键盘 → 输入法」里是否已手动勾选启用。 |
| iOS 键盘一直显示「请先在万象拼音 App 中部署词库」 | 1) 宿主 App 是否完成过部署（看宿主首页状态是否 `✅`）；2) 两个 target 的 App Groups 是否配置成完全相同的字符串且签名 profile 都包含该 group（免费个人证书开不了 App Groups 是常见根因）；3) 如果改了自己的 Bundle ID 但 entitlements 用的 `$(WANXIANG_APP_GROUP)` 没同步改，重新用 `APP_GROUP=...` 参数生成工程。 |
| 打字候选不更新或卡主线程 | 检查是否有后台部署持锁未完成（看宿主/菜单状态 `…`）。键盘扩展本身不在主线程做部署；首次加载词库初始化在后台队列，初始化完成前短暂走英文直输。 |
| 中文输入无语法模型组句效果 | 可选 `.dlm` 模型默认不随安装包分发（288MB），在菜单或宿主 App 点「下载语言模型」下载并校验后，重新部署或重建会话生效；不下载也能正常用内核原生组句。 |

---

## 9. 当前版本功能边界与后续建议

已实现：
- 两端共用 EVO 静态合并内核与方案、共享 C API 引擎桥；
- macOS 完整输入法闭环（IMK 事件、候选窗、菜单、部署、设置、模型下载、pkg 打包、XCTest）；
- iOS 完整最小闭环（宿主部署/模型/导入/导出、键盘 26 键与候选交互、App Group 共享、隐私清单、双签名方式导出脚本、模拟器 XCTest）。

建议的下一迭代方向（不影响当前编译闭环）：
1. 键位体验增强：iOS 九宫格/双拼键盘布局适配、按键气泡预览、滑动手势移动光标；macOS 候选窗竖排配色精细对齐 Squirrel 主题字段（直接读 `wanxiang` schema 的 `style` 节替代部分 `NSUserDefaults` 项）。
2. 模型下载断点续传：复用 Windows `WeaselDeployer` 的 ETag/Range 校验逻辑做成纯 Foundation 下载器。
3. 多候选自定义删除/调频/辅码筛选 UI：EVO 内核已提供 `edit_candidate`、`get_code_choices`、`select_code_choice` 等 C API（`WXRimeEngine` 可直接透传扩展），UI 层按需补充。
4. 等 Apple 两端 CI 稳定通过后，再评估接入 `prepare-unified-release.py` 与 `release.yml` 正式 Release 产物（需先解决 Apple 签名、公证、iOS App Store Connect 上传凭据与许可证展示合规）。

---

## 10. 当前验证状态（2026-12-27）

- **本地离线测试（Windows 开发机执行）**：`python3 platforms/apple/scripts/test_apple_build.py` 13 项全部通过；`shared/tools` 既有测试中不依赖 `jq` 的 32 项全部通过（另外 2 项 `test_sync_release_to_dev` 失败仅因 Windows 本机无 `jq`，与本次改动无关）。
- **GitHub Actions 云端编译**：已完成多轮真实 Runner 排障并修复了发现的脚本问题（Homebrew 卡死 → 改用镜像预装 CMake/Ninja + 固定版本 XcodeGen；Boost 文档软链接被安全解压拒绝 → 改为仅流式提取头文件；macOS LuaJIT host 编译器变量误替换；iOS 模拟器通用 slice 等）。**截至本文档更新时，云端尚未产出最终绿色构建产物**：修复后的最新一轮任务（提交 `ae8f7a15`）在 `macos-15-intel` 池中排队未接单，此前多轮排障消耗了时间。因此 **macOS / iOS 的 Xcode 编译与 XCTest 尚未经过真实 Mac 编译器的端到端验证**，首次在本地 Mac 运行时请按第 8 节 FAQ 排查编译期报错。
- 交付内容：本地分支 `feat/macos-ios-evo`、远端 fork 分支 `Wu4Design/wanxiang-ime@feat/macos-ios-evo`、合并补丁 `wanxiang-apple-support.patch`。
