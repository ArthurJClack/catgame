extends Node3D
## anatomy lab: the real CatPlayer (bot driven) runs a flat floor at walk / trot / gallop speeds and
## its footfalls, joint angles, shoulder blades, spine, head and tail are measured against what
## real cats do (published gait studies, x-ray and treadmill data), the way movelab scores
## speeds and g forces. one row per measurement: value, the real cat band, ok / off.
##
##   godot --headless --fixed-fps 60 --path . res://anatlab.tscn -- --anattest [--only walk,gallop] [--csv f] [--off name,name]
##
## reference (cat, felis catus):
##   halbertsma 1983 (acta physiol scand suppl 521): step cycle T = ~0.52 v^-0.58 s over 0.3-3 m/s;
##     swing ~ 0.11 T + 0.17 s (swing barely shrinks with speed, stance does); trot diagonals in phase
##   goslow, reinking & stuart 1973 (j morphol 141): walking hindlimb ranges ~ hip 40, knee 40, ankle 45 deg
##   english 1978 / miller 1975: forelimb at a walk ~ shoulder 30, elbow 45, wrist 90+ deg (the wrist folds in swing)
##   boczek-funcke et al. 1996 (j anat): the blade swings round a fulcrum near its top border,
##     ~30 deg at a walk; the fulcrum rides up at mid stance, down at mid swing. fischer et al. 2002 (jeb 205):
##     in small mammals the blade gives most of the forelimb's step
##   schilling & hackert 2006 (jeb 209), english 1980: sagittal spine bending is a gallop thing
##     (walk / trot bend sideways); lumbar flex at the end of swing, extend from hind touch down
##   heglund, taylor & mcmahon 1974 (science 186): a ~4 kg animal gallops at ~3.3-4 hz
##   walker et al. 1998 (narrow beam): the tail swings against the body's sideways sway

const LEG := ["LF", "RF", "LH", "RH"]

var player: CatPlayer
var names: Array = []
var scen := {}
var si := -1
var t := 0.0
var m := {}
var rows: Array = []
var csv_path := ""
var show := false
var cam: Camera3D
var caption: Label
var cam_side := 1.0
var _tail_was := true
var results := {}
var m_beam_tsw := []
var m_beam_roll := []
const SETTLE := 1.6   # s to reach speed before measuring

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	process_priority = 100
	var k := args.find("--csv")
	if k >= 0:
		csv_path = args[k + 1]
	show = "--show" in args
	k = args.find("--off")
	if k >= 0:
		for nm in args[k + 1].split(","):
			for fn in ["cat_gait.gd", "cat_rig.gd", "cat_player.gd", "cat_soma.gd"]:
				var sc: Script = load("res://scripts/" + fn)
				if sc.get(nm) != null:
					sc.set(nm, false)
	_tail_was = CatRig.tail_balance
	_build()
	scen = {
		"walk": [5.0, func(_t): return {"move": Vector2(0, 0.3), "pitch": -0.1}],
		"walk_fast": [5.0, func(_t): return {"move": Vector2(0, 0.5), "pitch": -0.1}],
		"trot": [4.5, func(_t): return {"move": Vector2(0, 1.0), "pitch": -0.1}],
		"gallop": [4.0, func(_t): return {"move": Vector2(0, 1.0), "pitch": -0.1, "canter": true}],
		"sprint": [4.0, func(_t): return {"move": Vector2(0, 1.0), "pitch": -0.1, "sprint": true}],
		"beam": [9.0, func(_t): return {"move": Vector2.ZERO, "pitch": -0.1}],
		"beam_no_tail": [9.0, func(_t): return {"move": Vector2.ZERO, "pitch": -0.1}],
		"knead": [6.0, func(_t): return {"move": Vector2.ZERO, "pitch": -0.1}],
		"slink": [5.0, func(_t): return {"move": Vector2(0, 0.5), "pitch": -0.1}],
		"measure": [5.0, func(_t): return {"move": Vector2.ZERO, "pitch": 0.6}],
		"zigzag": [5.0, func(tt): return {"move": Vector2(0, 1.0), "pitch": -0.1, "orb": 0.7 * signf(sin(tt * 2.2))}],
	}
	var only := []
	k = args.find("--only")
	if k >= 0:
		only = Array(args[k + 1].split(","))
	for n in scen:
		if only.is_empty() or n in only:
			names.append(n)
	player = CatPlayer.new()
	k = args.find("--style")
	player.style = args[k + 1] if k >= 0 else "block"
	add_child(player)
	if show:
		# --show: side camera + caption for films (xvfb, --write-movie)
		player.set_third_person(true)
		cam = Camera3D.new()
		cam.fov = 36.0
		cam.near = 0.02
		add_child(cam)
		cam.make_current()
		var cl := CanvasLayer.new()
		add_child(cl)
		caption = Label.new()
		caption.position = Vector2(24, 18)
		caption.add_theme_font_size_override("font_size", 30)
		caption.add_theme_color_override("font_outline_color", Color.BLACK)
		caption.add_theme_constant_override("outline_size", 8)
		cl.add_child(caption)
		k = args.find("--caption")
		if k >= 0:
			caption.set_meta("pre", args[k + 1])
	_next.call_deferred()


