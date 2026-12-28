# GlassPad — 85 元 DIY 152Hz Mac 原生多指电容妙控板

**GlassPad** 是一套原生 macOS 驱动与可视化调校工具（纯 Swift + AppKit / SwiftUI / IOKit / CoreGraphics），可以将一块 **¥85.5 的 8.4 英寸 USB 电容触摸玻璃（奕力 `ILITEK 2511`）** 改造成一块**接近苹果原装体验的 152Hz 大号 Mac 妙控板**。

> **项目起源**：最初想给普通显示器贴一块触控膜直连 Mac mini，在调研对比红外触摸框、电容膜和开源驱动后，思路演变为「直接把一块无液晶屏的 8.4 寸 4:3 电容触摸玻璃平放在桌面，通过 USB 独占接管与自研相对定位手势引擎，打造高性价比、超大面积的 Mac 专用妙控板」。

---

## 核心特性

- **Windows 认证多指唤醒握手**：自动读取 `ILITEK 2511` 的 `0x02`（最大触点数）与 `0x06`（`0xff00:0xc5` THQA 认证）HID Feature Report，绕开 macOS 默认锁死在 `0x05` 单指鼠标兼容模式的限制，解锁 **152 Hz 真·10 点原始多指数据（`0x04`）**。
- **真正隔离的内核/DriverKit 独占接管（`Seize`）**：独立高优 HID 线程独占设备，彻底阻断 `AppleUserHIDEventDriver` 向系统泄漏绝对坐标与原生数位板事件，无光标乱跳、无滚动条闪烁。
- **接近 Apple Magic Trackpad 的全套手势**：
  - **单指**：0.55 mm 超低死区相对移动、自适应速度低通防抖、高速跨多屏加速度曲线、轻点左键（35 ms 真实按下防漏点）、双击按住拖拽。
  - **双指**：轻点右键（严格静止起手防误触）、原生连续滚动（`CGScrollPhase` + 惯性动量 + 网页到顶/到底弹性回弹）、原生丝滑捏合缩放（`CGEvent` Type 29，可选 `⌘+/⌘-`）。
  - **三指**：支持在 **「三指拖移」** 与 **「切换桌面 / 调度中心 / 应用窗口」** 之间一键切换；按 Contact ID 增量续算，快滑提前抬指也能 100% 命中。
  - **四指**：macOS 27 原生 **1:1 连续跟手切桌面（`DockSwipe`）**、状态感知调度中心进入/退出、应用程序窗口 / 显示桌面（原生 `CoreDock` 通知，不依赖快捷键）。
- **内置硬件调试与回归工具**：
  - 实时 10 点彩色触控画布 + 轨迹显示 + 实时报告率（Hz）+ 协议分布（`0x04` / `0x05` / `0x03`）。
  - 8 秒静置幽灵触控检测。
  - 15 秒原始 HID 帧抓包日志录制，配合 [tools/replay_test.swift](tools/replay_test.swift) 离线回归验证手势识别率与零误触。
- **纯状态栏托盘静默常驻（`LSUIElement`）**：启动默认不弹窗口、不占 Dock 图标、不进 `⌘Tab`，直接后台进入「妙控板模式」（仅首次未授权时自动弹出引导窗口）；控制面板延迟创建，隐藏或最小化时自动暂停 30fps SwiftUI 画布轮询，待机 CPU 接近 `0%`；状态栏菜单实时显示连接状态并随时切换 `监测模式（隔离）` / `妙控板模式` / `暂停（释放设备）` 或显示/隐藏控制面板。

---

## 系统架构

```mermaid
flowchart LR
    HW["8.4寸电容玻璃<br/>ILITEK 2511 (USB 152Hz)"]
    HID["HIDController<br/>独立高优 CFRunLoop 线程<br/>Seize 独占 + 0x02/0x06 握手"]
    ENG["TrackpadEngine<br/>多指状态机 / 按指ID续算<br/>防抖滤波 / 惯性 / 坐标映射"]
    SYS["macOS WindowServer & Dock<br/>CGEvent / CGScrollPhase<br/>DockSwipe / CoreDock"]
    UI["SwiftUI 监控与调校界面<br/>30fps 画布 / 静置检测 / 录制日志"]

    HW -->|"Report ID 0x04 (64B, 10点)"| HID
    HID -->|"亚毫秒直通"| ENG
    ENG -->|"光标/点击/连续滚动/缩放/切桌面"| SYS
    HID -.->|"30fps 线程安全快照"| UI
    UI -.->|"旋转/速度/模式配置"| HID
```

