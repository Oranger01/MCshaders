# 关闭效果并清理 carrier
posteffect remove @s lidar:void_anchor
tag @s remove shadervoid
execute at @s anchored eyes positioned ^ ^ ^1 run kill @e[tag=shadercarrier,distance=..4,sort=nearest,limit=1]
