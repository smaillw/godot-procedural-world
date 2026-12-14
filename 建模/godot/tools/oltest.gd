extends Node3D
func _ready() -> void:
	var cam := Camera3D.new()
	cam.position = Vector3(0.0, 1.6, 3.2)
	cam.look_at_from_position(cam.position, Vector3(0.0, 0.6, 0.0))
	add_child(cam)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(1.2, 1.2, 1.2)
	mi.mesh = bm
	mi.position = Vector3(0.0, 0.6, 0.0)
	add_child(mi)
	var gm := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(20.0, 20.0)
	gm.mesh = pm
	add_child(gm)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-50.0, -30.0, 0.0)
	add_child(light)
	var cl := CanvasLayer.new()
	add_child(cl)
	var cr := ColorRect.new()
	cr.set_anchors_preset(Control.PRESET_FULL_RECT)
	var m := ShaderMaterial.new()
	m.shader = load("res://shaders/ol_depthtest.gdshader")
	cr.material = m
	cl.add_child(cr)
