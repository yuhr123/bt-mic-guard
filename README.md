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
- **阻止蓝牙连接自动拉起 Music.app**：默认在检测到新蓝牙音频设备连接后的 10 秒窗口内自动拦截并终止被系统误拉起的 Apple Music（不影响平时手动打开 Music），也支持切换为始终拦截（等效 `noTunes`）或关闭。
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
      --block-music <MODE>   拦截 Music.app 自动启动策略：bluetooth（默认，仅蓝牙连接后短窗口内拦截）、
                             always（始终拦截，同 noTunes）或 off（关闭）。
      --music-window <SEC>   bluetooth 模式下的拦截窗口时长（秒，默认：10）。
  -l, --list                 列出当前所有音频设备及默认状态并退出。
      --once                 立即检查并修复一次输出设备后退出。
  -h, --help                 显示帮助信息。
```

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
