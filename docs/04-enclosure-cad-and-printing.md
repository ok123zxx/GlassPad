# 04 - 外壳参数化 3D CAD 设计、淘宝代打与装配指南

本文档记录 **GlassPad Modular Dock**（左 78 键紧凑小键盘托盘 + 右 8.4 寸 TP084 妙控板外壳）的参数化 CAD 结构设计、OpenCASCADE 干涉与 DFM 可制造性验证、淘宝 3D 打印下单指南以及装配防呆说明。

- **参数化源码**：[`cad/glasspad_enclosure.py`](../cad/glasspad_enclosure.py)（基于 Build123d / OpenCASCADE，所有硬件尺寸均在文件顶部 `Section 1` 集中参数化）
- **淘宝代打成品包**：[`cad/taobao_print_pack/`](../cad/taobao_print_pack/)（含全部 3 个零件的 `.STEP` + `.STL` 双格式可直接打印文件）

---

## 一、整体结构预览

![整机正面渲染](../cad/renders/hero.png)

![爆炸装配结构图](../cad/renders/exploded_assembly.png)

![背面极简走线视图](../cad/renders/hero_rear_iso.png)

![触控板剖面防干扰隔距验证](../cad/renders/cutaway_trackpad.png)

![底面减重加强筋与电控底盖内部收纳](../cad/renders/underside_layout.png)

---

## 二、基于实物标定的核心尺寸与结构亮点

### 2.1 硬件实测输入参数（源自 TP084 官方工程图 + 实物校核）
- **8.4 寸 TP084 电容玻璃**：`183.70 × 141.60 × 2.00 mm`（G+G 双层结构：`1.1 mm` 盖板 + `0.2 mm` OCA + `0.7 mm` 传感玻璃），上黑边 `3.5 mm`、下排线黑边 `9.4 mm`、左右黑边 `6.3 mm`。
- **FPC 柔性排线**：焊盘压合区宽 `47.0 mm`（距玻璃右侧 `11.4–58.4 mm`），排线主体宽 `27.5 mm`（中心距右侧 `32.5 mm`），外露总长约 `70 mm`。
- **ILITEK 2511 控制板**：`50.0 × 26.0 mm`（顶部 FPC 座 + 底部右侧白色 4-pin USB 插头），USB 线带磁环（约 `Ø12.5 × 25 mm`）与黑色接地圆环线。
- **78 键 10 寸蓝牙小键盘**：标称 `247.0 × 150.0 × 6.0 mm`（常见公模区间 `245–250 × 148–151 × 6–6.5 mm`），充电口位于右上侧。

### 2.2 关键结构工程设计
1. **统一 `6.5°` 人体工学楔形 + 纵深完全齐平（`156 mm`）**
   - 组合后整机占地 `448.0 × 156.0 × 26.3 mm`，前缘低至 `8.5 mm` 贴合手腕，后缘自然抬高至 `26.3 mm` 形成宽裕的隐藏电控舱。
2. **TP084 背面无屏蔽层专项电容防干扰设计（实测验证项）**
   - TP084 传感玻璃距背面仅 `0.7 mm` 且无金属屏蔽层，背面同样高灵敏可触控。
   - 因此将 `ILITEK 2511` 控制板固定在**最底部的服务底盖上**，经由 `2.4 mm` 实心非导电塑料隔板 + `0.7 mm` 纸卡槽 + 大空气间隙隔离：
     - **玻璃背面 → 控制板顶部最小净距：`8.00 mm`**（目标 `≥ 6.0 mm`）
     - **玻璃背面 → 隐藏磁环顶部最小净距：`5.85 mm`**（磁环横向卧于后缘黑边下方 `Y = 132–146 mm`，基本避开有效触控区）
   - 底部预留 6 个 `Ø12.5 × 0.8 mm` 硅胶脚垫定位凹槽，配合 `2–3 mm` 硅胶垫将整机托离桌面 `≥ 1.5 mm`，隔绝金属桌面耦合干扰。
3. **玻璃旋转 180° + 防呆避让结构**
   - 玻璃旋转 **180°** 装入（GlassPad 软件内将旋转角度设为 `180°`），把极窄 `3.5 mm` 黑边留给手腕侧，宽 `9.4 mm` 排线边藏入后桥。
   - 后左排线区开 **`54.0 mm` 宽 × `0.65 mm` 下沉避让台** + **隐藏式大斜角瀑布导槽**，完整避让背面 `47 mm` 凸起的金色压焊齿与双层玻璃边缘台阶，且从外壳顶面完全看不到开孔。
   - 玻璃槽底板内侧刻有防呆指向箭头与文字：`FPC EXIT` / `BLACK BEZEL UP - ROTATE 180`。
