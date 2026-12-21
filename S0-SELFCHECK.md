# S0 自检（2026-12-20，Godot 4.3.stable headless，Linux 本机真跑）

原则同 SELFCHECK.md：有证据才打勾，没跑过标未验证。

## 已验证（证据在 logs/）
- [x] Godot 4.3 headless 可用：`4.3.stable.official.77dcf97d8`
- [x] 自制测试工程导出 PCK 成功：`build/test.pck` 7.5K，
      sha256 `95adbe75e653dfc95f84d7aed63c59de8d9385c0f839cee3f913ac9c9d5aac09`
      （`logs/export-test-pck.log`，savepack 正常结束）
- [x] 无包时壳显示导入说明并正常退出：`S0_IMPORT_HELP_SHOWN` / `S0_NO_PCK_UI_READY`
      （`logs/run-no-pck.log`）
- [x] 有包时挂载成功并切到包内场景：`S0_LOAD_RESOURCE_PACK ... ok=true`、
      `S0_ENTRY_SCENE res://s0_test/test_main.tscn`、`S0_TEST_SCENE_READY`
      （`logs/run-with-pck.log`）
- [x] 包内交互逻辑：按钮处理函数连跑 3 次 `S0_BUTTON_COUNT=3`，且写了
      `user://s0_test_log.txt`（内容已核对）
- [x] 默认路径 `user://game.pck`（不带 --pck 参数）同样加载成功
      （`logs/run-default-user-pck.log`）
- [x] 全程零 ERROR（修掉一处 change_scene 时序报错后重跑，`logs/selfcheck-full.log`）
- [x] 一键复跑：`GODOT=<godot路径> bash tools/selfcheck.sh` → `S0_SELFCHECK_PASS`

## 未验证（不许当已完成）
- [ ] iOS 真机：壳 IPA 未出包、未自签、未装 17 Pro Max；触控、灵动岛、安全区实际遮挡未验
- [ ] Codemagic 云构建未触发（按任务要求不触发、不花钱）；Godot iOS 导出、Xcode scheme 名、
      未签名打包在 Mac 上是否一次通过，未验
- [ ] iOS 上 `user://` 是否落在文件 App 可见的 Documents、文件夹显示名，未验；
      `accessible_from_files_app/itunes_sharing` 两个开关已按 Godot 4.3 文档写入预设，
      但生成的 Info.plist 未实际检查
- [ ] 横屏锁定（orientation=4 sensor landscape）在 iOS 上的实际行为未验
- [ ] Steam 替身、触控覆盖层、WebRTC 联机：只有占位与设计说明，未实现
- [ ] 原版 4.1.1 PCK 在 4.3 运行时上的兼容性：S0 用的是自制 4.3 包，未验（S3 才碰正版文件）
