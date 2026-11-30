extends Node
## perf lab: loads a level and measures what a frame costs.
##   godot --headless --fixed-fps 60 --path . res://perflab.tscn -- --scene res://forest.tscn [--secs 6] [--warm 90] [--ablate] [--draws]
## headless = script + physics cost only (dummy renderer); run under xvfb for draw calls / primitives.
## prints `PERF <scene> key value` rows. --ablate switches each script's _process / _physics_process
## off for a moment and prints what the frame got cheaper by: a poor man's script profiler.

class Probe extends Node:
	var lab: Node
	var first := false
	func _process(_dt: float) -> void:
		if first: lab.t_p0 = Time.get_ticks_usec()
		else: lab.acc_p += Time.get_ticks_usec() - lab.t_p0
	func _physics_process(_dt: float) -> void:
		if first: lab.t_f0 = Time.get_ticks_usec()
		else:
			lab.acc_f += Time.get_ticks_usec() - lab.t_f0
			lab.ticks += 1

var t_p0 := 0
var t_f0 := 0
var acc_p := 0
var acc_f := 0
var ticks := 0
var scene := "res://main.tscn"
var secs := 6.0
var tag := ""


func _arg(k: String, d: String) -> String:
	var a := OS.get_cmdline_user_args()
	var i := a.find(k)
	return a[i + 1] if i >= 0 and i + 1 < a.size() else d


func _ready() -> void:
	scene = _arg("--scene", scene)
	secs = float(_arg("--secs", "6"))
	tag = scene.get_file().get_basename()
	_run.call_deferred()


func _run() -> void:
	var root := get_tree().root
	get_parent().remove_child(self)
	root.add_child(self)
	var a := Probe.new()
	a.lab = self
	a.first = true
	a.process_priority = -1000000
	a.process_physics_priority = -1000000
	var b := Probe.new()
	b.lab = self
	b.process_priority = 1000000
	b.process_physics_priority = 1000000
	add_child(a)
	add_child(b)
	var t0 := Time.get_ticks_msec()
	get_tree().change_scene_to_file(scene)
	await get_tree().process_frame
	await get_tree().process_frame
	_row("load_ms", Time.get_ticks_msec() - t0)
	for i in int(_arg("--warm", "90")):
		await get_tree().process_frame
	var base := await _sample(int(secs * 60.0))
	_row("frame_ms", base.frame)
	_row("script_ms_per_frame", base.script)
	_row("script_process_ms", base.proc)
	_row("script_physics_ms_per_tick", base.phys)
	_row("physics_ticks_per_frame", base.tpf)
	_row("nodes", Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	_row("objects", Performance.get_monitor(Performance.OBJECT_COUNT))
	_row("draw_calls", base.draws)
	_row("render_objects", base.robj)
	_row("primitives", base.prims)
	_row("physics_active", Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS))
	_row("collision_pairs", Performance.get_monitor(Performance.PHYSICS_3D_COLLISION_PAIRS))
	_row("video_mem_mb", Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0)
	_census()
	if "--draws" in OS.get_cmdline_user_args():
		await _draws(base)
	if "--ablate" in OS.get_cmdline_user_args():
		await _ablate(base)
	get_tree().quit()


func _row(k: String, v: float) -> void:
	print("PERF %s %s %.3f" % [tag, k, v])


func _sample(frames: int) -> Dictionary:
	acc_p = 0
	acc_f = 0
	ticks = 0
	var dr := 0.0
	var ro := 0.0
	var pr := 0.0
	var t0 := Time.get_ticks_usec()
	for i in frames:
		await get_tree().process_frame
		dr += Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
		ro += Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)
		pr += Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)
	var f := float(frames)
	return {
		"frame": (Time.get_ticks_usec() - t0) / 1000.0 / f,
		"proc": acc_p / 1000.0 / f,
		"phys": acc_f / 1000.0 / maxf(ticks, 1),
		"tpf": ticks / f,
		"script": (acc_p + acc_f) / 1000.0 / f,
		"draws": dr / f, "robj": ro / f, "prims": pr / f,
	}


