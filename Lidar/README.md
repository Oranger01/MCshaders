# Lidar · 世界空间扫描点云

一个 Minecraft **后处理效果**：从玩家视角以「世界空间固定格子」扫描场景，把可见表面点亮成一朵朵彩色扫描点，扫描线自上而下扫过、淡出、再重扫。点云按世界坐标锚定（原地转头不跟着屏幕滑动），并带屏幕点距抽稀，近处 / 远处点距接近一致。

本仓库包含配套的**资源包** + **数据包**：

资源包：后处理 shader、噪声贴图、carrier 物品/core 补丁

数据包：carrier 维护 + /function shader:enable

## 环境要求

- **Minecraft Java 26.3**
- **不要和其他覆盖 `minecraft:core/item.vsh` / `item.fsh` 的资源包同时启用**（本包的 core `item` 补丁负责把相机位姿写到屏幕顶行给 shader 读；同名文件只有资源包列表最上面的生效）。
- 数据包命名空间为 `shader`，与已有使用 `shader` 命名空间的数据包会冲突。

## 安装

1. **资源包**：把 `LidarResourcePack/` 文件夹复制到 `.minecraft/resourcepacks/`，在资源包界面启用它。
2. **数据包**：把 `LidarDataPack/` 文件夹复制到存档的 `saves/<世界名>/datapacks/`，进游戏后确认数据包已启用（或 `/reload`）。

也可以分别把两个文件夹打成 zip 使用。

## 使用
- 开启
/function shader:enable    # 给当前玩家挂 carrier + 开 lr:void_anchor
- 关闭
/function shader:disable   # 移除 carrier + 关效果

- `enable` 会给玩家打 `shadervoid` 标签、在眼前 1 格生成一个 `item_display` carrier，并执行 `posteffect add @s lr:void_anchor`。
- `tick` 只维护带 `shadervoid` 标签的玩家：carrier 丢失会补，玩家移动/转头时跟随到眼前 1 格。
- 没有 carrier 包（例如被其他资源包盖住 core item shader、或 carrier 被清除）时不会生效。

### 效果表现

- 每 **6 秒**一个周期：**0–1 秒**扫描线自上而下扫过（扫到的区域出点）；**1–5 秒**全部保持；**5–6 秒**淡出；6 秒时按当前相机位姿重新扫描。
- 点的位置：世界空间固定格子（默认 0.0625 格）的格子中心；只画深度缓冲可见的表面，扫描方向被遮挡的背面不出点。
- 扫描距离上限 **128 格**（`Scan.y`），最后 3%（约 124 格起）淡出。
- 点的颜色：颜色映射关闭时取原图像素色并**把亮度拉满**（保持色相/饱和度，最大通道归一化到 1；纯黑用 `Color.rgb`）。
- 屏幕点距抽稀：目标约 **16px** 一个点。格子够大时不掠射用世界空间 blue-noise；格子很小或掠射时用逐格 hash 随机，远处不会整片消失。
- 整体点透明度由 `Thin.w` 控制（当前 0.7）。

## 参数

全部在 `LidarResourcePack/assets/lr/post_effect/void_anchor.json` 里（改完 F3+T 或重启生效）：

### `VoidAnchorScan` → `Scan = [扫描时长 s, 最大深度 格, 近平面, 扫描线强度]`

当前 `[1.0, 128.0, 0.05, 0.45]`。`Scan.y` 在 capture 与 main 两趟里必须一致。

### `VoidAnchorConfig` → `Config = [格子大小 格, 点半径 px, 深度淡出起点比例, 调试档]`

当前 `[0.0625, 2.5, 0.97, 0.0]`。

- `Config.x`：世界格子大小（0.0625 = 1/16 格）；越小近处越密、远处需要抽稀的原始格子越多。
- `Config.y`：点半径（像素，默认 2.5）。
- `Config.z`：从 `最大深度 × 该比例` 开始淡出（0.97 → 124.16 格）。
- `Config.w`：调试档，见下。

### `VoidAnchorInit` → `Init = [周期 s, 淡出时长 s, 淡出起点 s, 遮挡容差 格]`

当前 `[6.0, 1.0, 5.0, 0.5]`。

### `VoidAnchorThin` → `Thin = [目标点距 px, 模式, 亮度补偿, 点透明度]`

当前 `[16.0, 3.0, 0.8, 0.7]`。

- `Thin.x`：目标屏幕点距（px）；`0` = 关闭抽稀（画全部格子）。
- `Thin.y`：抽稀模式：`<0.5` 关闭；`0.5..1.5` hash 随机；`1.5..2.5` Bayer4 有序抖动；`>2.5` blue-noise 贴图（默认 3）。
- `Thin.z`：稀疏点亮度补偿 `1 + gain * (1 - p)`，默认 0.8。
- `Thin.w`：点的整体透明度/亮度倍率（1 = 原样，当前 0.7）。

### `VoidColor` / `VoidElement` / `VoidPalette`

