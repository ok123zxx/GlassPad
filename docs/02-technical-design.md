# 02 - 技术架构与详细设计文档

本文档详细说明 **GlassPad** 的底层 USB HID 协议解析、`ILITEK 2511` 多指模式唤醒机制、独占设备隔离、线程模型、多指手势状态机以及 macOS 27 原生手势对接方案。

---

## 一、目标硬件 USB HID 协议分析（ILITEK 2511）

通过 `ioreg -n ILITEK-TP -r -l -w0` 提取到的真实设备元数据如下：

- **Product**: `ILITEK-TP`
- **Vendor ID / Product ID**: `0x222a` / `0x0001`
- **Primary Usage Page / Usage**: `0x0d` (Digitizers) / `0x04` (Touch Screen)
- **MaxInputReportSize**: `64` bytes
- **HID Report Descriptor 长度**: `850` bytes

### 1.1 完整 Report ID 结构解析

对 850 字节原始 HID 描述符做位级解析后，共包含 5 个 Report ID：

| Report ID | 方向 | 负载长度（不含 RID） | Usage Page : Usage | 用途说明 |
|---|---|---:|---|---|
| **`0x04`** | Input | **63 B**（含 RID 共 64 B） | `0x0d:0x04` (Touch Screen) | **10 点原始多指触控报告**（主力数据流，实测 152 Hz） |
| **`0x05`** | Input | **5 B**（含 RID 共 6 B） | `0x01:0x02` (Mouse) | **单指绝对坐标鼠标兼容模式**（通电默认状态） |
| **`0x02`** | Feature | **1 B** | `0x0d:0x55` (Contact Count Max) | 查询硬件最大支持触点数（返回 `10`） |
| **`0x06`** | Feature | **256 B** | `0xff00:0xc5` (Vendor Cert / THQA) | **Windows 8+ 多指认证状态块**（唤醒 `0x04` 模式的核心握手） |
| **`0x03`** | Input / Output | **63 B** | `0xff00:0x01` (Vendor) | 奕力厂商调试/配置命令通道 |

### 1.2 Report ID `0x04` 字节布局（63 字节负载）

`ILITEK 2511` 在**单个 64 字节 USB 中断包**内一次性打包全部 10 个触点，无需处理 Hybrid 多包分片：

| 字节偏移（去 RID 后） | 长度 | 字段定义 | 解析公式 |
|---|---:|---|---|
| `0 .. 49` | `10 × 5 B` | 10 个 Finger Collection（`s = 0..9`） | 每槽 5 字节，见下表 |
| `50 .. 53` | `4 B` | `Scan Time` (`0x0d:0x56`) | `UInt32` 小端序 |
| `54` | `1 B` | `Contact Count` (`0x0d:0x54`) | `UInt8`（`0..10`） |
| `55 .. 62` | `8 B` | 常量填充（Padding） | 忽略 |

单个 Finger 槽位（5 字节，偏移 `base = slot * 5`）：
- `byte[base + 0]`:
  - `bits 0..5` (`& 0x3F`): **Contact Identifier** (`0..63`)
  - `bit 6` (`(b >> 6) & 1`): **Tip Switch**（`1` = 手指接触，`0` = 抬起/无效）
  - `bit 7`: Padding
- `byte[base + 1..2]`: **X 坐标**（`UInt16` 小端序，Logical `0..16384`）
- `byte[base + 3..4]`: **Y 坐标**（`UInt16` 小端序，Logical `0..16384`）

### 1.3 Windows 多指认证握手协议（核心突破）

`ILITEK 2511` 等 Windows 认证触控板在 USB 上电枚举后，为兼容不支持多指的 BIOS/旧系统，**默认停留在 `Report ID 0x05`（单指鼠标模式）**。Windows 8/10/11 驱动在枚举时会自动读取 `0x02` 与 `0x06` 两个 Feature Report，固件据此确认主机具备多点触控能力并立刻切换至 `Report ID 0x04`；而 **macOS 从不发送该握手**。

