# bt-mic-guard

> **仅面向 macOS 系统**（支持 macOS 13 Ventura 及以上版本，兼容 Apple Silicon 与 Intel 芯片）。

一个零第三方依赖的轻量级 macOS 原生 Swift 守护工具，用于防止**蓝牙麦克风**直连 Mac 时自动劫持系统音频输出，同时不影响普通蓝牙耳机的正常使用。

---

## 背景与解决的问题

当无线麦克风（例如 **DJI Mic Mini**）不通过接收器、直接通过蓝牙配对连接 Mac 时，由于经典蓝牙协议的限制，macOS 会将其识别为带听筒的“头戴式耳机”（HFP/HSP 协议），并自动将系统的**默认音频输出**和**提示音输出**一并切换到该麦克风上。由于麦克风本身没有扬声器，这会导致 Mac 瞬间“静音”，每次连接都必须手动到系统设置里把输出切回扬声器或耳机。

`bt-mic-guard` 通过 macOS 原生 `CoreAudio` 框架监听音频路由变更事件，在蓝牙麦克风抢占默认输出的瞬间，自动将输出恢复为你原先正在使用的设备（如 MacBook 扬声器、外接显示器或普通蓝牙耳机），同时保留该蓝牙麦克风作为音频输入。

### 核心特性

- **专为 macOS 设计**：基于原生 `CoreAudio`、`AppKit` 与 `Foundation` 框架编写，无任何第三方依赖，无需安装 `switchaudio-osx`、`noTunes` 等额外工具。
- **事件驱动、零轮询**：通过 `AudioObjectAddPropertyListenerBlock` 与 `NSWorkspace` 监听系统事件，平时静默挂起，几乎不占用 CPU 与内存资源。
- **阻止蓝牙连接自动拉起 Music.app**：根据系统日志识别蓝牙 Play 请求拉起 Music 的行为，并以蓝牙连接、路由与 I/O 变化后的 10 秒窗口作为辅助拦截策略，也支持切换为始终拦截（等效 `noTunes`）或关闭。
- **精准白/黑名单机制**：仅拦截名称匹配指定关键词的设备（默认仅拦截 `DJI Mic Mini`），**不会影响其他普通蓝牙耳机的正常连接与输入/输出切换**。
- **智能回退策略**：优先恢复到连接麦克风前正在使用的正常输出设备（例如你当前戴着的蓝牙耳机）；若该设备已断开，则自动回退到 Mac 内建扬声器，或通过 `--fallback` 指定的首选输出设备。
- **支持开机自启**：内置 `launchd`（`LaunchAgent`）配置，安装后在后台无感运行。

---

## 适配设备

### 开箱即用（默认支持）
- **DJI Mic Mini**（蓝牙直连模式，如 `DJI Mic Mini-XXXXXX`）

### 通用扩展（支持任意蓝牙麦克风）
任何在蓝牙直连 macOS 时被识别为“头戴式耳机”并抢占输出的无线麦克风，均可通过 `--block` 参数自定义匹配规则进行拦截，例如：
- DJI Mic 2
- 其他支持蓝牙直连的领夹麦克风 / 会议麦克风

> **关于音质的补充说明**：本工具解决的是蓝牙直连时的**音频输出劫持问题**。若受限于蓝牙 HFP 通话协议导致收音采样率较低（约 16kHz），建议在需要高音质录音时改用麦克风配套的 **USB-C 接收器（RX）** 有线连接 Mac。

---

## 环境要求

- **操作系统**：macOS 13.0 或更高版本
- **编译环境**：已安装 Xcode 或 Xcode Command Line Tools（系统自带 `swiftc`）

如尚未安装命令行编译工具，可先在终端执行：

```bash
xcode-select --install
```

---

## 快速开始

### 1. 克隆并编译

```bash
git clone https://github.com/yuhr123/bt-mic-guard.git
cd bt-mic-guard
make build
```

### 2. 查看当前音频设备与测试运行

```bash
# 查看当前系统识别到的所有音频输入/输出设备
./.build/release/bt-mic-guard --list

# 前台试运行（按 Ctrl+C 退出）
./.build/release/bt-mic-guard
```

此时连接 `DJI Mic Mini`，终端会输出类似日志，表示已自动拦截并恢复输出设备：

```text
2026-11-19T18:30:00Z [bt-mic-guard] [default-output] Output hijacked by "DJI Mic Mini-1F0251" -> restored to "MacBook Pro扬声器"
```

### 3. 安装并开启开机自启（推荐）