func _camera(dt: float) -> void:
	var p := player.global_position
	var nm: String = names[si] if si >= 0 and si < names.size() else ""
	var close := nm in ["knead", "measure", "beam", "beam_no_tail", "slink"]
	var want := p + (Vector3(0.9, 0.25, 0.25) if not close else (Vector3(0.75, 0.22, -0.15) if nm != "beam" and nm != "beam_no_tail" else Vector3(0.05, 0.25, 1.1)))
	if cam.global_position.distance_to(want) > 2.5:
		cam.global_position = want
	cam.global_position = cam.global_position.lerp(want, 1.0 - exp(-5.0 * dt))
	cam.look_at(p + Vector3(0, 0.12, -0.05), Vector3.UP)


func _build() -> void:
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.55, 0.62, 0.7)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.6, 0.62, 0.68)
	env.ambient_light_energy = 0.6
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(-0.85, 0.6, 0.0)
	sun.light_energy = 1.2
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 10.0
	add_child(sun)
	for bx_i in 3:
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		mi.mesh = bm
		var mat := StandardMaterial3D.new()
		mat.albedo_color = [Color(0.62, 0.5, 0.36), Color(0.5, 0.42, 0.34), Color(0.45, 0.45, 0.5)][bx_i]
		mi.material_override = mat
		match bx_i:
			0:
				bm.size = Vector3(60, 1, 200)
				mi.position = Vector3(0, -0.5, -90)
			1:
				bm.size = Vector3(1.5, 0.6, 1.0)
				mi.position = Vector3(-20, 0.3, -1.7)
			2:
				bm.size = Vector3(0.05, 1.0, 4.0)
				mi.position = Vector3(20, 0.5, 0)
		add_child(mi)
	var b := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var bx := BoxShape3D.new()
	bx.size = Vector3(60, 1, 200)
	cs.shape = bx
	b.add_child(cs)
	b.position = Vector3(0, -0.5, -90)
	b.set_meta("surface", "wood")
	add_child(b)
	# a 60 cm high top 1.2 m ahead of the measure spot (x -20)
	var lb := StaticBody3D.new()
	var lcs := CollisionShape3D.new()
	var lbx := BoxShape3D.new()
	lbx.size = Vector3(1.5, 0.6, 1.0)
	lcs.shape = lbx
	lb.add_child(lcs)
	lb.position = Vector3(-20, 0.3, -1.7)
	add_child(lb)
	# a 5 cm beam a metre up (walker et al. 98 used 5.1 cm)
	var bb := StaticBody3D.new()
	var bcs := CollisionShape3D.new()
	var bbx := BoxShape3D.new()
	bbx.size = Vector3(0.05, 1.0, 4.0)
	bcs.shape = bbx
	bb.add_child(bcs)
	bb.position = Vector3(20, 0.5, 0)
	bb.set_meta("surface", "wood")
	add_child(bb)


func _next() -> void:
	if si >= 0:
		_report(names[si])
	si += 1
	if si >= names.size():
		_summary()
		get_tree().quit()
		return
	var nm: String = names[si]
	player.global_position = Vector3(20, 1.02, 0.5) if nm.begins_with("beam") else (Vector3(-20, 0.02, 0) if nm == "measure" else Vector3(0, 0.02, 0))
	CatRig.tail_balance = nm != "beam_no_tail" and _tail_was
	player.rig.balance = 1.0 if nm.begins_with("beam") else 0.0
	player.velocity = Vector3.ZERO
	player.yaw = 0.0
	player.orb_yaw = 0.0
	player.rotation.y = 0.0
	player.rig.idle_life = false
	player.rig.gait._ready_done = false
	player.bot = {"move": Vector2.ZERO, "pitch": -0.1}
	t = -0.3
	if caption:
		caption.text = str(caption.get_meta("pre", "")) + names[si].replace("_", " ")
	m = {"n": 0, "v": [], "td": [[], [], [], []], "lo": [[], [], [], []], "st": [[], [], [], []], "sw": [[], [], [], []],
		"mode": [-1, -1, -1, -1], "tlast": [-1.0, -1.0, -1.0, -1.0],
		"ang": {}, "head_y": [], "chest_y": [], "tail_lat": [], "acc_lat": [], "prev_v": Vector3.ZERO, "roll": []}