4. **顶部零拼缝「隐藏垂直盲燕尾榫」分体拼接**
   - 右侧触控板主体带 2 颗隐藏式垂直燕尾公榫（向 `-X` 伸出 `4 mm`），左侧键盘托盘右缘下方开对应盲燕尾母槽（完全藏在键盘槽底板下方，**顶面仅有一道极细齐平拼缝**）。
   - 平时**垂直向上抬起左侧蓝牙键盘托盘**即可轻松分离（不惊动插着 USB 线的触控板），放下即自锁、横向零晃动；且**左侧键盘托盘独立使用时右侧边完全平整无凸齿**，同时预留 2 对可选 `6 × 2 mm` 钕铁硼磁铁位。
5. **键盘 1 秒取放充电 + 减重防翘筋**
   - 键盘槽尺寸 `249.0 × 151.4 × 4.4 mm`（兼容 `245–249 × 148–151 mm` 常见公模；偏小可用 1 mm EVA 泡棉条贴边消隙），后缘带 `48 mm` 宽拇指抠槽，1 秒翘出充电；右缘上侧亦留 `28 mm` 充电口避让槽。
   - 底面采用大面积镂空加强筋结构，降低树脂/耗材用量与厚壁收缩翘曲。

---

## 三、3D 打印零件清单与 DFM 验证结果

所有零件均已通过 OpenCASCADE B-Rep 拓扑有效性、全 7 件装配零干涉（21/21 对 `0.0 mm³` 碰撞）、4 条装配路径无卡死、4 颗 M3 螺钉同轴与螺丝刀通道及 SLA DFM 壁厚/悬垂检测：

| 文件（`cad/taobao_print_pack/`） | 包络尺寸 (mm) | 体积 (cm³) | 建议摆放方向 | DFM 审核结果 |
|---|---:|---:|---|---|
| `01_trackpad_body.step` / `.stl` | `197.0 × 156.0 × 26.1` | `193.0` | **立放（平直后壁贴平台）** | ✅ 最小壁厚 `2.15 mm`、悬垂 `4.3%`、0 锐边 |
| `02_trackpad_bottom_cover.step` / `.stl` | `175.5 × 97.5 × 10.0` | `37.6` | **底面平放（零支撑）** | ✅ 最小壁厚 `1.20 mm`、悬垂 `0.7%`、0 锐边 |
| `03_keyboard_dock.step` / `.stl` | `255.0 × 156.0 × 26.1` | `232.1` | **立放（平直后壁贴平台）** | ✅ P01 壁厚 `2.40 mm`、悬垂 `4.4%`、0 锐边 |
| **合计（3 件）** | 组合 `448.0 × 156.0 × 26.3` | **`462.6`** | 单件均 `≤ 255 mm` | ✅ SLA / 256×256 FDM 均可直接打印 |

---

## 四、淘宝 3D 代打实测商家、参考报价与配套采购清单

### 4.1 淘宝 3D 打印下单实测商家（含实际切片核对报价）

> 💡 **传图防踩坑提示**：淘宝旺旺客服窗口发送 `.zip` 压缩包容易被阿里安全策略拦截（对方点下载会报安全失败），请直接把 [`cad/taobao_print_pack/`](../cad/taobao_print_pack/) 里的 **3 个独立 `.stl`（或 `.step`）文件逐个发给客服** 即可顺利下载切片。