```bash
make install-agent
```

执行后会自动完成以下配置：
- 编译并安装可执行文件到 `~/.local/bin/bt-mic-guard`
- 注册并启动后台服务 `~/Library/LaunchAgents/com.herald.bt-mic-guard.plist`
- 运行日志输出至 `~/Library/Logs/bt-mic-guard.log`

---

## 命令行参数

```text
USAGE:
  bt-mic-guard [OPTIONS]

OPTIONS:
  -b, --block <PATTERN>      阻止匹配该关键词的设备成为默认输出（不区分大小写，包含匹配）。
                             可多次传入以同时拦截多个设备（默认："DJI Mic Mini"）。
  -f, --fallback <PATTERN>   指定优先回退的输出设备名称关键词。
      --block-music <MODE>   拦截 Music.app 自动启动策略：bluetooth（默认，蓝牙连接或活动变化后短窗口内拦截）、
                             always（始终拦截，同 noTunes）或 off（关闭）。
      --music-window <SEC>   bluetooth 模式下的拦截窗口时长（秒，默认：10）。
  -l, --list                 列出当前所有音频设备及默认状态并退出。
      --once                 立即检查并修复一次输出设备后退出。
  -h, --help                 显示帮助信息。
```

### 双设备耳机切换检测（实验性）

`bluetooth` 模式除设备新增外，还监听默认输出切入蓝牙设备、蓝牙设备从不可用恢复可用、音频 I/O 从停止恢复运行。这些事件会重新开启 `--music-window` 指定的窗口（默认 10 秒）。服务启动时只记录状态基线，不因已有设备而开启窗口；不会主动关闭启动前已经运行的 Music。

为避免 Music 自己启动音频导致误判，Music 已运行时的 I/O 恢复仅记诊断日志，不开启窗口；每个 Music 进程在第一次收到启动通知时确定是否拦截，后续音频状态变化不改变该决定；明确的蓝牙启动来源日志可在下述短等待期内补充拦截。窗口内手动打开 Music 仍可能被拦截，其他应用恢复耳机音频也可能开启窗口。

这些是 Mac 本机的状态线索，不能直接得知耳机当前在播放另一台设备的声音。双设备切换若没有产生这些状态变化，或仅在 Music 启动后才产生 I/O 变化，仍可能漏拦截。因此还通过系统自带的 `/usr/bin/log stream` 监听 `mediaremoted` 的明确启动请求：目标为 Music、指令为 Play、发送者为 `bluetoothd`。这条证据不依赖耳机重新连接或 I/O 状态变化。

没有状态窗口证据的 Music 启动会等待最多 3 秒接收来源日志；仅将指令时间早于应用启动、且相隔不超过 3 秒的明确请求与新进程关联。稍后的耳机按键不会用于关闭此前已手动打开的 Music。已有 Music 不会因新日志被关闭，日志监听启动前发生的事件也不会回放。

日志只在内存中筛选，不保存设备地址或原始记录。不引入 `IOBluetooth`、私有框架或第三方工具；但日志格式、系统权限及日志投递延迟可能影响识别，不能保证完全覆盖所有 macOS 版本。日志流退出时会提示并在 5 秒后重试，状态窗口仍工作。应用仍可能短暂显示后再退出；本工具在启动后终止进程，不是系统级启动禁令。

查看运行日志：

```bash
tail -f ~/Library/Logs/bt-mic-guard.log
```

`[bluetooth-state]` 记录状态基线、变化、窗口开启原因以及仅诊断的事件；`[bluetooth-launch]` 记录明确的蓝牙启动请求和日志流状态；`[music-guard]` 记录 Music 启动的等待、放行/拦截决定及终止请求结果。可依次在两台设备上播放、暂停、切回 Mac，并对照这些事件的时间。如果始终需要关闭所有新启动的 Music，可使用 `--block-music always`。

本地逻辑验证：`make test`。

### 自定义拦截其他设备

如果除了 `DJI Mic Mini` 外，你还想拦截其他蓝牙麦克风，可以在运行命令或修改 `launchd/com.herald.bt-mic-guard.plist` 中的 `ProgramArguments` 时传入多个 `--block` 参数：

```bash
bt-mic-guard --block "DJI Mic Mini" --block "DJI Mic 2"
```

修改 `launchd/com.herald.bt-mic-guard.plist` 后，重新执行 `make install-agent` 即可生效。

---

## 卸载

停止后台服务并移除已安装的可执行文件与配置：

```bash
make uninstall
```