func _physics_process(dt: float) -> void:
	if si < 0 or si >= names.size():
		return
	t += dt
	var s: Array = scen[names[si]]
	if t >= 0.0:
		var b: Dictionary = (s[1] as Callable).call(t)
		if b.has("orb"):
			player.orb_yaw = float(b.orb)
			b.erase("orb")
		player.bot = b
		if names[si] == "knead" and m.get("kn", false) == false and t > 0.5:
			m.kn = true
			player.rig.soma.act("knead")
		if names[si] == "slink" and m.get("sc", false) == false and t > 0.8:
			m.sc = true
			player.rig.soma.scare(1.0)
		if names[si].begins_with("beam") and t > SETTLE:
			# shove the body sideways every 1.4 s (alternating), like the beam jerked under it
			var k := int((t - SETTLE) / 1.4)
			if k != m.get("kick_i", -1):
				m.kick_i = k
				player.rig.bal_kick(0.9 if k % 2 == 0 else -0.9)
	if t > float(s[0]):
		_next()


func _push(key: String, v: float) -> void:
	if not m.ang.has(key):
		m.ang[key] = []
	m.ang[key].append(v)


static func _angle(a: Vector3, b: Vector3) -> float:
	return rad_to_deg(a.angle_to(b))


## end points of a seg_xform'd part: [top, bottom]
static func _ends(n: Node3D) -> Array:
	var x := n.global_transform
	return [x.origin + x.basis.y * 0.5, x.origin - x.basis.y * 0.5]