`HIDController.enableMultiTouchModeOnHIDThread(_:)` 在打开设备后自动执行三步唤醒：
1. 若描述符存在标准 `Device Mode`（`0x0d:0x52`），写入 `2`（Multi-Input）。
2. 调用 `IOHIDDeviceGetReport(dev, kIOHIDReportTypeFeature, 0x02, buf, &len)`（`len = 2`），读取最大触点数。
3. 调用 `IOHIDDeviceGetReport(dev, kIOHIDReportTypeFeature, 0x06, buf, &len)`（`len = 257`，失败回退 `256`，超时自动重试最多 6 次），读取 256 字节 THQA 认证块。

实测握手完成后立即返回 `0x02=OK(max=10) · 0x06=OK(257B) ✅`，设备 100% 切换为 **152 Hz 纯 `0x04` 十点多指流**。

---

## 二、独占接管（Seize）与线程架构

### 2.1 独占接管的关键陷阱（macOS DriverKit）

在现代 macOS（含 macOS 27.2.1）上，`ILITEK-TP` 由 DriverKit 驱动 `AppleUserUSBHostHIDDevice` + `AppleUserHIDEventDriver` 托管。实测发现：
- 如果先调用 `IOHIDManagerOpen(mgr, kIOHIDOptionsTypeNone)`（共享模式），再对 `IOHIDDevice` 调用 `IOHIDDeviceOpen(dev, kIOHIDOptionsTypeSeizeDevice)`，系统会保留共享句柄，导致 `AppleUserHIDEventDriver` 依然持续向 WindowServer 注入 `kIOHIDEventTypeDigitizer (11)` 原生事件，表现为**手指按住时鼠标指针与系统滚动条剧烈闪烁**。
- **正确做法**：仅使用 `IOHIDManager` 做设备匹配与热插拔监听（`IOHIDManagerScheduleWithRunLoop` + `IOHIDManagerCopyDevices`），**绝不调用 `IOHIDManagerOpen(..., None)`**，直接对匹配到的 `IOHIDDevice` 执行 `IOHIDDeviceOpen(dev, kIOHIDOptionsTypeSeizeDevice)`。实测 `AppleUserHIDEventDriver` 的 `EnqueueEventCount` 完全冻结，零事件泄漏。

### 2.2 双线程零阻塞管线

```mermaid
sequenceDiagram
    participant USB as ILITEK-TP (152Hz)
    participant HID as HID 独立高优线程 (CFRunLoop)
    participant ENG as TrackpadEngine (同步直通)
    participant ASQ as asyncQueue (惯性/点击抬起)
    participant UI as MainActor (SwiftUI 30fps)

    USB->>HID: InputReport 0x04 (每 6.5ms)
    HID->>HID: 解析10点 + 旋转/翻转 + 录制日志
    HID->>ENG: process(frame, settings)
    ENG->>ASQ: 35ms 定时 MouseUp / 60Hz 滚动惯性
    HID->>HID: NSLock 写入 TelemetrySnapshot
    UI->>HID: 30fps 轮询读取 snapshot() 渲染画布
```

- **亚毫秒输入路径**：`IOHIDDevice` 回调、手势状态机和 `CGEvent` 派发全部在独立的 `.userInteractive` QoS `CFRunLoop` 线程上完成，SwiftUI 界面重绘完全不会拖慢指针响应。
- **安全退出与释放**：窗口关闭时仅隐藏至菜单栏保持后台运行；执行 `⌘Q` 或菜单栏退出时，在 `applicationWillTerminate` 同步执行 `engine.reset()`（释放任何按住的左键、结束滚动/缩放/切桌面相位）并 `IOHIDDeviceClose(..., Seize)`，将硬件干净归还给系统。

---

## 三、核心算法与多指手势状态机

### 3.1 物理等比坐标变换

`ILITEK 2511` 的 X 与 Y 逻辑最大值均为 `16384`，但 8.4 寸 4:3 玻璃的物理有效尺寸约为 `171 × 128 mm`。若直接用归一化坐标增量移动鼠标，横纵比例会出现 4:3 畸变（画圆变椭圆）。