---

## 硬件成本与选品速览

实际验证硬件清单（详细调研对比、16 寸贴屏选品及接线绝缘指南见 [docs/01-exploration-and-hardware.md](docs/01-exploration-and-hardware.md)）：

| 部件 | 实测选品与淘宝链接 | 参考价格 | 说明 |
|---|---|---:|---|
| 8.4 寸 4:3 电容玻璃套件 | [信塬科技 TP084（含奕力 ILITEK 2511 控制板 + USB 线）](https://item.taobao.com/item.htm?id=626915010963) | ¥85.5 | 外形 `183.7 × 141.6 mm`，有效区约 `171 × 128 mm`，接近苹果妙控板 `160 × 114.9 mm`，实测 152 Hz 10 点 |
| 3D 打印外壳（左键盘托盘 + 右触控板整套 3 件） | [peridona服务旗舰店](https://detail.tmall.com/item.htm?id=737753798139) / [wenext未来工场](https://detail.tmall.com/item.htm?id=640086302281) | ¥190～197 | 工业级 SLA 白色光固化树脂（9400 / R4600，顺丰包邮）；单打触控板两件约 ¥98，详见 [docs/04](docs/04-enclosure-cad-and-printing.md) |
| 外壳配套小五金（脚垫 / M3 螺丝 / EVA / 磁铁） | [12×2mm 硅胶脚垫](https://s.click.taobao.com/t?e=m%3D2%26s%3DMs0kjUi1ihJw4vFB6t2Z2ueEDrYVVa64Dm1dJ6eadalyINtkUhsv0O0%2FeJw1bMx9Q7vFWkwBuHrFz6WMboftP1fZGITd1FPNrHR8k1qlnvuNtp5SlHPp7fMl61FAzWXklQB%2BdOAdYbuj4JsdkZDDj4fvUkjflCE97Xcz3S93MM6ySbHmSI7wOmd1HQKKxkiFAVKvOBNtWvpMPle2AS5bL7KiAcFUVsrgK1ItfnlxbxjqEmOLti42XJ6kJlsKj5n3FGwSLfIGhMC0zvIVVx%2BPc2%2F51BzEHetfOy2IYFwQ5K56PE8FhU9JJT7lCjCC8ck8&union_lens=lensId%3APUB%401797865757%402104f704_0e89_1a29926598a_90e1%4001%40eyJmbG9vcklkIjoxMTUxNTgsInNwbUIiiOiiJfcG9ydGFsX3YyX3Rvb2xfbGlua3NfcGFnZV9ob21lX2luZGV4X2h0bSJ9) · [M3×6 沉头螺丝](https://s.click.taobao.com/t?e=m%3D2%26s%3DSXHjNR9Kk%2Bdw4vFB6t2Z2ueEDrYVVa64Dm1dJ6eadalyINtkUhsv0O0%2FeJw1bMx9I2Wdt8%2FzXzHFz6WMboftP1fZGITd1FPNrHR8k1qlnvuNtp5SlHPp7fMl61FAzWXklQB%2BdOAdYbuj4JsdkZDDj0hTbf2MoSrAKexwQCeW09yySbHmSI7wOtef%2FroYqRldJzg3pY%2FSQlFG2d5CRZhGGo792QVHnZYuVeDS5aA1AVZ53ChNe5hr%2BU1IZJ10I26kWFwCsL5Yxz22aPEoE%2FX8V4%2BDKwFLEd9Q5dUsQ8NYvbidTsjS8asKjQtWp7j13Spj6yiYwQfONoA%3D&union_lens=lensId%3APUB%401797865876%400b5e31c1_0e00_1a299282db4_9907%4001%40eyJmbG9vcklkIjoxMTUxNTgsInNwbUIiiOiiJfcG9ydGFsX3YyX3Rvb2xfbGlua3NfcGFnZV9ob21lX2luZGV4X2h0bSJ9) · [1mm 白色 EVA](https://detail.tmall.com/item.htm?id=984063225751) · [6×2mm 强磁铁](https://s.click.taobao.com/t?e=m%3D2%26s%3DOKgGMrZ8th5w4vFB6t2Z2ueEDrYVVa64MljcGUdc4HdyINtkUhsv0O0%2FeJw1bMx9CGpssnC3KMPFz6WMboftP1fZGITd1FPNrHR8k1qlnvuNtp5SlHPp7fMl61FAzWXklQB%2BdOAdYbuj4JsdkZDDj%2FoKauNIG7rPVdZaxeJlTYmySbHmSI7wOiXjun3MJUdZccUmqzfqP%2B1PQhtbPDoVXd2ijwMk4fSfezyVfoJdDb7btV8JVdnpCBnRYKWW2jhLxmnADVZIL3WyiszaJiV%2B2U%2FuprW1TdmBLeMqtJBmsqDZGL0GbiMMd1uXKs9F3l8BQ4o3FdCyHpreKa3btEPgpw%3D%3D&union_lens=lensId%3APUB%401797865884%40213df307_1ea7_1a299284b2e_cce2%4001%40eyJmbG9vcklkIjoxMTUxNTgsInNwbUIiiOiiJfcG9ydGFsX3YyX3Rvb2xfbGlua3NfcGFnZV9ob21lX2luZGV4X2h0bSJ9) | 约 ¥13 | 全套包邮，脚垫防滑兼隔绝金属桌面电容干扰；磁铁为可选升级 |
| **合计（裸板 / 含整套一体化光固化外壳）** | — | **¥85.5 / 约 ¥288** | 远低于苹果原装妙控板，且附带一体化键盘拼接底座 |

> 💡 **预算说明**：整套 3D 打印稍微超了一点预算，主要是 AI 设计得偏厚重、用料较多（总计 `462.6 cm³`）。如果预算敏感，**完全可以不打左侧的键盘槽（`03_keyboard_dock`），只打右侧触控板两件（约 ¥98）**，或者自己把模型壁厚/底板做薄一点，能省下不少钱。

---

## 3D 打印外壳与一体化托盘（GlassPad Modular Dock）

![GlassPad Modular Dock 3D 打印成品实拍](docs/media/finished_desktop_assembly.jpg)

![GlassPad 装壳后实机多指操作演示](docs/media/demo_operation.gif)

> 🎬 **[观看完整 720p 实机操作演示视频](docs/media/demo_operation.mp4)** · 更多 3D CAD 渲染、内部走线实拍与单手拎起结构展示见 [docs/04-enclosure-cad-and-printing.md](docs/04-enclosure-cad-and-printing.md)

为 8.4 寸 TP084 电容玻璃与常见 78 键 10 寸蓝牙小键盘量身设计的模块化分体底座（组合占地 `448 × 156 × 26.3 mm`，统一 `6.5°` 人体工学倾角，已完成白色 SLA 光固化实装验证）：

- **电控全隐藏与防干扰隔离**：底部服务盖收纳 `ILITEK 2511` 控制板、USB 磁环与绝缘接地环，针对 TP084 背面无屏蔽层特性提供 `≥ 8.0 mm` 实体+空气隔距，彻底避免电容干扰。
- **顶部零拼缝隐藏燕尾榫**：触控板与键盘托盘支持垂直抬起秒拆与自锁拼接（单手拎起稳固不脱扣），独立使用时键盘托盘侧边完全平整。
- **即下即打**：3 个零件均 `≤ 255 mm` 并已通过 OpenCASCADE 零干涉与 DFM 壁厚/悬垂校核，可直接提交淘宝 / 嘉立创三维猴 SLA 光固化或 256×256 FDM 打印。

- **[外壳 3D CAD 设计、淘宝代打与实物装配实录](docs/04-enclosure-cad-and-printing.md)**：实物标定参数、防干扰剖面验证、淘宝打印报价与五金清单、内部走线实拍、成品展示与操作演示。
- **[Build123d 参数化 CAD 源码](cad/glasspad_enclosure.py)**：顶部 `Section 1` 集中参数化，修改小键盘或玻璃实测尺寸后 3 秒重出全套模型。
- **[淘宝 / 嘉立创三维猴 3D 打印成品包](cad/taobao_print_pack/)**：内含 3 个零件的 `.STEP` 与 `.STL` 双格式成品文件（`01_trackpad_body`、`02_trackpad_bottom_cover`、`03_keyboard_dock`）。

---

## 文档目录

- **[01 - 探索、调研与立项文档（含全部淘宝选品与接线指南）](docs/01-exploration-and-hardware.md)**  
  完整记录从「普通显示器贴触控膜」到「16 寸副屏调研」再到「8.4 寸 DIY Mac 妙控板」的决策演进、方案横评、全部淘宝选品链接、排线插法与绝缘注意事项。
- **[02 - 技术架构与详细设计文档](docs/02-technical-design.md)**  
  详述 `ILITEK 2511` 850 字节 HID 描述符位级解析、Windows THQA 多指握手原理、DriverKit 独占接管机制、多指手势状态机、原生连续滚动 / 缩放 / 1:1 切桌面实现与离线回放框架。
- **[03 - 实战踩坑与调优复盘](docs/03-engineering-retrospective.md)**  
  真实开发与实装使用过程中的 8 个典型深坑与量化排查实录（单指 `0x05` 唤醒、抬手误弹 `Copy` 右键、快滑断指续算、macOS 27 切桌面失效、三指拖移与四指状态打架、`AppleUserHIDEventDriver` 漏发事件导致光标/滚动条狂闪、本地证书永久保权、第三方划词翻译如网易有道翻译双击取词卡死 `Command` 键导致点程序坞跳 Finder 且无法切换焦点）。
- **[04 - 外壳参数化 3D CAD 设计、淘宝代打与装配指南](docs/04-enclosure-cad-and-printing.md)**  
  完整记录左 78 键小键盘托盘 + 右 8.4 寸 TP084 妙控板外壳的参数化 CAD 架构、电容防干扰隔距验证、DFM 审核数据、淘宝/三维猴打印实测报价与配套五金清单，以及 **3D 打印收货实装过程、内部走线实拍、成品合体图与实机手势操作演示**。

---

## 快速安装与运行

### 环境要求
- macOS 14.0+（支持 Apple Silicon M 系列与 Intel Mac，已在 Apple Silicon + macOS 27.2.1 上完整实测）
- 兼容标准 USB HID Multi-Touch 的 `ILITEK-TP` 触控板（`VID 0x222a / PID 0x0001`）

### 方式一：直接下载预编译版本（推荐，无需 Xcode）
1. 前往 **[GitHub Releases 最新版本](https://github.com/ok123zxx/GlassPad/releases/latest)** 下载通用安装包 `GlassPad-v1.0.2-macOS-universal.dmg`（或 `.zip`）。
2. 将 `GlassPad.app` 拖入 `/Applications`（应用程序文件夹）。
3. **移除 macOS 隔离属性**（开源项目未购买 Apple Developer 年费公证，直接双击可能会提示「已损坏」或「无法验证开发者」），在「终端」中执行一行命令：
   ```bash
   xattr -cr /Applications/GlassPad.app
   ```
4. 打开 `GlassPad.app`，按下方「首次授予 macOS 权限」步骤勾选权限后即可使用。

---

### 方式二：从源码本地编译

> 仅需 Xcode Command Line Tools（`xcode-select --install`，提供 `swiftc` 即可，无需完整 Xcode）。

#### 1. 推荐：先建一个本地代码签名证书（避免每次重编译重授权）
macOS 隐私授权（TCC）对临时签名（`--sign -`）按二进制哈希校验，每次重新编译都会导致权限失效。建议花 20 秒建一个本地自签名证书：
1. 打开 **「钥匙串访问（Keychain Access）」**。
2. 顶部菜单栏点：**钥匙串访问 → 证书助理 → 创建证书…**
3. 填写：名称随意（如 `GlassPad Local Dev`）、身份类型 `自签名根证书`、证书类型 `代码签名`，点击创建完成。

#### 2. 编译并安装到 `/Applications/GlassPad.app`
```bash
git clone https://github.com/ok123zxx/GlassPad.git
cd GlassPad
./build.sh
open /Applications/GlassPad.app
```
> `build.sh` 会自动检测钥匙串中的本地代码签名证书（也可通过 `GLASSPAD_SIGN_IDENTITY="你的证书名" ./build.sh` 指定）；如果只需要编译到 `build/GlassPad.app` 而不覆盖 `/Applications`，运行 `INSTALL_APP=0 ./build.sh`。

---

### 首次授予 macOS 权限
1. 打开 `GlassPad` 后，按界面顶部引导进入 **「系统设置 → 隐私与安全性 → 输入监控 / 辅助功能」**（macOS 27 合并为 **「设备控制和数据访问」**）。
2. 添加并勾选 `/Applications/GlassPad.app`，然后 `⌘Q` 完全退出并重新打开一次。
3. 看到左上角绿灯显示 **`ILITEK-TP · 已独占接管`**、多指握手显示 **`0x02=OK(max=10) · 0x06=OK(257B) ✅`** 即自动进入 **「妙控板模式」** 开始使用！

> **第三方软件兼容性提示**：如果使用中遇到「连续多点程序坞图标会跳出 Finder 应用程序列表，随后单击窗口无法切换焦点」，通常是后台第三方划词翻译软件（实测如 **网易有道翻译** 的「划词翻译」）将双击误判为取词并卡死了系统左 `⌘` 键；关闭其双击自动划词取词（或改为快捷键触发）即可根治，详见 [docs/03-engineering-retrospective.md](docs/03-engineering-retrospective.md)。

---

## 手势速查表

| 手势 | 默认动作 | 可配置项 |
|---|---|---|
| 单指滑动 | 相对定位移动光标（支持跨双屏） | 灵敏度、高速加速度、慢速防抖、旋转/翻转 |
| 单指轻点 | 左键单击 / 双击 / 三击 | 开关 |
| 单指双击按住 | 拖拽窗口 / 框选文本 | 开关 |
| 双指轻点 | 右键单击 | 开关（内置严格防误触） |
| 双指滑动 | 原生连续滚动 + 惯性 + 弹性回弹 | 自然滚动方向、滚动速度、惯性开关 |
| 双指捏合 | 原生无级缩放 | 原生丝滑缩放 / `⌘+` `⌘-` 切换 |
| 三指滑动 | 切换桌面 / 调度中心 / 应用窗口 **或** 三指拖移 | 三指模式二选一 |
| 四指左右滑 | 1:1 连续跟手切换桌面 | 自然方向开关、触发阈值 |
| 四指上滑 | 打开调度中心（若在应用窗口/显示桌面中则退出） | 触发阈值 |
| 四指下滑 | 退出调度中心；正常桌面下打开应用窗口或显示桌面 | 四指下滑动作二选一 |

---

## 离线日志回放测试

在 GlassPad 中点击 **「录制 15 秒抓包日志」**，日志默认保存在 `~/Library/Logs/GlassPad/latest_capture.log`。你可以随时用离线脚本回归验证手势引擎：

```bash
swiftc -swift-version 5 -parse-as-library -framework AppKit -framework CoreGraphics \
  Sources/Models.swift Sources/TrackpadEngine.swift tools/replay_test.swift \
  -o build/replay_test

./build/replay_test ~/Library/Logs/GlassPad/latest_capture.log --drag
```

---

## 后续路线图

- [ ] **自定义快捷键控制面板模式**：一键切换模式，将玻璃划分为可定制网格按键区（音量、亮度、切换常用 App、自定义组合键），支持玻璃下垫自定义打印布局图。
- [ ] **开机自启动（`SMAppService`）**。
- [x] **纯状态栏托盘静默运行与待机零开销**（`LSUIElement` + `.accessory` 默认不弹窗口/无 Dock 图标，仅首次未授权时弹出引导窗口；控制面板隐藏或最小化时自动暂停 30fps SwiftUI 画布轮询，后台待机 CPU 接近 `0%`）。
- [ ] **边缘防误触屏蔽区**（Palm Rejection / 掌根防误触设置）。
- [x] **8.4 寸 4:3 倾斜外壳 3D 打印 STL / STEP 模型**（已完成工业级白色 SLA 打印实装验证，隐藏 `ILITEK 2511` 控制板、FPC 排线与 USB 磁环，详见 [docs/04-enclosure-cad-and-printing.md](docs/04-enclosure-cad-and-printing.md) 与 [cad/taobao_print_pack/](cad/taobao_print_pack/)）。

## 致谢与参考

- [LINUX DO](https://linux.do/) — 感谢 LINUX DO 社区的开放分享氛围与佬友们的交流支持。
- [TouchMyMac](https://github.com/jinghuichen/touchMyMac) — 提供了宝贵的 Windows 多指认证握手（`0xff00:0xc5`）、macOS 原生缩放手势与 macOS 27 `DockSwipe` 思路参考。
- License: [MIT](LICENSE)
