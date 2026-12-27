# 万象拼音跨平台前端

- Android 工程入口及原有维护约定：[platforms/android/AGENTS.md](platforms/android/AGENTS.md)。运行 Android 构建和测试时以该目录为工作目录。
- Windows 工程保持小狼毫上游结构，来源见 shared/manifests/windows-upstream.json；不要在迁移阶段批量改名。
- 平台专属代码及依赖保留在对应平台内；跨平台构建来源、发布清单和品牌资源放在 shared/。
- 保持 dev / wanxiang 的现有发布约定。迁移分支未通过验证不得合入、发布或覆盖用户数据。
- Android 与 Windows 的原始许可证、版权声明及第三方许可证分别保留。
- macOS（[platforms/macos](platforms/macos/)）与 iOS（[platforms/ios](platforms/ios/)）前端采用 Objective-C/Objective-C++，原创代码使用 BSD-3-Clause（避免 App Store 的 GPL 静态链接合规风险），各自用户数据目录独立。
- Apple 两端共享 [platforms/apple/scripts](platforms/apple/scripts/) 的静态合并 EVO 内核构建脚本（Lua+Octagram 合并、关闭 LuaJIT JIT、LuaJIT iOS 交叉编译补丁）与 [shared/apple/engine](shared/apple/engine/) 的纯 Foundation 引擎/模型下载桥。修改共享脚本后必须跑 `python3 platforms/apple/scripts/test_apple_build.py` 离线测试，并在 macOS Runner CI 上验证后才可合入。
- iOS 键盘扩展内严禁调用部署/词库编译（Jetsam 内存风险），只允许宿主 App 部署并写 `.wanxiang-deployed` 标记，键盘只读共享结果。
