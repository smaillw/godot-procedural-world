extends SceneTree
## 三视角验收探针：确认 PlayerModel 是否挂上、屏幕上投影在哪、相机档位/位置。

var _w: Node = null
var _frames := 0

func _initialize() -> void:
	var ps := load("res://scenes/world.tscn") as PackedScene
	_w = ps.instantiate()
	root.add_child(_w)
	_frames = 0

func _process(_d: float) -> bool:
	_frames += 1
	if _frames < 900:
		return false
	var p := _w.get_node_or_null("Player") as Node3D
	print("PROBE player=", p)
	if p != null:
		print("PROBE player.pos=", p.global_position)
		var pm := p.get_node_or_null("PlayerModel")
		print("PROBE PlayerModel=", pm)
		if pm != null:
			print("PROBE PlayerModel.visible=", pm.visible, " children=", pm.get_child_count())
			for ch in pm.get_children():
				if ch is MeshInstance3D:
					var m := ch as MeshInstance3D
					var aabb := AABB()
					if m.mesh != null:
						aabb = m.mesh.get_aabb()
					print("PROBE   mesh_aabb=", aabb)
			print("PROBE PlayerModel.global=", (pm as Node3D).global_position)
	var iso := _w.get_node_or_null("IsoCamera")
	if iso != null:
		print("PROBE iso.mode=", iso.get("mode"), " yaw=", iso.get("yaw_deg"),
			" look_pitch=", iso.get("look_pitch"))
	var cam := root.get_viewport().get_camera_3d()
	if cam != null:
		print("PROBE cam=", cam.name, " pos=", cam.global_position, " fov=", cam.fov,
			" current=", cam.current)
		if p != null:
			print("PROBE player_on_screen=", cam.unproject_position(p.global_position))
	quit(0)
	return true