func _process(dt: float) -> void:
	if show and si >= 0 and si < names.size() and dt > 0.0:
		_camera(dt)
	if si < 0 or si >= names.size() or dt <= 0.0 or t < SETTLE:
		return
	var rig := player.rig
	var g: CatGait = rig.gait
	m.n += 1
	var hv := Vector3(player.velocity.x, 0, player.velocity.z)
	m.v.append(hv.length())
	# footfalls
	for i in 4:
		var md: int = g.mode[i]
		var was: int = m.mode[i]
		if was != -1 and md != was:
			if md == CatGait.PLANTED:
				m.td[i].append(t)
				if m.tlast[i] >= 0.0 and was == CatGait.SWING:
					m.sw[i].append(t - m.tlast[i])
				m.tlast[i] = t
			elif was == CatGait.PLANTED:
				m.lo[i].append(t)
				if m.tlast[i] >= 0.0:
					m.st[i].append(t - m.tlast[i])
				m.tlast[i] = t
		m.mode[i] = md
	# joint angles (left side legs; the right mirrors it)
	var legs: Array = rig.legs
	var lf: Dictionary = legs[0]
	var up := _ends(lf.upper)    # shoulder joint -> elbow
	var lo := _ends(lf.lower)    # elbow -> wrist
	var pa := _ends(lf.pastern)  # wrist -> knuckle
	var blade: Basis = (lf.shoulder as Node3D).global_transform.basis.orthonormalized()
	var cb: Basis = rig.chest.global_transform.basis.orthonormalized()
	var pb: Basis = rig.pelvis.global_transform.basis.orthonormalized()

	# sagittal plane angle of the blade against the chest (what x-ray studies track)
	var bl := cb.inverse() * blade.y
	_push("scapula", rad_to_deg(atan2(-bl.z, bl.y)))
	_push("shoulder", _angle(blade.y, up[1] - up[0]))
	_push("elbow", _angle(up[0] - up[1], lo[1] - lo[0]))
	_push("wrist", _angle(lo[0] - lo[1], pa[1] - pa[0]))
	var lh: Dictionary = legs[2]
	var th := _ends(lh.upper)   # hip -> knee
	var sh := _ends(lh.lower)   # knee -> hock
	var mt := _ends(lh.meta)    # hock -> foot
	# hip: thigh against the pelvis line (ilium axis runs forward and up from the hip)
	var ilium := (pb * Vector3(0, 0.45, -1.0)).normalized()
	_push("hip", _angle(ilium, th[1] - th[0]))
	_push("knee", _angle(th[0] - th[1], sh[1] - sh[0]))
	_push("ankle", _angle(sh[0] - sh[1], mt[1] - mt[0]))
	# spine: pitch of the pelvis against the chest
	var pf := cb.inverse() * (-pb.z)
	_push("spine", rad_to_deg(atan2(pf.y, -pf.z)))
	m.roll.append(rig.bal_roll)
	if not m.has("tsw"):
		m.tsw = []
		m.blade_y = []
		m.load0 = []
		m.flex = []
		m.hind_td = []
	m.tsw.append(rig.tail_sw)
	if not m.has("py0"):
		m.py0 = []
		m.py1 = []
		m.pelv = []
		m.tail_dy = []
		m.hrel = []
	m.py0.append((rig.legs[0].paw as Node3D).global_position.y)
	m.py1.append((rig.legs[1].paw as Node3D).global_position.y)
	m.pelv.append(rig.pelvis.global_position.y)
	m.tail_dy.append(rig.tail_segs[6].global_position.y - rig.tail_base.global_position.y)
	m.hrel.append(rig.head.global_position.y - rig.chest.global_position.y)
	# blade fulcrum (top of the left blade) height in the chest frame, with the leg's load
	var btop: Vector3 = (lf.shoulder as Node3D).global_transform * Vector3(0, 0.5, 0)
	m.blade_y.append((cb.inverse() * (btop - rig.chest.global_position)).y)
	m.load0.append(1.0 if g.mode[0] == CatGait.PLANTED else 0.0)
	m.flex.append(m.ang.spine[-1])
	m.hind_td.append(1.0 if (g.mode[2] == CatGait.PLANTED or g.mode[3] == CatGait.PLANTED) else 0.0)
	m.head_y.append(rig.head.global_position.y)
	m.chest_y.append(rig.chest.global_position.y)
	# tail vs the body's sideways acceleration (rig space): a balancing tail swings against it
	var rinv: Basis = rig.global_transform.basis.orthonormalized().inverse()
	var acc: Vector3 = rinv * ((player.velocity - (m.prev_v as Vector3)) / dt)
	m.prev_v = player.velocity
	if rig.tail_segs.size() > 5:
		# in the hips' frame: what the tail itself does, not the bend of the body it hangs off
		var tip: Vector3 = rig.tail_base.global_transform.basis.orthonormalized().inverse() * (rig.tail_segs[6].global_position - rig.tail_base.global_position)
		m.tail_lat.append(tip.x)
		m.acc_lat.append(acc.x)
		if not m.has("skin_x"):
			m.skin_x = []
		m.skin_x.append(rig.soma.skin.x)


static func _mean(a: Array) -> float:
	if a.is_empty():
		return NAN
	var s := 0.0
	for x in a:
		s += float(x)
	return s / a.size()


static func _pct(a: Array, p: float) -> float:
	if a.is_empty():
		return NAN
	var b := a.duplicate()
	b.sort()
	return float(b[clampi(int(p * (b.size() - 1)), 0, b.size() - 1)])


static func _rom(a: Array) -> float:
	return _pct(a, 0.97) - _pct(a, 0.03)


## mean phase of leg j's touch downs after leg i's (fraction of the cycle)
func _lag(i: int, j: int, cyc: float) -> float:
	var ti: Array = m.td[i]
	var tj: Array = m.td[j]
	var lags := []
	for a in ti:
		var best := 9.0
		for b in tj:
			if b >= a and b - a < best:
				best = b - a
		if best < 9.0 and best < cyc * 1.2:
			lags.append(fposmod(best / cyc, 1.0))
	if lags.is_empty():
		return NAN
	# circular mean
	var sx := 0.0
	var sy := 0.0
	for l in lags:
		sx += cos(float(l) * TAU)
		sy += sin(float(l) * TAU)
	return fposmod(atan2(sy, sx) / TAU, 1.0)


static func _corr(a: Array, b: Array) -> float:
	if a.size() < 10:
		return NAN
	var ma := _mean(a)
	var mb := _mean(b)
	var sab := 0.0
	var saa := 0.0
	var sbb := 0.0
	for i in a.size():
		var da := float(a[i]) - ma
		var db := float(b[i]) - mb
		sab += da * db
		saa += da * da
		sbb += db * db
	return sab / sqrt(maxf(saa * sbb, 1e-12))


