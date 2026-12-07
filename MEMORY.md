# MEMORY

- 双设备蓝牙耳机的音源切换可能不改变 Mac 上的设备列表或默认输出，因此不能仅靠“新增设备”检测；CoreAudio 的设备可用性与 I/O 运行状态只能作为本机侧线索，不能等同于耳机在另一台主机上的播放状态。扩展检测前需实测切换期间的属性事件及其与 AVRCP Play、Music 启动的先后顺序，避免把 Music 自己启动音频引起的状态变化误判为切换（2026-12-07 评估，依据用户提供的双设备场景、CoreAudio SDK 属性定义及本次 AVRCP 日志；通用可行性判断，尚未经切换复现实测）。
- `--block-music bluetooth` 仅按蓝牙音频设备新增后的时间窗口判断，不识别 Music 启动来源；窗口外的蓝牙播放指令仍可能由 `bluetoothd` 经 `mediaremoted` 拉起 Music。排查时应对照连接日志、Music 进程启动时间与系统日志中的 `SenderBundleIdentifier` / `MRDLaunchApplicationWithReason`，不能将该模式视为持续阻止蓝牙触发启动（2026-12-07 核实，依据 `Sources/main.swift` 与本次系统日志；不保留个人设备及运行信息）。
- 阻止蓝牙连接自动拉起 `Music.app` 时，优先采用“蓝牙连接窗口模式”（`--block-music bluetooth`，默认 10 秒窗口，经 `CoreAudio` 的 `kAudioHardwarePropertyDevices` 检测新蓝牙音频设备接入后通过 `NSWorkspace` 终止 `com.apple.Music`），不引入 `IOBluetooth` 以避免 macOS 蓝牙权限弹窗，平时手动打开 Music 不受影响，同时保留 `always`（等效 noTunes）与 `off` 选项（2026-12-06 核实，依据用户决策与 `Sources/main.swift`）。
- 音频输出防劫持仅拦截名称匹配 `--block` 关键词（默认 `"DJI Mic Mini"`）的设备，不影响普通蓝牙耳机正常连接，并按 `--fallback` 指定设备 → 劫持前的有效输出设备 → Mac 内建扬声器的顺序恢复默认输出和提示音输出（2026-12-06 核实，依据 `Sources/main.swift`、`README.md`）。
- 构建与部署使用 `make build`（`swiftc -O`）生成 `.build/release/bt-mic-guard`，`make install-agent` 安装到 `~/.local/bin/bt-mic-guard` 并以 `launchd/com.herald.bt-mic-guard.plist` 注册后台服务 `com.herald.bt-mic-guard`，运行日志写入 `~/Library/Logs/bt-mic-guard.log`（2026-12-06 核实，依据 `Makefile`、`launchd/com.herald.bt-mic-guard.plist`）。
- `bt-mic-guard` 是面向 macOS 13+ 的零第三方依赖原生 Swift 常驻工具，单文件源码位于 `Sources/main.swift`，仅链接系统框架 `AppKit`、`CoreAudio`、`Foundation`，通过 `RunLoop.main.run()` 事件驱动运行（2026-12-06 核实，依据 `Package.swift`、`Makefile`、`Sources/main.swift`）。
