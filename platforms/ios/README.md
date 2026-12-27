# 万象拼音 · iOS（宿主 App + 自定义键盘扩展，EVO 内核）

本目录实现 iOS 原生输入法前端：

| Target | 类型 | 作用 |
|---|---|---|
| `WanxiangIOS`（产物 `Wanxiang.app`） | 宿主 App（`application`） | 首次部署/重新编译词库、下载语言模型、导入词库 `.yaml/.txt`、同步用户词频、导出同步快照到「文件」App、引导启用键盘 |
| `WanxiangKeyboard`（产物 `WanxiangKeyboard.appex`） | 键盘扩展（`app-extension`，`com.apple.keyboard-service`） | 26 键中文输入、候选栏点选与翻页、中英切换、符号页、退格长按连发、地球键切换键盘 |
| `WanxiangIOSTests` | XCTest | 在 iOS 模拟器上真实编译部署词库、跑 `nihao` 组句与上屏、验证无 JIT 的 LuaJIT 与模型头校验 |

## 关键架构决策（对应 iOS 平台硬限制）

1. **内核静态合并，禁用外部插件动态加载**
   - iOS 扩展不能 `dlopen` 外部未签名 `.dylib`，因此 `build_evo_sdk.py` 用 `BUILD_SHARED_LIBS=OFF`、`BUILD_MERGED_PLUGINS=ON`、`ENABLE_EXTERNAL_PLUGINS=OFF` 把 `librime-evo + lua + octagram` 编进一个静态库，并与 `leveldb / marisa / yaml-cpp` 合并后打包为 `WanxiangRime.xcframework`（含 `ios-arm64` 与 `ios-arm64-simulator` slice）。
   - `librime-evo-lua` 自带的 LuaJIT CMake 模板把 `APPLE` 写死为 macOS，脚本用精确锚点替换给它打上 `TARGET_SYS=iOS` + iPhoneOS/模拟器 sysroot 补丁，并在编译宏与 Lua 运行时双重关闭 JIT（`LUAJIT_DISABLE_JIT` + `jit.off`），满足 iOS W^X 与 App Store 规则。
2. **词库编译只放在宿主 App 中，键盘绝不部署**
   - 键盘扩展有严格内存配额（超限被 Jetsam 直接杀死重启）。宿主 App 把内置方案复制到共享目录并在宿主进程执行部署；成功后才写入 `.wanxiang-deployed` 部署标记文件。
   - 键盘只在标记存在时后台线程初始化引擎并创建会话；词库未就绪时键盘自动降级为普通英文直输，并在候选栏提示用户打开「万象拼音」App 部署。
   - 宿主每次成功部署生成新 `deployToken`，键盘检测到 token 变化后自动重建会话加载最新词库。
3. **App Group 共享目录与回退**
   - 默认 App Group：`group.im.wanxiang.ime.ios`（可用 `--app-group` 或 `APP_GROUP` 环境变量改成自己开发者团队名下的 `group.<你的域名>`）。
   - 共享根目录在 App Group 容器下的 `WanxiangRime/`（`Shared/` 放方案与字典源文件，`UserData/` 放编译 build、用户词库、用户词频和 `.dlm` 模型）。未签名测试模拟器取不到 App Group 容器时自动回退 App 沙盒 `Application Support/WanxiangRime`。
4. **许可证对 App Store 友好**
   - 前端原创代码为 BSD 3-Clause；内核与插件均为 BSD/MIT，无 GPL 静态传染（不基于 GPL 的 Squirrel/Hamster 源码改写）。
   - 方案词库按上游 `CC BY 4.0` 保留署名；上架时请在 App 内「关于/许可说明」中展示许可文本与上游版权声明。
   - 两个 Target 均已附带 `PrivacyInfo.xcprivacy`（声明 `NSPrivacyTracking=false`、零收集数据类型、仅声明 UserDefaults `CA92.1` 与文件时间戳 `C617.1` 访问原因）。
5. **内存安全**
   - 键盘收到内存警告时立即清空并销毁会话，下次按键/激活时按需重建。
   - `.dlm` 语言模型为 mmap 映射且跨会话共享，但 288MB 模型在部分小内存 iPhone 上仍建议由用户自行选择是否下载。

## 云端编译验证（无需 Apple 开发者账号）

GitHub Actions 工作流 `.github/workflows/ios-build.yml` 在 macOS Runner 上执行：

