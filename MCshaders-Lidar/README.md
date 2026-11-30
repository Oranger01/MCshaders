# Lidar · 世界空间扫描（Minecraft Java 26.3）
一个把画面变成世界空间点云扫描的效果：扫描线扫过之后，点固定在世界坐标上；转动/移动后，扫过的表面仍然有点，没扫到的表面不会出点。

**资源包Lidar-ResourcePack和数据包Lidar-DataPack必须同时安装并启用。**
1. 启用效果：
   /function shader:enable
2. 关闭效果：
   /function shader:disable

# 注意
- 本资源包覆盖 `assets/minecraft/shaders/core/item.{vsh,fsh}`。
- 效果会用屏幕顶行像素传输相机数据。
- 点色量化为白 / 橙 / 蓝 / 绿。

# 调参
编辑资源包里的 `assets/lidar/post_effect/void_anchor.json`，改完按 **F3+T** 重载资源包：

| 参数 | 当前值 | 含义 |
| `VoidAnchorScan` | `[1.0, 40.0, 0.05, 0.45]` | 扫描时长 1s / 最大深度 40 格 / 近平面 / 扫描线强度 |
| `VoidAnchorConfig` | `[0.5, 2.5, 0.80, 0.0]` | 固定格子 0.5 格 / 点半径 2.5px / 32 格起淡出（40格的0.8倍） / 调试档（仅调试用） |
| `VoidAnchorInit` | `[6.0, 1.0, 5.0, 0.5]` | 周期 6s / 淡出 1s / 5s 起淡出 / 遮挡容差 |

*调试档：`VoidAnchorConfig.调试档 = 1` 包状态 / `2` yaw-pitch / `3` 原始深度 / `4` 进度 / `5` 扫描面判定 / `6` 跳过遮挡测试。正常用 0。
