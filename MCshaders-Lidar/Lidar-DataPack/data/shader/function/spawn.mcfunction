# 在玩家当前位置生成 carrier。
# width/height 故意放大：core shader 会把几何体重定位到屏幕顶行，
# 但实体本身仍要过视锥剔除；大包围盒保证玩家任意转头时它都还在渲染。
summon minecraft:item_display ~ ~ ~ {Tags:["shadercarrier"],width:32f,height:32f,view_range:64f,billboard:"fixed",item:{id:"minecraft:stone",count:1,components:{"minecraft:item_model":"shader:carrier"}}}
