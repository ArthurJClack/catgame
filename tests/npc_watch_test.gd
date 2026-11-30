extends SceneTree
## farm cats keep an eye on a cat near them (npc_cat.gd "watching"): the head follows a cat that
## moves about in front, it loses interest in one that stands still, turns round for one that
## stays behind it, and ignores one that's far off.
##   godot --headless --fixed-fps 60 --path . --script res://tests/npc_watch_test.gd

var bad := 0
var npc: NpcCat
var cat: Node3D


func _initialize() -> void:
	_run.call_deferred()


func _ok(cond: bool, what: String) -> void:
	print(("ok   " if cond else "FAIL ") + what)
	if not cond:
		bad += 1


func _frames(n: int, step: Callable = func(): pass) -> void:
	for i in n:
		step.call()
		await process_frame


func _idle() -> void:
	npc.state = "idle"
	npc.state_t = 1000.0
	npc.speed = 0.0
	npc.play_cd = 1000.0   # no games of tag in here


func _run() -> void:
	var world := Node3D.new()
	root.add_child(world)
	npc = NpcCat.new()
	world.add_child(npc)
	cat = Node3D.new()
	cat.add_to_group("cat")
	world.add_child(cat)
	_idle()

	# 1. far away: nothing
	cat.global_position = Vector3(0, 0, -9)
	await _frames(60, func(): cat.global_position.x = sin(Time.get_ticks_msec() * 0.01))
	_ok(npc.interest < 0.05, "a cat 9 m off is ignored (interest %.2f)" % npc.interest)

	# 2. pacing about 2 m in front, off to one side: the head goes to it
	var t := [0.0]
	await _frames(120, func():
		t[0] += 1.0 / 60.0
		cat.global_position = Vector3(1.6 + 0.4 * sin(t[0] * 3.0), 0, -1.6))
	_idle()
	var want := atan2(-cat.global_position.x, 1.6)
	_ok(npc.interest > 0.6, "a cat moving about close by has its attention (interest %.2f)" % npc.interest)
	_ok(absf(npc.rig.look_yaw - want) < 0.25, "the head is turned to it (look %.2f, cat at %.2f)" % [npc.rig.look_yaw, want])

	# 3. up on something: it looks up
	await _frames(90, func():
		t[0] += 1.0 / 60.0
		cat.global_position = Vector3(0.3 * sin(t[0] * 3.0), 1.2, -1.8))
	_ok(npc.rig.look_pitch > 0.3, "it looks up at a cat above it (pitch %.2f)" % npc.rig.look_pitch)

	# 4. standing still out of arm's reach: bored after a few seconds, head free again
	cat.global_position = Vector3(1.5, 0, -2.5)
	await _frames(60 * 8)
	_idle()
	_ok(npc.interest < 0.25, "a cat that just stands there gets boring (interest %.2f)" % npc.interest)

	# 5. moving about behind it: looks over its shoulder, then turns round
	var yaw0 := npc.yaw
	await _frames(30, func():
		t[0] += 1.0 / 60.0
		cat.global_position = Vector3(0.5 * sin(t[0] * 4.0), 0, 1.8))
	_ok(absf(npc.rig.look_yaw) > 0.5, "it looks over its shoulder first (look %.2f)" % npc.rig.look_yaw)
	_ok(absf(wrapf(npc.yaw - yaw0, -PI, PI)) < 0.2, "the body hasn't turned yet")
	await _frames(60 * 3, func():
		t[0] += 1.0 / 60.0
		_idle()
		cat.global_position = Vector3(0.5 * sin(t[0] * 4.0), 0, 1.8))
	_ok(absf(wrapf(npc.yaw - yaw0, -PI, PI)) > 1.5, "then it turns round to face it (turned %.2f rad)" % absf(wrapf(npc.yaw - yaw0, -PI, PI)))

	# 6. the switch
	npc.watch = false
	npc.interest = 0.0
	await _frames(60, func():
		t[0] += 1.0 / 60.0
		cat.global_position = Vector3(1.6 + 0.4 * sin(t[0] * 3.0), 0, 1.6))
	_ok(npc.interest == 0.0, "watch = false: the old cat")

	print("NPCWATCH %s" % ("PASS" if bad == 0 else "FAIL (%d)" % bad))
	quit(1 if bad > 0 else 0)
