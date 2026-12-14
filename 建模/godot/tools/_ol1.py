import io,shutil,time,re
p=r"D:\游戏\建模\godot\scenes\world.tscn"
shutil.copy2(p,p+".bak-outline-"+time.strftime("%Y%m%d-%H%M%S"))
s=io.open(p,encoding="utf-8").read()
# 1) load_steps 16 -> 18 (多 1 ext_resource + 1 node 不占 steps，保守 +2)
s=s.replace("load_steps=16","load_steps=18",1)
# 2) 加 ext_resource
old='[ext_resource type="Script" path="res://scripts/play/hud.gd" id="11"]'
new=old+'\n[ext_resource type="Script" path="res://scripts/outline_pass.gd" id="12"]'
assert s.count(old)==1
s=s.replace(old,new,1)
# 3) 末尾加节点
s=s.rstrip("\n")+'\n\n[node name="OutlinePass" type="MeshInstance3D" parent="."]\nscript = ExtResource("12")\n'
io.open(p,"w",encoding="utf-8",newline="").write(s)
print("OK")