- 构建 iOS 真机 arm64 和模拟器 arm64 的静态合并内核并做 `-all_load` 链接探针。
- 在 iOS 模拟器上运行 `WanxiangIOSTests`（真实部署词库 + 打字冒烟测试，`CODE_SIGNING_ALLOWED=NO`）。
- 编译 `iphoneos` Release 真机包（`CODE_SIGNING_ALLOWED=NO`）并上传未签名 `.app` zip artifact 供检查。

## 本机真机安装（自用签名 / 侧载）

### 方式 A：Xcode 自动签名（推荐开发者账号用户）

在 `platforms/ios` 下：

```bash
python3 scripts/generate_project.py \
  --bundle-prefix com.yourname.wanxiang \
  --app-group group.com.yourname.wanxiang \
  --team-id ABCDE12345
xcodegen generate --spec WanxiangIOS.xcodegen.json
open WanxiangIOS.xcodeproj
```

在 Xcode 中选中 **WanxiangIOS** 与 **WanxiangKeyboard** 两个 target → Signing & Capabilities，确认 Team 与你的开发者账号一致、App Groups 为你的 `group.com.yourname.wanxiang`（个人付费账号会在 Apple 开发者后台自动同步，或在 Identifiers 页面手动添加 App Group）。连接 iPhone 选择 `WanxiangIOS` scheme 点击 Run。

### 方式 B：命令行导出开发/Ad-Hoc IPA

```bash
cd platforms/ios
# 首次仍需先跑通内核与资源准备（或直接跑过 make build 生成 build/sdk 和 build/stage）
make build

TEAM_ID=ABCDE12345 EXPORT_METHOD=development \
BUNDLE_PREFIX=com.yourname.wanxiang \
APP_GROUP=group.com.yourname.wanxiang \
bash scripts/export_ipa.sh
```

产物位于 `platforms/ios/dist/development/`。用 Apple Configurator 2、Xcode Devices 窗口或 `devicectl` 安装到已登记 UDID 的设备；免费个人开发者账号签名有效期为 7 天（之后需重签），付费开发者账号为 1 年。

### 侧载工具（AltStore / Sideloadly）

使用 AltStore/Sideloadly 安装时需注意：

- 免费证书通常无法开通 **App Groups** 能力——本工程提供沙盒回退，但键盘和宿主 App 处于不同进程沙盒时，**键盘将看不到宿主 App 私有沙盒里部署的词库**！
- 因此：**7 天免费签名侧载必须启用 App Group（需要付费 Apple Developer Program 账号，或使用支持应用组能力的签名服务）**，或者在本地把键盘与宿主的默认路径改为同一容器。购买开发者账号是稳定自用的最省事路径。

## App Store 上架清单

1. 准备付费 Apple Developer 账号，在 App Store Connect 创建应用记录，主包 Bundle ID 默认 `<prefix>`，键盘扩展为 `<prefix>.keyboard`。
2. 主 App 和键盘扩展的 Bundle ID 都需在后台开启 **App Groups** 并关联同一个 `group.xxx`；将 `App Group` 写进自定义签名 provisioning profile，使用 Manual/Automatic 签名分别设置（在 `project.json` 的 `settings.configs.release` 配置 `PROVISIONING_PROFILE_SPECIFIER` 或 Xcode 自动签名）。`export_ipa.sh` 默认使用 `automatic` + `-allowProvisioningUpdates`。
3. 若希望键盘内直接点击提示跳回宿主 App 触发部署，需要打开 `RequestsOpenAccess`（`OPEN_ACCESS=1`）；**默认关闭（`RequestsOpenAccess=false`）更容易过隐私审核**。
4. App 内补充「许可与开源声明」页面，附上：
   - librime-evo / librime-evo-lua / librime-evo-octagram（BSD-3-Clause）、LuaJIT（MIT）、LevelDB/marisa/yaml-cpp 许可文本；
   - 万象拼音方案词库的 CC BY 4.0 署名链接；
   - 本前端代码的 BSD-3-Clause 许可。
5. 提审前在真机覆盖：首次未部署提示、宿主部署完成后键盘热加载、中英切换、后台切换输入法后候选不残留、小内存设备运行与模型下载中途退到后台恢复。

## 已知边界（首版原型说明）

- 当前 UI 为原生 UIKit 基础实现（26 键全拼 + 符号页），未实现九宫格、滑行输入、长按候选多音字调频菜单和离线语音（Android 端的离线语音栈未移植到 iOS）。
- 语言模型下载为单文件下载并做文件头/大小校验，暂未实现断点续传；下载期间建议保持宿主 App 在前台。
