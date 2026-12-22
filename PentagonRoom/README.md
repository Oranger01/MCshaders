# PentagonRoom · 正五边形房间

一个 Minecraft **资源包**：把方形房间的地形顶点做径向映射，视觉上变成一个**正五边形房间**（五个 108° 角、直线墙、纹理径向拉伸）。碰撞和实际方块仍是原来的方形。

## 环境要求

- **Minecraft Java 26.3**
- 把 `PentagonRoom` 文件夹（或打包成的 zip）放进 `.minecraft/resourcepacks/`，在资源包界面**只启用它**即可。
- **必须禁用 Sodium**（以及 Iris 的地形覆盖）：Sodium 不支持资源包替换地形 shader。

## 建造房间

shader 里的房间坐标是**硬编码**的，需要按下面的位置建房：
- 中心 `(0, 202, 0)`；内部 30×30（`x/z ∈ [-15, 14]`）
- 方块跨度 `x/z ∈ [-16, 15]`（32×32，中心 0）；包围盒 `ROOM_HX = ROOM_HZ = 16.1` 覆盖墙体
- 地板 `y = 199`；墙在 `x/z = -16` 与 `15`，高 5 格；天花板 `y = 205`

建房指令  位置(0, 200, 0)

/fill -17 198 -17 17 206 17 minecraft:air

/fill -16 199 -16 15 199 15 minecraft:snow_block

/fill -16 205 -16 15 205 15 minecraft:light

/fill -16 200 -16 -12 204 -16 minecraft:red_concrete

/fill -11 200 -16 10 204 -16 minecraft:yellow_concrete

/fill 11 200 -16 15 204 -16 minecraft:lime_concrete

/fill 15 200 -15 15 204 4 minecraft:lime_concrete

/fill 15 200 5 15 204 15 minecraft:light_blue_concrete

/fill 0 200 15 14 204 15 minecraft:light_blue_concrete

/fill -16 200 15 -1 204 15 minecraft:purple_concrete

/fill -16 200 5 -16 204 14 minecraft:purple_concrete

/fill -16 200 -15 -16 204 4 minecraft:red_concrete

## 效果说明

- 玩家站在房间内时，看到的是正五边形房间；五个新角落在原方形墙上的位置，原方形四角变成五边形边上的平滑点。
- **墙是直的**，但纹理/方块会沿径向拉伸；这是映射的固有结果。
- 五边形按「包住原方形」缩放，玩家不会走出视觉房间。
- 只变形**方块地形**；实体、物品、粒子不参与变形；碰撞仍是原方形（小范围走动没问题，贴墙可能穿视）。
- 室内光照默认走原版光图（`ROOM_FULLBRIGHT = false`、`ROOM_FLAT_LIGHT = true`：只用光图、去掉烘焙 AO/面明暗，避免墙角阴影）；可自行改顶部开关。

## 可调参数（`assets/minecraft/shaders/core/terrain.vsh` 顶部）

| 常量 | 默认 | 作用 |
|---|---|---|
| `PENT_RADIUS` | `28.0` | 五边形外接圆半径。28 刚好包住源方形；**别低于约 27.7**，否则玩家会走出视觉房间 |
| `PENT_ROT_DEG` | `90.0` | 一个顶点的方位角（90 = +Z，面朝 +Z 时正对顶点） |
| `PENT_SOURCE_HALF` | `16.0` | 源方形半宽（取方块外沿 16，覆盖地板/墙面） |
| `ROOM_CX/CY/CZ` | `0 / 202 / 0` | 房间中心（改位置时与建房坐标一起改） |
| `ROOM_HX/HY/HZ` | `16.1 / 3.6 / 16.1` | 变形包围盒半尺寸（需盖住墙体） |
| `ROOM_FULLBRIGHT` | `false` | 盒内强制固定全亮（会保留 `Color` 的烘焙 AO/面明暗） |
| `ROOM_FLAT_LIGHT` | `true` | 盒内只用光图（`sample_lightmap`），去掉 AO/面明暗 |
| `DEBUG_TINT_ALL` / `DEBUG_TINT_ROOM` | `false` | 调试染色 |

改完资源包重新加载（F3+T）或重启游戏生效。

## 已知限制 / 注意

- **Sodium / Iris**：Sodium 有自己的地形着色管线，资源包的 `terrain.vsh` 不会生效（即使 Iris 的 shaderpack 关着也一样）；测试时请禁用 Sodium。
- 只处理地形；玩家身体、碰撞箱、实体、掉落物、粒子都还是原版的方形空间。
- 光照不会跟着几何变形（方块没有 Normal 输入，光照/AO 已烘进顶点颜色），所以用 `ROOM_FLAT_LIGHT` 去掉烘焙明暗；放光源方块可以改光图但改不了烘焙 AO。
- MC 升级后原版 `terrain.vsh` 可能变动，需要重新对照适配本文件；`pack.mcmeta` 的 `min_format`/`max_format` 也要同步改。
