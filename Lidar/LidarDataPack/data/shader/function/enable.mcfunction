# 给当前玩家启用世界空间扫描
tag @s add shadervoid
execute at @s anchored eyes positioned ^ ^ ^1 unless entity @e[tag=shadercarrier,distance=..2] run function shader:carrier/spawn
posteffect add @s lr:void_anchor
