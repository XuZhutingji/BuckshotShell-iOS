# BuckshotShell — S0 外置 PCK 小样

目标：验证 Godot iOS 壳能加载 Documents（`user://`）里的外置 `game.pck`。
这是 Buckdroid 式转换器的第 0 关。**不含任何原版游戏文件/素材**，测试包是自制场景。
序和朋友之后各自用自己的 Steam 正版文件转换，壳本身可以分享、游戏不能。

## 结构
- `shell/` Godot 4.3 壳工程：启动检查 `user://game.pck`，有则 `load_resource_pack` 并切入口场景；没有显示中文导入说明（956×440 横屏、左右 62/底部 20 安全区）。含 `steam_stub.gd`（Steam 替身占位）、`touch_overlay.gd`（触控覆盖层占位），都只是设计占位，未实现联机。
- `test-pck/` 自制最小测试工程，导出 `build/test.pck`（大字、按钮计数、日志、写 `user://s0_test_log.txt`）。
- `tools/build-test-pck.sh` 导出 test.pck；`tools/selfcheck.sh` 全自检（见 `S0-SELFCHECK.md`）。
- `shell/export_presets.cfg` iOS 预设：arm64、最低 iOS 17.0、横屏、Bundle ID `com.xu.buckshotshell`、`user_data/accessible_from_files_app=true` + `accessible_from_itunes_sharing=true`（对应 Info.plist 的 `LSSupportsOpeningDocumentsInPlace` / `UIFileSharingEnabled`，让 Documents 在文件 App 与访达/iTunes 文件共享里可见）。
- `codemagic.yaml` 云端 Mac 出未签名 IPA（手动触发，未实跑验证）。

## 把 test.pck 放进手机 Documents（S0 真机验法）
1. 云构建出 `BuckshotShell.ipa`，用自己 Apple ID 自签安装（免费签名约 7 天过期）。
2. 把 `build/test.pck` 改名为 `game.pck`。
3. iPhone「文件」App → 我的 iPhone → BuckshotShell 文件夹，放入 `game.pck`；或电脑访达（Mac）/ iTunes（Windows）文件共享 → BuckshotShell，拖入。
4. 完全退出 App 再打开，应直接进入「外置 PCK 加载成功！」测试场景，按钮可计数。
   注意：Godot iOS 的 `user://` 是否正好落在可见 Documents、文件 App 里文件夹名是否显示为 BuckshotShell，S0 真机首跑时核对；若落在 Application Support，需在 S1 前改壳的查找路径或加导入器。

## 下一步
- **S1 纹理转换**：桌面 S3TC/BPTC → iOS ETC2/ASTC 小样，17 Pro Max 横屏显示与内存实测；同时确认 `user://` 与 Documents 对应关系。
- **S2 Steam 替身 + WebRTC 预置**：壳启动、挂包之前用 `Engine.register_singleton("Steam", ...)` 注册替身（成就/云存档空转，lobby/P2P 走自有信令）；WebRTC 原生库（webrtc-native iOS 构建）必须预置进 IPA，iOS 不许运行时加载用户导入的原生代码；信令服务器 + STUN，穿不透时 TURN 中继（房间码联机）。触控覆盖层在此阶段真做。
- **S3 用序自己正版 exe**：前置条件——序和朋友各自 Steam 买正版并提供自己那份文件（版本号、哈希先记录）；转换器提取内嵌 PCK、转纹理、切 Mobile 渲染、注入触控与安全区；先单人冒烟（启动、打完一轮、道具、结算、存档），再联机。原版工程的 project settings/autoload 不会被 `load_resource_pack` 自动应用，入口与单例要在壳侧补齐，这是 S3 的主要工作量之一。
- 全程自签自用，上不了 App Store；每个朋友都要自签、7 天重签、版本一致。
