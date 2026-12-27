# Apple 平台共享构建与引擎桥

`platforms/macos` 与 `platforms/ios` 共用本目录和 `shared/apple/engine/`：

- `scripts/build_evo_sdk.py`：按 `shared/manifests/apple-evo-sources.json` 锁定的 commit 与 SHA256 获取 `librime-evo`、`librime-evo-lua`、`LuaJIT`、`librime-evo-octagram`、万象 EVO 方案、Boost 1.92（仅头文件），以及按 EVO gitlink 锁定的 `leveldb / marisa-trie / yaml-cpp`。
  - 构建模式：`BUILD_SHARED_LIBS=OFF`、`BUILD_STATIC=ON`、`BUILD_MERGED_PLUGINS=ON`、`ENABLE_EXTERNAL_PLUGINS=OFF`、`RIME_PLUGINS="lua octagram"`。
  - Lua 插件补丁：用精确字符串锚点（出现次数必须为 1，上游改动会立即报错而非静默打错）改写 `LuaJIT.cmake` 与 `BuildLuaJIT.cmake.in`，iOS 使用 `TARGET_SYS=iOS`、iPhoneOS/模拟器 sysroot 与目标编译器 wrapper；两端均编译宏 + 运行时双重关闭 LuaJIT JIT。
  - 产物合并：纯 Python 解析 `.a` 归档格式（支持 BSD `#1/` 长名与重复成员名，按序号重命名，不会因同名 `.o` 覆盖而丢对象），合并成单库 `libWanxiangRime.a`，再用 `clang++ -all_load -dynamiclib` 做逐架构链接探针验证无缺失符号。
  - iOS 通过 `--make-xcframework DEVICE_SDK SIM_SDK` 合成 `WanxiangRime.xcframework`。
- `scripts/stage_scheme.py`：复用 `shared/tools/bundle-wanxiang-scheme.py` 的白名单与必填文件校验（`allowed()`、`REQUIRED`、`validate_zip`），输出 `rime-data/` 与 `rime-scheme-manifest.json`，不含模型和用户状态。
- `scripts/make_icon.py`：纯标准库生成确定性的品牌占位 PNG（无 alpha 通道，可直接通过 App Store 图标检查）；macOS 脚本用 `sips` + `iconutil` 转 `.icns`，iOS 用单尺寸 1024 图标资产目录。
- `scripts/test_apple_build.py`：无需 macOS/Xcode 即可运行的离线测试（锁文件、tar 安全、补丁锚点、`.a` 解析、方案校验、两端 XcodeGen spec 与 Info.plist 一致性、Shell `bash -n` 语法）。

运行离线测试：

```bash
python3 platforms/apple/scripts/test_apple_build.py
```

更新锁版本时注意：`core/lua/luajit/octagram` 四者与 `dependencies` 中的 gitlink commit 必须配套。当前锁与 Linux `build-common.sh` 保持一致，任何升级都需在 Linux CI 与 macOS/iOS CI 同时通过后再更新。