GlassPad 先对 `(rawX, rawY)` 应用用户配置的旋转（`0°/90°/180°/270°`）与水平/垂直翻转得到 `(nx, ny) ∈ [0, 1]^2`，再乘以旋转后的物理毫米尺寸 `(effectiveWidthMM, effectiveHeightMM)`，所有距离、速度、阈值与加速度均在**真实物理毫米（mm）空间**中统一计算，实现横竖 1:1 等比操控。

### 3.2 状态机总览

```mermaid
stateDiagram-v2
    [*] --> idle
    idle --> singlePending: 1指落下
    singlePending --> singleMoving: 位移>3.5mm 或 >210ms
    singlePending --> dragging_doubleTap: 双击间隔内按住移动>1.4mm
    singlePending --> idle: 快速抬起 -> 左键点击(35ms)
    singleMoving --> idle: 抬起

    idle --> twoPending: 2指同时落下
    singlePending --> twoPending: 85ms内第2指落下
    twoPending --> twoScrolling: 质心移动>1.1mm
    twoPending --> twoPinching: 间距变化>4.5mm
    twoPending --> idle: 20~250ms抬起 & 峰值=2 -> 右键点击
    twoScrolling --> idle: 抬起 -> 惯性滚动(60Hz)
    twoPinching --> idle: 抬起 -> Magnify Ended

    twoPending --> threePending: 第3指落下
    threePending --> dragging_threeFinger: 三指拖移模式(>35ms)
    threePending --> threeSpaceSwiping: 水平位移>=5mm (DockSwipe)
    threePending --> threeSwiped: 垂直位移>=8.5mm (CoreDock)
    threePending --> fourPending: 第4指落下(无缝继承位移)
    dragging_threeFinger --> fourPending: 110ms内第4指落下(取消拖移无缝转交)

    fourPending --> threeSpaceSwiping: 水平位移>=5mm (DockSwipe)
    fourPending --> fourSwiped: 垂直位移>=8.5mm (CoreDock)
    threeSpaceSwiping --> threeSwiped: 剩<=1指 -> 提交或回弹
    threeSwiped --> idle: 全部抬起(0指)
    fourSwiped --> idle: 全部抬起(0指)
```

### 3.3 关键手势与手感设计

1. **单指精准指针与防抖**：
   - **0.55 mm 起步响应**：消除慢速微调的黏滞死区；同时保留 `< 3.5 mm` 且 `< 220 ms` 的轻点识别。
   - **35 ms 真实点击保持**：通过 `asyncQueue` 延迟 35 ms 发送 `MouseUp`（若期间有新点击/拖拽则立即 flush），解决 macOS AppKit 约 10% 概率忽略 0 ms 同时间戳合成点击的问题。
   - **自适应 EMA 低通滤波 + 异常跳点熔断**：单帧位移 `> maxJumpMM`（默认 28 mm）直接丢弃；`< 0.035 mm` 静置微噪声忽略；慢速时高平滑、高速时 `alpha -> 0.98` 零延迟；输出端位移 `< 0.35 pt` 不发送事件，杜绝 152 Hz 空事件闪烁。
   - **多屏非矩形边界贴边**：每次移动实时检查 `CGGetActiveDisplayList` 与 `CGDisplayBounds`，跨 4K 主屏与 16 寸副屏时若落入非重叠死角，自动投影到最近显示器的边缘平滑滑行，不卡角。
2. **双指零误触右键**：
   - 追踪整个触摸周期的 `peakFingersInTouch` 与 `allowTwoFingerTapInTouch`。
   - 仅当 `peakFingersInTouch == 2`、从 `.idle`（或 `< 85 ms` 静止单指）起手、持续 `20~250 ms`（≥3 帧）且位移 `< 5 mm` 时才触发右键；任何三/四指抬手降指（`3→2→0`）绝对禁止触发右键。
