import io,time,shutil
p=r"D:\游戏\建模\godot\scripts\world_gen.gd"
shutil.copy2(p,p+".bak-water1-"+time.strftime("%Y%m%d-%H%M%S"))
s=io.open(p,encoding="utf-8").read()
old_uni = 'uniform float base_alpha : hint_range(0.0, 1.0) = 0.62;'
new_uni = old_uni + '\nuniform float river_zc = -21.0;   // 河心 z（由 RIVER_Z0/RIVER_Z1 注入，勿手改）\nuniform float river_half = 5.0;   // 河半宽'
old_d = 'float dmix = clamp(abs(wpos.z + 31.0) / 7.0, 0.0, 1.0);'
new_d = 'float dmix = 1.0 - clamp(abs(wpos.z - river_zc) / river_half, 0.0, 1.0);'
old_r = '\tvar m := ShaderMaterial.new()\n\tm.shader = sh\n\treturn m'
new_r = ('\tvar m := ShaderMaterial.new()\n\tm.shader = sh\n'
         '\tm.set_shader_parameter("river_zc", (RIVER_Z0 + RIVER_Z1) * 0.5)\n'
         '\tm.set_shader_parameter("river_half", absf(RIVER_Z1 - RIVER_Z0) * 0.5)\n'
         '\treturn m')
log=[]
for a,b,tag in ((old_uni,new_uni,"uniform"),(old_d,new_d,"dmix"),(old_r,new_r,"param")):
    n=s.count(a)
    if n==1:
        s=s.replace(a,b); log.append("OK   %s"%tag)
    else:
        log.append("FAIL %s count=%d"%(tag,n))
io.open(p,"w",encoding="utf-8",newline="").write(s)
io.open(r"D:\游戏\建模\_work\w2\water1.txt","w",encoding="utf-8").write("\n".join(log))
print("\n".join(log))
