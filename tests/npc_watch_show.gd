extends SceneTree
## films a farm cat being walked round by another cat (npc_cat.gd "watching"), for before / after:
##   xvfb-run -a godot --path . --rendering-driver opengl3 --rendering-method gl_compatibility --resolution 960x540 \
##     --write-movie out/f.png --fixed-fps 30 --script res://tests/npc_watch_show.gd [-- --old]
## --old = watch off (the cat only glances about at random, as before)

var npc: NpcCat
var vis: Node3D
var vrig: CatRig
var t := 0.0
const LEN := 15.0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.62, 0.74, 0.86)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.82, 0.85, 0.9)
	env.ambient_light_energy = 0.45
	we.environment = env
	world.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(-0.85, 0.6, 0)
	sun.light_energy = 0.9
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 12.0
	world.add_child(sun)
	var body := StaticBody3D.new()
	world.add_child(body)
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(30, 1, 30)
	cs.shape = bs
	cs.position.y = -0.5
	body.add_child(cs)
	var mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(30, 30)
	mi.mesh = pm
	mi.material_override = LowPoly.mat(Color(0.33, 0.45, 0.26), 0.95)
	body.add_child(mi)

	npc = NpcCat.new()
	npc.fur = Color(0.72, 0.5, 0.28)
	npc.fur_dark = Color(0.5, 0.3, 0.14)
	npc.pattern = "tabby"
	npc.socks = false
	npc.eye = Color(0.35, 0.75, 0.9)
	world.add_child(npc)
	npc.watch = not ("--old" in OS.get_cmdline_user_args())
	npc.play = false
	npc.rng.seed = 5
	npc.state = "idle"
	npc.state_t = 30.0

	vis = Node3D.new()
	vis.add_to_group("cat")
	world.add_child(vis)
	vrig = CatRig.new()
	vrig.style = "block_black" if CatRig.STYLES.has("block_black") else "block"
	vis.add_child(vrig)

	var cam := Camera3D.new()
	cam.fov = 44.0
	world.add_child(cam)
	cam.global_position = Vector3(1.15, 1.3, -1.9)
	cam.look_at(Vector3(0, 0.12, 0.15), Vector3.UP)
	cam.current = true
	var lab := Label.new()
	lab.text = "before: glances about at random" if not npc.watch else "after: ears, then head, then body follow the other cat"
	lab.add_theme_font_size_override("font_size", 26)
	lab.add_theme_color_override("font_outline_color", Color.BLACK)
	lab.add_theme_constant_override("outline_size", 8)
	lab.position = Vector2(24, 18)
	var cl := CanvasLayer.new()
	cl.add_child(lab)
	root.add_child(cl)
	_place(0.0)
	process_frame.connect(_tick)


## the visitor's path: walks an arc across the front, trots round behind, stops there, comes
## back round and sits close in front
func _path(tt: float) -> Vector3:
	var a := 0.0
	var r := 1.25
	if tt < 4.0:
		a = lerpf(-1.9, 1.2, tt / 4.0)                    # across the front, left to right
	elif tt < 6.5:
		a = lerpf(1.2, 3.3, (tt - 4.0) / 2.5)             # round behind
	elif tt < 9.5:
		a = 3.3                                            # stands behind
	elif tt < 12.5:
		a = lerpf(3.3, 6.1, smoothstep(0.0, 1.0, (tt - 9.5) / 3.0))   # on round to the front
		r = lerpf(1.25, 0.75, smoothstep(0.0, 1.0, (tt - 9.5) / 3.0))
	else:
		a = 6.1
		r = 0.75
	return Vector3(sin(a) * r, 0.0, -cos(a) * r)


func _place(dt: float) -> void:
	var p := _path(t)
	var v := (p - vis.global_position) / dt if dt > 0.0 else Vector3.ZERO
	vis.global_position = p
	if v.length() > 0.05:
		vis.rotation.y = lerp_angle(vis.rotation.y, atan2(-v.x, -v.z), clampf(dt * 8.0, 0.0, 1.0))
	vrig.drive_velocity = v
	vrig.on_floor = true
	vrig.sit = move_toward(vrig.sit, 1.0 if t > 13.0 else 0.0, dt * 2.0)


func _tick() -> void:
	var dt := 1.0 / 30.0
	t += dt
	_place(dt)
	if npc.state == "move":
		npc.state = "idle"       # (it stays put for the film)
		npc.state_t = 30.0
	if t > LEN:
		quit()
