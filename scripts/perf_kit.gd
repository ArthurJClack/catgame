class_name PerfKit
extends RefCounted
## frame rate helpers, from what perflab.tscn measured (scripts/perf_lab.gd):
##   - shadows were 2/3 of all draw calls: every toe, whisker and pebble was drawn again into each
##     shadow split. trim() / tune_level() stop the tiny stuff casting and hide small things far away
##   - the desert / mountain drew ~1200 separate boxes (9 M triangles a frame with shadows):
##     merge() glues static meshes that share a material into one mesh per CELL m tile
##   - cats and animals nobody is near don't need 144 poses a second: lod_interval()
## `CAT_OFF=perf` (or PerfKit.on = false before the level is built) turns all of it off for
## before / after numbers.

const CELL := 24.0

static var on := true
static var _env_read := false


static func active() -> bool:
	if not _env_read:
		_env_read = true
		if "perf" in OS.get_environment("CAT_OFF").split(","):
			on = false
	return on


## the sides of a mesh instance's box in world scale (rest pose): x longest, y middle, z shortest
static func _sides(g: GeometryInstance3D) -> Vector3:
	var s := g.get_aabb().size * g.global_transform.basis.get_scale().abs()
	var a := [s.x, s.y, s.z]
	a.sort()
	return Vector3(a[2], a[1], a[0])


## one animal / cat made of lots of little parts (call once it is in the tree and built):
## parts under `tiny` m long, or thinner than a pencil lead (whiskers), stop casting shadows, and
## with far > 0 the whole thing stops being drawn past `far` m
static func trim(root: Node, far := 0.0, tiny := 0.04) -> void:
	if not active():
		return
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		if not (n is GeometryInstance3D):
			continue
		var g := n as GeometryInstance3D
		if far > 0.0 and g.visibility_range_end <= 0.0:
			g.visibility_range_end = far
			g.visibility_range_end_margin = 2.0
		if g.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON:
			var sd := _sides(g)
			if sd.x < tiny or sd.y < 0.006:
				g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				g.set_meta("tiny", true)


## the loose props of a level (whatever wasn't merged): pebble sized things cast no shadow, and
## small things stop drawing at a distance that grows with their size (a 10 cm mushroom at 30 m,
## a 1 m crate at 150 m). anything with a range already keeps it
static func tune_level(root: Node, tiny := 0.06, per_m := 150.0, near := 30.0) -> void:
	if not active():
		return
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is CatRig or n is CharacterBody3D or n is MultiMeshInstance3D:
			continue   # cats and animals look after themselves
		for c in n.get_children():
			stack.append(c)
		if not (n is MeshInstance3D) or (n as MeshInstance3D).mesh == null:
			continue
		var g := n as MeshInstance3D
		var sd := _sides(g)
		# (pebble sized, or small and wafer thin: a burrow's dirt ring, a coin, a leaf)
		if g.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON and (sd.x < tiny or (sd.x < 0.3 and sd.z < 0.02)):
			g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if g.visibility_range_end <= 0.0 and sd.x < 2.0:
			g.visibility_range_end = maxf(near, sd.x * per_m)
			g.visibility_range_end_margin = 3.0


## merges the static meshes of a built level: every MeshInstance3D that is the child of a plain
## (no script) body / node sitting directly under `lv`, unscaled, with a material override, goes
## into one mesh per material per CELL x CELL m tile. colliders and the bodies stay where they
## are. things built under their own parent (a windmill wheel, a door) are left alone, so anything
## that has to move just needs a parent of its own. returns [meshes before, meshes after]
static func merge(lv: Node3D, max_size := 40.0) -> Array:
	if not active():
		return [0, 0]
	var groups := {}
	var inv := lv.global_transform.affine_inverse()
	for p in lv.get_children():
		if p.get_script() != null or not (p.get_class() == "StaticBody3D" or p.get_class() == "Node3D"):
			continue
		for c in p.get_children():
			if c.get_class() != "MeshInstance3D" or c.get_script() != null or c.get_child_count() > 0:
				continue
			var mi := c as MeshInstance3D
			if mi.mesh == null or mi.material_override == null or not mi.visible or not (p as Node3D).visible:
				continue
			if mi.mesh.get_surface_count() != 1 or mi.visibility_range_end > 0.0 or mi.get_meta_list().size() > 0:
				continue
			var xf := inv * mi.global_transform
			var sc := xf.basis.get_scale()
			if absf(sc.x - 1.0) > 0.001 or absf(sc.y - 1.0) > 0.001 or absf(sc.z - 1.0) > 0.001:
				continue
			var box := xf * mi.get_aabb()
			if box.size.length() > max_size:
				continue
			var ctr := box.get_center()
			var key := [mi.material_override.get_instance_id(), mi.cast_shadow, mi.layers, floori(ctr.x / CELL), floori(ctr.z / CELL)]
			if not groups.has(key):
				groups[key] = []
			groups[key].append([mi, xf])
	var before := 0
	var after := 0
	for key in groups:
		var list: Array = groups[key]
		if list.size() < 2:
			continue
		var st := SurfaceTool.new()
		var first: MeshInstance3D = list[0][0]
		for e in list:
			st.append_from((e[0] as MeshInstance3D).mesh, 0, e[1])
		var out := MeshInstance3D.new()
		out.mesh = st.commit()
		out.material_override = first.material_override
		out.cast_shadow = first.cast_shadow
		out.layers = first.layers
		out.name = "Merged_%d_%d_%d" % [key[3], key[4], after]
		lv.add_child(out)
		for e in list:
			(e[0] as Node).get_parent().remove_child(e[0])
			(e[0] as Node).free()
		before += list.size()
		after += 1
	return [before, after]


## how long (s) an animated thing can go between poses: 0 = every frame near the camera, slower
## further off, slowest behind the camera's back. `size` = how big it is next to a cat (1.0)
static func lod_interval(vp: Viewport, at: Vector3, size := 1.0) -> float:
	if not active() or vp == null:
		return 0.0
	var cam := vp.get_camera_3d()
	if cam == null:
		return 0.0
	var off := at - cam.global_position
	var d := off.length() / size
	if d < 5.0:
		return 0.0
	# (behind the camera only the shadow can still show)
	if off.dot(cam.global_transform.basis.z) > 1.0:
		return 0.066
	return 0.0 if d < 9.0 else (0.022 if d < 18.0 else 0.04)