| 店铺名称与链接 | 实测报价与材料（3 件共 1 套） | 运费与工期 | 实测备注 |
|---|---|---|---|
| **[peridona服务旗舰店](https://detail.tmall.com/item.htm?id=737753798139)** *(天猫，东莞发货)* | **¥190**（**9400 白色光固化树脂 SLA**）<br>*(备选：白色 FDM PLA 默认填充 ¥160)* | **顺丰包邮**，2–3 天发货 | 客服用 Magics 逐件核对 mm 尺寸无误，含常规去支撑与基础打磨支撑点 |
| **[wenext服务旗舰店（未来工场）](https://detail.tmall.com/item.htm?id=640086302281)** *(天猫 4.9 分，深圳发货)* | **¥196.60**（**未来 R4600 白色光固化树脂 SLA**）<br>拆件明细：触控板主体 `¥82` + 底盖 `¥16` + 键盘托盘 `¥98.60` | 不含邮费，72 小时交期 | 出具正式报价单，客服支持按预算沟通议价；若只想先打触控板两件试水仅 `¥98` |

> 💡 **实打预算小贴士**：这次整套 3D 打印稍微超了点预算，因为 AI 设计得比较厚重、用的材料偏多（3 件合计 `462.6 cm³`，其中左侧键盘托盘就占了 `232.1 cm³`、近一半费用）。如果想控制成本，**完全可以不打左边的键盘槽（`03_keyboard_dock`），只打右侧触控板主体 + 底盖两件**，能直接省下一大半费用；动手能力强的也可以在 [`cad/glasspad_enclosure.py`](../cad/glasspad_enclosure.py) 里把壁厚和底部实体减薄后再出图。

**下单工艺建议**：
- ⭐ **颜值首选 — 工业 SLA 光固化白树脂**（如 `9400 / 9600 / R4600 / 未来 8000` 白色）：表面细腻如注塑、与白色小键盘百搭、燕尾榫公差最稳。下单备注：**「按装配功能件常规去支撑打磨，01 和 03 建议竖立或斜放，支撑尽量加在底面隐藏内腔侧，正面与凹槽表面不留支撑印」**。
- **预算优先 — FDM 哑光白 PLA+ / PETG**：3 件均 `≤ 255 mm`，拓竹等 256×256 机器可直接打印（建议 `0.2 mm` 层高、3 圈壁厚、15% 填充、仅隐藏内腔加树状支撑）。

### 4.2 配套小五金与辅料淘宝采购清单（全套包邮约 ¥13～18）

| 优先级 | 配件名称 | 淘宝参考链接 | 推荐直选 SKU（对应外壳实测孔位） | 用途说明 |
|---|---|---|---|---|
| ✅ **必买** | **防滑硅胶脚垫** | [深圳 2000+ 销 / 包邮约 ¥6](https://s.click.taobao.com/t?e=m%3D2%26s%3DMs0kjUi1ihJw4vFB6t2Z2ueEDrYVVa64Dm1dJ6eadalyINtkUhsv0O0%2FeJw1bMx9Q7vFWkwBuHrFz6WMboftP1fZGITd1FPNrHR8k1qlnvuNtp5SlHPp7fMl61FAzWXklQB%2BdOAdYbuj4JsdkZDDj4fvUkjflCE97Xcz3S93MM6ySbHmSI7wOmd1HQKKxkiFAVKvOBNtWvpMPle2AS5bL7KiAcFUVsrgK1ItfnlxbxjqEmOLti42XJ6kJlsKj5n3FGwSLfIGhMC0zvIVVx%2BPc2%2F51BzEHetfOy2IYFwQ5K56PE8FhU9JJT7lCjCC8ck8&union_lens=lensId%3APUB%401797865757%402104f704_0e89_1a29926598a_90e1%4001%40eyJmbG9vcklkIjoxMTUxNTgsInNwbUIiiOiiJfcG9ydGFsX3YyX3Rvb2xfbGlua3NfcGFnZV9ob21lX2luZGV4X2h0bSJ9) | **`透明 直径12x厚度2mm 50个`** | 贴入底面 6 个 `Ø12.5×0.8 mm` 定位槽，防滑并将整机托离桌面 `1.2 mm`，**隔绝金属桌面电容干扰** |
| ✅ **必买** | **304 不锈钢沉头十字机牙螺丝** | [佛山 10万+ 销 / 包邮约 ¥2.6](https://s.click.taobao.com/t?e=m%3D2%26s%3DSXHjNR9Kk%2Bdw4vFB6t2Z2ueEDrYVVa64Dm1dJ6eadalyINtkUhsv0O0%2FeJw1bMx9I2Wdt8%2FzXzHFz6WMboftP1fZGITd1FPNrHR8k1qlnvuNtp5SlHPp7fMl61FAzWXklQB%2BdOAdYbuj4JsdkZDDj0hTbf2MoSrAKexwQCeW09yySbHmSI7wOtef%2FroYqRldJzg3pY%2FSQlFG2d5CRZhGGo792QVHnZYuVeDS5aA1AVZ53ChNe5hr%2BU1IZJ10I26kWFwCsL5Yxz22aPEoE%2FX8V4%2BDKwFLEd9Q5dUsQ8NYvbidTsjS8asKjQtWp7j13Spj6yiYwQfONoA%3D&union_lens=lensId%3APUB%401797865876%400b5e31c1_0e00_1a299282db4_9907%4001%40eyJmbG9vcklkIjoxMTUxNTgsInNwbUIiiOiiJfcG9ydGFsX3YyX3Rvb2xfbGlua3NfcGFnZV9ob21lX2luZGV4X2h0bSJ9) | **`M3*6`**（装 4 颗） | 锁紧底盖（`Ø6.4 mm` 沉头孔 + `Ø2.65 mm` 螺柱），完全齐平不刮桌；机牙细纹旋入树脂不易撑裂 |
| ⭐ **推荐** | **白色 1 mm 背胶 EVA 泡棉条** | [揭阳 4万+ 销 / 包邮约 ¥1.7](https://detail.tmall.com/item.htm?id=984063225751) | **`白-10mm宽*5米长【1mm厚】`** | 键盘槽预留每边 `1 mm` 容差，若实测小键盘略窄，剪两小段贴内壁消隙且不刮键盘（亦可垫稳控制板） |
| 可选升级 | **圆形钕铁硼强磁铁** | [揭阳 7000+ 销 / 包邮约 ¥2.3](https://s.click.taobao.com/t?e=m%3D2%26s%3DOKgGMrZ8th5w4vFB6t2Z2ueEDrYVVa64MljcGUdc4HdyINtkUhsv0O0%2FeJw1bMx9CGpssnC3KMPFz6WMboftP1fZGITd1FPNrHR8k1qlnvuNtp5SlHPp7fMl61FAzWXklQB%2BdOAdYbuj4JsdkZDDj%2FoKauNIG7rPVdZaxeJlTYmySbHmSI7wOiXjun3MJUdZccUmqzfqP%2B1PQhtbPDoVXd2ijwMk4fSfezyVfoJdDb7btV8JVdnpCBnRYKWW2jhLxmnADVZIL3WyiszaJiV%2B2U%2FuprW1TdmBLeMqtJBmsqDZGL0GbiMMd1uXKs9F3l8BQ4o3FdCyHpreKa3btEPgpw%3D%3D&union_lens=lensId%3APUB%401797865884%40213df307_1ea7_1a299284b2e_cce2%4001%40eyJmbG9vcklkIjoxMTUxNTgsInNwbUIiiOiiJfcG9ydGFsX3YyX3Rvb2xfbGlua3NfcGFnZV9ob21lX2luZGV4X2h0bSJ9) | **`直径6 x 厚度2mm`**（装 4 颗） | 502 点胶粘入拼接面 4 个 `Ø6.35×2.3 mm` 孔（**注意 N/S 极相吸**）；不装单靠隐藏双燕尾榫亦可稳固锁紧 |

> 家里顺手备好 3 样常见小物即可，无需特意购买：**小号十字螺丝刀**、**普通干燥纯白纸/卡纸**（裁成 `174×132 mm` 垫于玻璃槽下，严禁导电材质）、**绝缘胶带 + 极薄双面胶**（包好黑色接地环、四角点胶固定玻璃）。
---

## 五、实物装配步骤、内部走线实录与防呆注意事项（务必逐条核对）

### 5.1 第一步：认准 TP084 玻璃正反面（切勿装反！）
- ✅ **正面（必须朝上）**：四周为**纯黑光滑一体黑边**，表面看不到金属走线与排线焊点；当排线在靠自己一侧时，排线偏向**右下角**。
- ❌ **背面（必须朝下）**：贴近边缘可见黑边内侧**银色导电走线**、白色丝印 **`LC-08401GNP`**、玻璃边缘细微双层台阶，以及排线根部**两排凸起的金色压焊齿**。

### 5.2 第二步：垫入底卡（严格禁止导电材质！）
- 在 `01_trackpad_body` 玻璃槽底部的浅凹槽（`174 × 132 mm`）里，可放一张**纯白卡纸**（让透明玻璃和白键盘浑然一体）或你未来设计的**快捷键图纸**。
- ⚠️ **严禁使用**：铝箔纸、烫金/银导电油墨纸、防静电袋、碳纤维板或任何金属垫片，否则会引发严重电容漂移与误触。**仅允许干燥绝缘普通纸张 / 卡纸 / 非导电亚克力片。**

### 5.3 第三步：装入玻璃、内部走线固定与锁合底盖

![3D打印外壳内部走线与电控固定实拍](media/internal_wiring_assembly.jpg)

1. **务必先拔掉 Mac mini 上的 USB 线，全程断电操作。**
2. 把 TP084 玻璃**旋转 180°**（纯黑无字正面朝上，排线位于**后左侧**），先将黑色 FPC 柔性排线轻轻穿过玻璃槽后左方的隐藏瀑布导槽，再将玻璃平放入槽（四角可点极薄可移双面胶固定，便于日后从后右抠槽挑起换纸卡）。
3. 翻转 `01_trackpad_body` 底面朝上，将从瀑布导槽引出的 FPC 排线**金色触点朝下**平直插入 `ILITEK 2511` 控制板宽插座并压紧黑色锁扣。
4. **内部走线与固定（参考上方实拍图）**：
   - 将 `ILITEK 2511` 控制板就近顺着排线自然走向安放并平整贴牢（既可固定在底盖限位框内，也可如实拍图所示用**白色绝缘胶带/纸胶带**顺着排线长度就近分段贴固在腔体内壁与底盖上，避免弯折拉扯排线或晃动异响）。
   - 白色 4-pin JST 引出线沿腔体侧边自然弯弧过渡到 `02_trackpad_bottom_cover`，把 **USB 黑色磁环**正好卡入底盖后方的横向磁环槽内并用胶带横压加固，靠近出线尾端配合线卡/护线套防拉脱；若留有黑色金属接地环，务必用绝缘胶带完全包好并塞入独立盲槽。
5. 将 USB 出线卡入 `01_trackpad_body` 后壁的开口 U 型出线槽（无需拆拔 USB 插头），盖合 `02_trackpad_bottom_cover` 并拧入 4 颗 M3 × 6 mm 沉头螺丝，贴好底面 6 颗硅胶脚垫。
6. 将左侧 `03_keyboard_dock` 对准触控板左侧两颗隐藏燕尾榫垂直放下即完成合体，放入 78 键蓝牙小键盘（若略松可贴少量 1 mm 白色 EVA 泡棉条消隙）。
7. 打开 Mac 上的 **GlassPad**，在右侧设置栏把 **「旋转角度」改为 `180°`**，并按个人鼠标/触控板习惯勾选或取消 **「自然滚动方向」**，即可投入日常使用。

---

## 六、3D 打印收货实装成品图与实机操作演示

### 6.1 桌面合体成品实拍

![3D打印白色SLA外壳与78键小键盘成品合体实拍](media/finished_desktop_assembly.jpg)

工业级白色光固化树脂（9400 SLA）打印到手后，左侧 78 键白色蓝牙小键盘与右侧 8.4 寸 TP084 玻璃齐平嵌入，底垫纯白纸卡后正面色彩与质感高度统一，桌面零裸露排线与控制板。

### 6.2 隐藏燕尾榫自锁强度与背部单线走线

![单手拎起演示隐藏燕尾榫自锁强度与背部单线走线](media/finished_dock_coupling_lift.jpg)

单手拎起触控板一侧时，左侧蓝牙键盘托盘依靠隐藏垂直盲燕尾榫稳固自锁、不脱扣不晃动；所有电控与磁环完全收纳在底舱内，背部仅伸出一根利落的黑色 USB 数据线直连主机。

### 6.3 实机多指手势演示

![GlassPad 装壳后实机多指手势演示](media/demo_operation.gif)

> 🎬 **[点击查看完整 720p 原画演示视频（`docs/media/demo_operation.mp4`）](media/demo_operation.mp4)**  
> 视频依次演示了装壳并设置 `180°` 旋转后的真实手感：**四指左右滑 1:1 连续跟手切换桌面（Spaces）**、**四指上滑呼出 / 下滑退出调度中心（Mission Control）** 以及 **双指连续丝滑上下滚动网页**。

---

## 七、如何根据尺子实测微调尺寸？

如果你用尺子实测了小键盘精确长宽厚（例如实测为 `245.5 × 148.5 × 6.3 mm`），只需修改 [`cad/glasspad_enclosure.py`](../cad/glasspad_enclosure.py) 顶部：

```python
KB_W = 247.0          # 改为实测键盘长度
KB_D = 150.0          # 改为实测键盘深度
KB_H = 6.0            # 改为实测键盘厚度
KB_CLEAR_XY = 1.0     # 改为 0.5 mm 即可实现极紧密贴合
```

重新运行脚本即可在 3 秒内自动重新导出全套 `.STEP` 与 `.STL` 打印文件。
