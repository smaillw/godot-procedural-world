import io,time,shutil
p=r"D:\游戏\建模\godot\scenes\world.tscn"
shutil.copy2(p,p+".bak-free1-"+time.strftime("%Y%m%d-%H%M%S"))
s=io.open(p,encoding="utf-8").read()
edits=[("light_angular_distance = 0.85","light_angular_distance = 0.25"),
       ("directional_shadow_blur = 1.7","directional_shadow_blur = 0.8"),
       ("ssil_enabled = true","ssil_enabled = false"),
       ("ssr_enabled = true","ssr_enabled = false")]
log=[]
for a,b in edits:
    if a in s:
        s=s.replace(a,b,1); log.append("OK   %-42s -> %s"%(a,b))
    else: log.append("MISS "+a)
io.open(p,"w",encoding="utf-8",newline="").write(s)
io.open(r"D:\游戏\建模\_work\w2\free1.txt","w",encoding="utf-8").write("\n".join(log))
print("\n".join(log))
