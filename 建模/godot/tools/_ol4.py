import io
p=r"D:\游戏\建模\godot\scenes\world.tscn"
s=io.open(p,encoding="utf-8").read()
s=s.replace('script = ExtResource("12")\n','script = ExtResource("12")\ndebug_full = 1.0\n')
io.open(p,"w",encoding="utf-8",newline="").write(s)
print("DBG on")