func _by_script() -> Dictionary:
	var out := {}
	var stack: Array[Node] = [get_tree().root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.push_back(c)
		if n == self or n.get_parent() == self:
			continue
		if not (n.is_processing() or n.is_physics_processing()):
			continue
		var s: Script = n.get_script()
		var k: String = s.resource_path.get_file() if s and s.resource_path != "" else ("<" + n.get_class() + ">")
		if s and s.resource_path == "" and s.get_base_script():
			k = s.get_base_script().resource_path.get_file() + ":inner"
		if not out.has(k):
			out[k] = []
		out[k].append(n)
	return out


func _census() -> void:
	var kinds := {}
	var stack: Array[Node] = [get_tree().root]
	var lights := 0
	var shadow_lights := 0
	var mats := {}
	var meshes := {}
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.push_back(c)
		kinds[n.get_class()] = kinds.get(n.get_class(), 0) + 1
		if n is Light3D:
			lights += 1
			if n.shadow_enabled:
				shadow_lights += 1
		if n is MeshInstance3D and n.mesh:
			meshes[n.mesh.get_rid()] = true
			for i in n.mesh.get_surface_count():
				var m: Material = n.get_active_material(i)
				if m:
					mats[m.get_rid()] = true
	_heavy()
	var ks := kinds.keys()
	ks.sort_custom(func(x, y): return kinds[x] > kinds[y])
	var top := ""
	for k in ks.slice(0, 12):
		top += "%s=%d " % [k, kinds[k]]
	print("PERF %s census %s" % [tag, top])
	_row("lights", lights)
	_row("shadow_lights", shadow_lights)
	_row("unique_meshes", meshes.size())
	_row("unique_materials", mats.size())


func _ablate(_base: Dictionary) -> void:
	var groups := _by_script()
	var rows := []
	for k in groups:
		var ns: Array = groups[k]
		var on := 0.0
		var off := 0.0
		# on / off / on / off: slow drift of the scene (animals waking up) cancels out
		for rep in 3:
			on += (await _sample(20)).script
			var st := []
			for n in ns:
				if is_instance_valid(n):
					st.append([n, n.is_processing(), n.is_physics_processing()])
					n.set_process(false)
					n.set_physics_process(false)
			off += (await _sample(20)).script
			for e in st:
				if is_instance_valid(e[0]):
					e[0].set_process(e[1])
					e[0].set_physics_process(e[2])
			await get_tree().process_frame
		rows.append([k, ns.size(), (on - off) / 3.0])
	rows.sort_custom(func(x, y): return x[2] > y[2])
	for r in rows.slice(0, 25):
		print("PERF %s ablate %-28s n=%-4d saves %.3f ms/frame" % [tag, r[0], r[1], r[2]])


func _tris(m: Mesh) -> int:
	var t := 0
	for i in m.get_surface_count():
		if m is ArrayMesh:
			var il: int = (m as ArrayMesh).surface_get_array_index_len(i)
			t += (il if il > 0 else (m as ArrayMesh).surface_get_array_len(i)) / 3
		else:
			var a := m.surface_get_arrays(i)
			t += ((a[Mesh.ARRAY_INDEX] as PackedInt32Array).size() if a[Mesh.ARRAY_INDEX] != null else (a[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()) / 3
	return t


## the heaviest things to draw: triangles by who made them (script of the nearest scripted parent, or node name)
func _heavy() -> void:
	var by := {}
	var total := 0
	var stack: Array[Node] = [get_tree().root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.push_back(c)
		var t := 0
		if n is MeshInstance3D and n.mesh:
			t = _tris(n.mesh)
		elif n is MultiMeshInstance3D and n.multimesh and n.multimesh.mesh:
			var mm: MultiMesh = n.multimesh
			t = _tris(mm.mesh) * (mm.visible_instance_count if mm.visible_instance_count >= 0 else mm.instance_count)
		if t == 0:
			continue
		var k := _owner(n)
		if not by.has(k):
			by[k] = [0, 0]
		by[k][0] += t
		by[k][1] += 1
		total += t
	_row("scene_triangles", total)
	var ks := by.keys()
	ks.sort_custom(func(x, y): return by[x][0] > by[y][0])
	for k in ks.slice(0, 10):
		print("PERF %s heavy %-40s n=%-5d tris=%d" % [tag, k, by[k][1], by[k][0]])


## who made a mesh: the nearest parent with a script (an animal, the cat) + its own name
func _owner(n: Node) -> String:
	var k := String(n.name).rstrip("0123456789_@-")
	if k == "" or k == "MeshInstance3D" or k == "MultiMeshInstance3D":
		k = n.get_class()
	var a := n.get_parent()
	while a and a != get_tree().root:
		var sc: Script = a.get_script()
		if sc and sc.resource_path != "":
			return sc.resource_path.get_file() + " > " + k
		a = a.get_parent()
	return k


## `--draws`: where the draw calls go. shadows off, then each owner's meshes hidden in turn
func _draws(base: Dictionary) -> void:
	var lights := []
	for l in get_tree().root.find_children("*", "Light3D", true, false):
		if (l as Light3D).shadow_enabled:
			lights.append(l)
			(l as Light3D).shadow_enabled = false
	var s := await _sample(3)
	print("PERF %s draws shadows cost %d of %d draw calls, %d of %d primitives" % [tag, base.draws - s.draws, base.draws, base.prims - s.prims, base.prims])
	for l in lights:
		(l as Light3D).shadow_enabled = true
	var by := {}
	for n in get_tree().root.find_children("*", "GeometryInstance3D", true, false):
		if (n as GeometryInstance3D).visible:
			var k := _owner(n)
			if not by.has(k):
				by[k] = []
			by[k].append(n)
	var rows := []
	for k in by:
		if (by[k] as Array).size() < 8:
			continue
		for n in by[k]:
			n.visible = false
		var h := await _sample(3)
		for n in by[k]:
			n.visible = true
		rows.append([k, (by[k] as Array).size(), base.draws - h.draws, base.prims - h.prims])
	rows.sort_custom(func(x, y): return x[2] > y[2])
	for r in rows.slice(0, 10):
		print("PERF %s draws %-44s n=%-5d draws=%d prims=%d" % [tag, r[0], r[1], r[2], r[3]])
