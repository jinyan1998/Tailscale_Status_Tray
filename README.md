# Tailscale Status Tray / Tailscale 状态托盘

[English](#english) | [中文](#中文说明)

---

## English

### Overview

`Tailscale Status Tray` is a lightweight Windows desktop utility for monitoring your Tailscale network.

It is built with `PowerShell + WPF`, lives in the system tray, and provides a compact dashboard for peer status, latency, direct/relay routing, DERP reachability, and Taildrop file sending by dragging files onto a device row.

This project is not intended to replace the official Tailscale client. It is meant to be a small, convenient network visibility panel for day-to-day use.

### Features

- Resident system tray app
- Hide to tray instead of exiting when the window is closed
- Peer list for the current tailnet
- Online / active status
- Peer latency display
- Route type display: `Direct` or `Relay`
- Relay / DERP label display
- Relay reachability and latency table
- Automatic refresh on startup plus manual refresh
- Multi-stage refresh flow to keep the UI responsive
- Drag files onto a peer row to send them using Taildrop
- Headless modes for debugging and snapshot collection

### UI Layout

The UI is split into three main areas:

1. Top summary panel  
   Shows tailnet, self device, backend state, self relay, reachable relays, online peer count, and updated time.

2. Middle status cards  
   Shows peer refresh progress and relay refresh state.

3. Two main tables  
   - `Peers`: devices, latency, route, system, IP, and current path  
   - `Relays`: relay availability, latency, region, and nearest relay marker

### Drag-and-Drop File Sending

Drag files to the top edge of the screen to trigger the quick send panel. The panel appears at the top center. Move the mouse to the panel and hover over an online device to select it, then release to send.

- Drag files across the top edge of the screen
- A panel pops up at the top center showing online devices
- Hover over a device to select it as the target
- Release the mouse to send via Taildrop

```powershell
tailscale file cp <files...> <target>:
```

Notes:

- The drop zone is a thin strip along the top edge, with 1/5 margin on each side
- The target device must be online
- Taildrop must be enabled for your tailnet
- The target must be recognized by the Tailscale CLI
- Only one file transfer is allowed at a time
- The panel closes 0.5 seconds after the mouse leaves it

### Run

Double-click:

```bat
Start-TailscaleTray.bat
```

Or run from PowerShell:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -STA -File .\TailscaleTray.ps1
```

### Headless Modes

Run one full refresh:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\TailscaleTray.ps1 -HeadlessRefreshOnce
```

Base snapshot only, without peer ping and relay netcheck:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\TailscaleTray.ps1 -HeadlessBaseSnapshot
```

Faster base snapshot:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\TailscaleTray.ps1 -HeadlessFastSnapshot
```

Relay-only snapshot:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\TailscaleTray.ps1 -HeadlessRelaySnapshot
```

### How It Works

This project relies on the Tailscale CLI:

- `tailscale status --json` for peer and self status
- `tailscale status` for display-name mapping
- `tailscale ping --verbose` for peer latency and route details
- `tailscale netcheck` for relay availability and DERP latency
- `tailscale file cp` for Taildrop file sending

The refresh flow is:

1. Fetch a base snapshot
2. Run concurrent peer ping updates
3. Refresh relay / netcheck data separately
4. Update the UI

This keeps the dashboard responsive while still showing detailed network information.

### Project Structure

```text
.
├─ assets/
│  ├─ tailscale-ping.ico
│  └─ tailscale-ping.png
├─ lib/
│  ├─ Tailscale.Core.ps1
│  └─ Tailscale.UI.ps1
├─ README.md
├─ Start-TailscaleTray.bat
├─ Start-TailscaleTray.vbs
├─ TailscaleTray.ps1
├─ TailscaleTrayLauncher.cs
└─ TailscaleStatus.exe
```

Key files:

- `TailscaleTray.ps1`: entry point
- `lib/Tailscale.Core.ps1`: data collection, parsing, snapshot assembly
- `lib/Tailscale.UI.ps1`: WPF UI, tray integration, refresh state machine, drag-and-drop sending
- `TailscaleTrayLauncher.cs`: silent C# launcher for the PowerShell script

### Requirements

- Windows
- Tailscale installed and logged in
- `tailscale` available in `PATH`
- PowerShell 5.1 or later
- Taildrop enabled if you want file sending


---

## 中文说明

### 项目简介

`Tailscale Status Tray` 是一个运行在 Windows 上的轻量级 Tailscale 桌面工具。

它基于 `PowerShell + WPF` 构建，常驻系统托盘，点击后可以查看当前 Tailnet 中各个设备的状态、延迟、直连/中继路径、DERP 中继可达性，并支持通过拖放文件到设备行直接使用 Taildrop 发送文件。

这个项目的目标不是替代官方客户端，而是提供一个更适合日常观察网络状态的小面板。

### 主要功能

- 系统托盘常驻，关闭窗口时默认隐藏到托盘
- 展示当前 Tailnet 中的设备列表
- 展示设备是否在线、是否活跃
- 展示节点延迟
- 展示当前路径是 `Direct` 还是 `Relay`
- 展示设备当前使用的中继节点
- 展示 DERP / relay 可达性与延迟
- 启动后自动刷新，也支持手动刷新
- 采用分阶段刷新，避免界面长时间卡住
- 支持将文件拖放到设备行，调用 `tailscale file cp` 发送文件
- 提供 headless 模式，便于脚本调试和数据采样

### 界面说明

界面主要分为三部分：

1. 顶部摘要区  
   展示当前 Tailnet、自身设备、后端状态、自身 relay、可达 relay、在线设备数和更新时间。

2. 中部状态卡  
   左侧显示 `Peers refreshed/active/all`，右侧显示 relay 刷新状态。

3. 下方两个主表格  
   - `Peers`：设备列表、延迟、路径、系统、IP 等信息  
   - `Relays`：DERP / relay 状态、延迟、区域、是否最近节点

### 文件拖放发送

将文件拖到屏幕顶部边缘即可触发快速发送面板。面板会出现在屏幕顶部居中位置，将鼠标移到面板上悬停在在线设备上即可选中目标，松开鼠标即可发送。

- 将文件拖到屏幕顶部边缘
- 面板会出现在屏幕顶部居中位置，显示在线设备列表
- 将鼠标移到面板上，悬停在某个设备上即可选中为目标
- 松开鼠标即可通过 Taildrop 发送

```powershell
tailscale file cp <files...> <target>:
```

注意事项：

- 热区位于屏幕顶部边缘，左右各留 1/5 边距
- 目标设备必须在线
- Taildrop 必须在你的 Tailnet 中启用
- 只能发送到当前 CLI 可识别的 Taildrop 目标
- 同一时间只允许一个发送任务
- 鼠标移出面板后 0.5 秒自动关闭

### 运行方式

双击：

```bat
Start-TailscaleTray.bat
```

或命令行启动：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -STA -File .\TailscaleTray.ps1
```

### Headless 模式

完整刷新一次：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\TailscaleTray.ps1 -HeadlessRefreshOnce
```

只获取基础快照，不做 peer ping 和 relay netcheck：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\TailscaleTray.ps1 -HeadlessBaseSnapshot
```

更快的基础快照：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\TailscaleTray.ps1 -HeadlessFastSnapshot
```

只获取 relay / netcheck 相关信息：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\TailscaleTray.ps1 -HeadlessRelaySnapshot
```

### 工作原理

本项目主要依赖 Tailscale CLI：

- `tailscale status --json`：获取设备、自身节点、tailnet 状态
- `tailscale status`：补充显示名映射
- `tailscale ping --verbose`：获取 peer 延迟和路由路径
- `tailscale netcheck`：获取 relay 可达性和 DERP 延迟
- `tailscale file cp`：发送 Taildrop 文件

刷新流程大致如下：

1. 先拉取基础快照
2. 并发补充在线设备的 ping 信息
3. 单独刷新 relay / netcheck
4. 更新界面

这种方式可以兼顾信息完整度和界面响应速度。

### 项目结构

```text
.
├─ assets/
│  ├─ tailscale-ping.ico
│  └─ tailscale-ping.png
├─ lib/
│  ├─ Tailscale.Core.ps1
│  └─ Tailscale.UI.ps1
├─ README.md
├─ Start-TailscaleTray.bat
├─ Start-TailscaleTray.vbs
├─ TailscaleTray.ps1
├─ TailscaleTrayLauncher.cs
└─ TailscaleStatus.exe
```

核心文件说明：

- `TailscaleTray.ps1`：程序入口
- `lib/Tailscale.Core.ps1`：数据采集、解析、快照构建
- `lib/Tailscale.UI.ps1`：WPF 界面、托盘、刷新状态机、拖放发送
- `TailscaleTrayLauncher.cs`：静默启动 PowerShell 脚本的 C# 壳

### 环境要求

- Windows
- 已安装并登录 Tailscale
- `tailscale` 命令可用
- PowerShell 5.1 或更高版本
- 若要发送文件，需要启用 Taildrop