3. **双指原生连续滚动与原生缩放**：
   - 滚动事件注入 `scrollWheelEventIsContinuous = 1` 与完整 `CGScrollPhase`（`Began=1` / `Changed=2` / `Ended=4`）以及 60 Hz 指数衰减惯性（`CGMomentumScrollPhase`: `Begin=1` / `Continue=2` / `End=3`），实现系统级滚动条平滑隐现与页面边缘弹性回弹；静止微抖 `< 0.075 mm` 过滤。
   - 双指缩放默认派发 macOS 原生手势事件（`CGEventType = 29`、`field 113/114/116/118` 放大倍率、`field 132` 手势阶段），实现图片/网页无级跟手缩放。
4. **三指 / 四指按指 ID 增量续算（解决快滑提前抬指）**：
   - 实测抓包发现快速三/四指滑动时，外侧手指常在中途提前抬起（`3→2→1` 或 `4→3→2→1`）。若直接用质心相减，掉指瞬间质心会剧烈跳变。
   - GlassPad 通过 `averageTrackedDeltaMM` 仅对**相邻两帧都存在的同 ID 手指**求平均位移增量并累加到 `(accDXMM, accDYMM)`，实现掉指零跳变、全行程无缝续算。
5. **macOS 27 原生 1:1 跟手切桌面（`DockSwipe`）与状态感知 `CoreDock`**：
   - 三/四指水平位移达到 5 mm 后，动态加载 `IOKit` 的 `IOHIDEventCreate`（`type = 23` DockSwipe、`Motion = 1` 水平、`Flavor = 3`）与 `SkyLight` 的 `SLEventSetIOHIDEvent`，以 `CGEventType = 30` 派发至 `.cgSessionEventTap`，按 152 Hz 实时推送 `progress ∈ [-1, 1]`，松手时按速度与进度决策提交（`Phase = 4`）或弹性回弹（`Phase = 8`）。
   - 垂直调度中心 / 应用窗口 / 显示桌面采用 `ApplicationServices` 的 `CoreDockSendNotification`（`com.apple.expose.awake` / `com.apple.expose.front.awake` / `com.apple.showdesktop.awake`），内置 `DockOverlayState` 状态机，确保在调度中心内下滑平滑退出调度中心而不与显示桌面冲突。

---

## 四、模块与代码结构

| 文件 | 职责 |
|---|---|
| [Sources/GlassPadApp.swift](../Sources/GlassPadApp.swift) | App 入口、`NSStatusItem` 菜单栏常驻、标准快捷键菜单（`⌘Q`/`⌘W`/`⌘H`）与安全退出清理 |
| [Sources/Models.swift](../Sources/Models.swift) | 模式枚举、向后兼容 `Codable` 的 `TrackpadSettings`、坐标旋转/翻转变换、`TelemetrySnapshot` |
| [Sources/Permissions.swift](../Sources/Permissions.swift) | 输入监控（`IOHIDCheckAccess` / `CGPreflightListenEventAccess`）与辅助功能（`AXIsProcessTrusted`）检测与设置跳转 |
| [Sources/HIDController.swift](../Sources/HIDController.swift) | 独立高优 HID 线程、`ILITEK-TP` 独占打开、Windows `0x02`/`0x06` 多指握手、Hz 计算、8 秒静置幽灵检测与 15 秒原始日志录制 |
| [Sources/TrackpadEngine.swift](../Sources/TrackpadEngine.swift) | `DockSwipeDriver` + `CoreDock` + 全套 1–4 指状态机、滤波、多屏指针、35 ms 定时点击与 60 Hz 滚动惯性 |
| [Sources/ContentView.swift](../Sources/ContentView.swift) | SwiftUI 双栏界面：实时 10 指画布与轨迹、4 项关键指标卡、原始帧终端预览与完整手感调校面板 |
| [tools/replay_test.swift](../tools/replay_test.swift) | 离线日志回放回归测试工具（`dryRun: true` 零副作用复现真实手指数据） |
| [build.sh](../build.sh) | `swiftc` 编译、打包 `.app`、自动检测钥匙串代码签名证书并安装至 `/Applications` |