func _row(name: String, val: float, lo: float, hi: float, unit: String, src: String) -> void:
	var ok := is_finite(val) and val >= lo and val <= hi
	rows.append({"row": name, "value": val, "lo": lo, "hi": hi, "unit": unit, "ok": ok, "src": src})
	print("ANAT %-24s %8.3f %-4s cat %7.3f .. %7.3f  %s   (%s)" % [name, val, unit, lo, hi, "ok" if ok else "OFF", src])


func _report(n: String) -> void:
	var v := _mean(m.v)
	var cyc_l := []
	for i in 4:
		var td: Array = m.td[i]
		for k in range(1, td.size()):
			cyc_l.append(td[k] - td[k - 1])
	var cyc := _pct(cyc_l, 0.5)
	var st_all := []
	var sw_all := []
	for i in 4:
		st_all.append_array(m.st[i])
		sw_all.append_array(m.sw[i])
	var stance := _pct(st_all, 0.5)
	var swing := _pct(sw_all, 0.5)
	var duty := stance / maxf(stance + swing, 1e-3)
	var rom := {}
	for key in m.ang:
		rom[key] = _rom(m.ang[key])
	var head := _rom(m.head_y) * 1000.0
	var chest := _rom(m.chest_y) * 1000.0
	print("ANAT ---- %s  v %.2f m/s  cycle %.3f s  stance %.3f  swing %.3f  duty %.2f  head bob %.0f mm  withers %.0f mm" % [n, v, cyc, stance, swing, duty, head, chest])
	var tc := 0.52 * pow(maxf(v, 0.2), -0.58)
	match n:
		"walk", "walk_fast":
			if n == "walk_fast":
				results["walk_pelv"] = _mean(m.pelv)
			_row(n + "_cycle", cyc, tc * 0.8, tc * 1.25, "s", "halbertsma 83 T=0.52v^-0.58")
			var tsw := 0.11 * tc + 0.17
			_row(n + "_swing", swing, tsw * 0.75, tsw * 1.3, "s", "halbertsma 83 swing ~const")
			_row(n + "_duty", duty, 1.0 - tsw * 1.3 / tc - 0.02, 1.0 - tsw * 0.75 / tc + 0.02, "", "stance share")
			_row(n + "_lh_to_lf", _lag(2, 0, cyc), 0.15, 0.38, "cyc", "lateral sequence walk")
			_row(n + "_hip_rom", rom.hip, 28.0, 58.0, "deg", "goslow 73 ~40")
			_row(n + "_knee_rom", rom.knee, 28.0, 62.0, "deg", "goslow 73 ~40")
			_row(n + "_ankle_rom", rom.ankle, 28.0, 66.0, "deg", "goslow 73 ~45")
			_row(n + "_shoulder_rom", rom.shoulder, 18.0, 50.0, "deg", "english 78 ~30")
			_row(n + "_elbow_rom", rom.elbow, 28.0, 70.0, "deg", "english 78 ~45")
			_row(n + "_wrist_rom", rom.wrist, 45.0, 140.0, "deg", "wrist folds in swing")
			_row(n + "_scapula_rom", rom.scapula, 20.0, 48.0, "deg", "boczek-funcke 96 ~30")
			_row(n + "_spine_rom", rom.spine, 0.0, 10.0, "deg", "no sagittal bend at a walk")
			_row(n + "_head_bob", head, 0.0, 16.0, "mm", "head held level")
			_row(n + "_blade_ride", _rom(m.blade_y) * 1000.0, 8.0, 30.0, "mm", "boczek-funcke 96 fulcrum rides")
			_row(n + "_blade_up_in_stance", _corr(m.blade_y, m.load0), 0.3, 1.0, "r", "highest mid stance")
		"trot":
			_row(n + "_cycle", cyc, tc * 0.75, tc * 1.3, "s", "halbertsma 83 T=0.52v^-0.58")
			var tsw2 := 0.11 * tc + 0.17
			_row(n + "_swing", swing, tsw2 * 0.7, tsw2 * 1.35, "s", "halbertsma 83 swing ~const")
			_row(n + "_duty", duty, 0.32, 0.55, "", "trot stance share")
			var dg := _lag(0, 3, cyc)
			_row(n + "_diag_sync", minf(dg, 1.0 - dg), 0.0, 0.08, "cyc", "diagonals in phase")
			_row(n + "_scapula_rom", rom.scapula, 24.0, 55.0, "deg", "blade swings more with speed")
			_row(n + "_spine_rom", rom.spine, 0.0, 12.0, "deg", "trot bends sideways, not up/down")
			_row(n + "_head_bob", head, 0.0, 20.0, "mm", "head held level")
		"gallop", "sprint":
			_row(n + "_freq", 1.0 / cyc, 2.9, 4.3, "hz", "heglund 74 ~3.3-4")
			_row(n + "_duty", duty, 0.18 if n == "sprint" else 0.2, 0.4, "", "gallop stance share")
			_row(n + "_spine_rom", rom.spine, 30.0, 65.0, "deg", "lumbar flex/extend english 80")
			# flexed (gathered) while the hinds are down / landing, extended while the fores are
			_row(n + "_spine_flex_on_hinds", _corr(m.flex, m.hind_td), 0.2, 1.0, "r", "schilling 06 flex->hind td")
			_row(n + "_scapula_rom", rom.scapula, 30.0, 65.0, "deg", "blade gives the reach")
			_row(n + "_hip_rom", rom.hip, 60.0, 120.0, "deg", "hip opens up at a gallop")
			_row(n + "_lh_to_rh", minf(_lag(2, 3, cyc), 1.0 - _lag(2, 3, cyc)), 0.03, 0.2, "cyc", "rotary gallop hind lead")
		"beam", "beam_no_tail":
			var rr := []
			for x in m.roll:
				rr.append(absf(float(x)))
			# biggest roll each shove causes (a fall starts as a big roll)
			var peaks := {}
			for q in m.roll.size():
				var kk := int(q / 84.0)    # 1.4 s at 60 fps between shoves
				peaks[kk] = maxf(peaks.get(kk, 0.0), absf(float(m.roll[q])))
			m["roll_rms"] = _mean(peaks.values())
			results[n] = m.roll_rms
			if n == "beam_no_tail" and results.has("beam"):
				_row("beam_roll_peak_tail_vs_none", results["beam"] / maxf(m.roll_rms, 1e-5), 0.0, 0.75, "x", "walker 98: falls 4.6% -> 16% w/o tail")
				_row("beam_tail_against_roll", -_corr(m_beam_tsw, m_beam_roll), 0.4, 1.0, "r", "tail to the falling side")
			if n == "beam":
				m_beam_tsw = m.tsw.duplicate()
				m_beam_roll = m.roll.duplicate()
		"knead":
			# the fore paws tread in turn, ~1-2 hz
			var ups := 0
			for q in range(1, m.py0.size()):
				if float(m.py0[q]) - float(m.py0[0]) > 0.01 and float(m.py0[q - 1]) - float(m.py0[0]) <= 0.01:
					ups += 1
			_row("knead_tread_hz", ups / maxf(m.py0.size() / 60.0, 0.1), 0.8, 2.2, "hz", "fore paws tread ~1-2 hz")
			_row("knead_paws_alternate", -_corr(m.py0, m.py1), 0.4, 1.0, "r", "left, right, left")
		"slink":
			results["slink_pelv"] = _mean(m.pelv)
			if results.has("walk_pelv"):
				_row("slink_body_lower", (results["walk_pelv"] - results["slink_pelv"]) * 1000.0, 30.0, 120.0, "mm", "scared: flat to the ground")
			_row("slink_tail_down", -_mean(m.tail_dy) * 1000.0, 10.0, 200.0, "mm", "tail low behind")
		"measure":
			var hb := _rom(m.hrel) * 1000.0
			_row("measure_head_bob", hb, 8.0, 40.0, "mm", "head bob for range before a jump")
		"zigzag":
			# a balancing tail swings out against the lateral throw: tip x vs lateral accel
			_row("zigzag_tail_counter", -_corr(m.tail_lat, m.acc_lat), 0.25, 1.0, "r", "walker 98 tail vs sway")
			# loose skin lags the body: thrown right, the skin slides left over it
			_row("zigzag_skin_lags", -_corr(m.skin_x, m.acc_lat), 0.3, 1.0, "r", "loose skin trails the skeleton")
			_row("zigzag_skin_slide", _rom(m.skin_x) * 1000.0, 2.0, 18.0, "mm", "a few mm of slide")


func _summary() -> void:
	var ok := 0
	for r in rows:
		if r.ok:
			ok += 1
	if csv_path != "":
		var f := FileAccess.open(csv_path, FileAccess.WRITE)
		f.store_line("row,value,lo,hi,unit,ok,src")
		for r in rows:
			f.store_line("%s,%.4f,%.4f,%.4f,%s,%s,%s" % [r.row, r.value, r.lo, r.hi, r.unit, r.ok, r.src])
	print("ANATTEST %d / %d rows in the real cat band" % [ok, rows.size()])