- `VoidColor.Color = [r,g,b,w]`，当前 `[1,1,1,0]`。
  - `w > 0.5`：**四色量化**（按源像素色相分到 `VoidElement` 的橙 `LavaColor` / 蓝 `WaterColor` / 绿 `GreenColor`，不满足 `VoidPalette = [色相容差, 最低饱和度, 最低亮度, 保留]` 阈值则画成 `Color.rgb` 白色）。
  - `w <= 0.5`：关闭四色量化，取原图像素色并**把亮度拉满**（保持色相/饱和度，最大通道归一化到 1；纯黑用 `Color.rgb`）。
- 想恢复四色映射：把 `Color` 第四个数改回 `1.0`。

### 调试档 `Config.w`

| 值 | 显示 |
|---|---|
| 0 | 正常效果 |
| 1 | 包状态（绿=有 carrier / 红=无） |
| 2 | yaw / pitch |
| 3 | 原始深度 |
| 4 | 进度 + 扫描线 + 淡出 |
| 5 | `inScan`(R) / `linePassed`(G) / `visibleAtScan`(B) 各 0.5 灰度（灰白=全通过；红缺=视锥外或超 128；绿缺=未扫到；蓝缺=扫描深度快照不匹配） |
| 6 | 跳过遮挡测试 + 不抽稀（看全部原始格子点） |
| 7 | 扫描深度 `sz / 128` 灰度（远亮近暗） |
| 8 | 掠射 `cosInc` 灰度（1=正对，0=掠射） |

## 文件说明

资源包 `LidarResourcePack/`：

| 路径 | 作用 |
|---|---|
| `assets/lr/post_effect/void_anchor.json` | 6 趟后处理链：scan → blit → capture → blit → main → blit；定义所有 uniform |
| `assets/lr/shaders/post/void_anchor.fsh` | 主 pass：扫描视锥 / 深度快照遮挡 / 抽稀 / 颜色 / 调试点 |
| `assets/lr/shaders/post/void_anchor_scan.fsh` | 扫描状态（7×1 persistent）：相机位置/yaw/pitch/tanHalf、开始时间、初始化标记 |
| `assets/lr/shaders/post/void_anchor_capture.fsh` | 扫描深度快照（RG 16-bit 存 `z / maxDepth`） |
| `assets/lr/textures/effect/bluenoise.png` | 256×256 blue-noise 排序贴图（RG = 16-bit rank，R 高字节 G 低字节） |
| `assets/minecraft/shaders/core/item.vsh` / `item.fsh` | core item 补丁：识别 `shader:carrier` 的 marker，把相机 yaw/pitch/tanHalf 写到屏幕顶行像素 6–9 |
| `assets/shader/items/carrier.json`、`models/item/carrier.json`、`textures/block/carrier.png` | carrier 物品模型/贴图（marker 识别用） |

数据包 `LidarDataPack/`：

| 路径 | 作用 |
|---|---|
| `data/minecraft/tags/function/load.json`、`tick.json` | 注册 `shader:load` / `shader:tick` |
| `data/shader/function/enable.mcfunction` | 给玩家挂 `shadervoid`、生成 carrier、`posteffect add @s lr:void_anchor` |
| `data/shader/function/disable.mcfunction` | 移除 effect / tag / 最近的 carrier |
| `data/shader/function/tick.mcfunction` | 为 `shadervoid` 玩家每 tick 把 carrier 放到眼前 1 格 |
| `data/shader/function/carrier/spawn.mcfunction` | 生成 `item_display` carrier（`view_range=64`, `billboard=fixed`, 大包围盒防止转头被剔除） |

## 已知限制 / 注意

- **扫描快照每 6 秒才按当前相机位姿重抓一次**：移动/转头后的几秒内，新视野若在旧扫描视锥/遮挡之外会暂时没有点，等到下一次重扫恢复。站定效果最完整。
- 最大扫描 128 格；更远没有点（`Scan.y` 可以调大，但 16-bit 扫描深度精度和渲染距离是上限）。
- 只对**深度缓冲可见的表面**出点；被遮挡的背面不出点。扫描深度快照存在时，与该快照不一致的面也会被剔除。
- 世界空间格子 + 屏幕抽稀的固有折中：格子屏幕面积很小或掠射时只能逐格 hash 随机（世界锚定、屏幕均匀二者在次像素格子上不可兼得）；格子够大时用世界 blue-noise，均匀且无规则点阵。
- `core/item.vsh` / `item.fsh` 是全局补丁（所有物品渲染都走它）；和其他覆盖 item core shader 的资源包不能同时生效（列表最上面的生效）。本包只识别自己的 scan carrier marker（B=240/A=248，magic `SCA`）。
- MC 升级后如果 `item.vsh` / `item.fsh` 有改动，需要重新对照原版适配；`pack.mcmeta` 的格式号也要同步改。
- 这是纯视觉后处理，不接入任何游戏逻辑 / 计分板。
