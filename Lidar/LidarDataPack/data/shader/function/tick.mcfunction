# 只为打了 shadervoid 的玩家维护 carrier
# carrier 放在眼前 1 格，大包围盒保证转头时仍在渲染
execute as @a[tag=shadervoid] at @s anchored eyes positioned ^ ^ ^1 unless entity @e[tag=shadercarrier,distance=..2] run function shader:carrier/spawn
execute as @a[tag=shadervoid] at @s anchored eyes positioned ^ ^ ^1 run tp @e[tag=shadercarrier,distance=..4,sort=nearest,limit=1] ~ ~ ~
