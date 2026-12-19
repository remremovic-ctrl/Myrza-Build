extends SceneTree
const OUT := "user://"
var fails := 0
func check(name: String, ok: bool, info := "") -> void:
	print(("OK   " if ok else "FAIL ") + name + " " + info)
	if not ok:
		fails += 1
func cl(t: float) -> Vector3:
	return Vector3(t, 6.0 * sin(t / 25.0) + 0.05 * t, 30.0 * sin(t / 40.0))
func _mesh(strip: Array, key: String) -> MeshInstance3D:
	var verts := PackedVector3Array()
	var idx := PackedInt32Array()
	for i in strip.size():
		verts.append(strip[i][0])
		verts.append(strip[i][1])
		if i > 0:
			var k := (i - 1) * 2
			idx.append_array(PackedInt32Array([k, k + 2, k + 1, k + 1, k + 2, k + 3]))
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_INDEX] = idx
	var normals := PackedVector3Array()
	for v in verts:
		normals.append(Vector3.UP)
	arrays[Mesh.ARRAY_NORMAL] = normals
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var m := StandardMaterial3D.new()
	m.resource_name = key
	mesh.surface_set_material(0, m)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	return mi
func _initialize() -> void:
	_run()
func _run() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	while not main.booted:
		await process_frame
	main.start_screen.hide()
	main._new_map()
	# дорога шириной 8 вдоль кривой и широкая трава на 0.4 м ниже
	var road: Array = []
	var grass: Array = []
	for k in 151:
		var t := k * 2.0
		var c := cl(t)
		var c2 := cl(t + 0.01)
		var d := Vector3(c2.x - c.x, 0, c2.z - c.z).normalized()
		var side := Vector3(-d.z, 0, d.x)
		road.append([c + side * 4.0, c - side * 4.0])
		grass.append([c + side * 40.0 - Vector3(0, 0.4, 0), c - side * 40.0 - Vector3(0, 0.4, 0)])
	for pair in [[road, "road_asph|test"], [grass, "grass|test"]]:
		var node := Node3D.new()
		node.add_child(_mesh(pair[0], pair[1]))
		main.add_child(node)
		main.objects.append({"model": 9000 + main.objects.size(), "pos": Vector3.ZERO, "rot": Vector3.ZERO, "src": -1})
		main.nodes.append(node)
	for i in 3:
		await process_frame
	main._toggle_trace()
	var ta := 10.0
	var tb := 280.0
	var a := cl(ta) + Vector3(0, 0.0, 0)
	var b := cl(tb)
	var t0 := Time.get_ticks_msec()
	main._trace_append(a)
	main._trace_append(b)
	print("MS ", Time.get_ticks_msec() - t0, " MODE ", main.trace_legs[0].mode, " WARN ", main.trace_legs[0].warn, " SAMPLES ", main.trace_path.size())
	# аналитическая длина центральной линии
	var exact := 0.0
	var n := 200000
	for k in n:
		var t := ta + (k + 0.5) * (tb - ta) / n
		var dz := 0.75 * cos(t / 40.0)
		var dy := 0.24 * cos(t / 25.0) + 0.05
		exact += sqrt(1.0 + dz * dz + dy * dy) * (tb - ta) / n
	var got: float = main.trace_report.length
	check("length vs analytic", absf(got - exact) / exact < 0.02 and got < exact * 1.002, "%.1f vs %.1f (%.2f%%)" % [got, exact, (got - exact) / exact * 100.0])
	# высота: к самой дороге, не к траве (-0.4) и не в воздухе
	var worst := 0.0
	var on_grass := 0
	for p in main.trace_path:
		var best := INF
		var best_t := 0.0
		for k in range(0, 3001):
			var t := k * 0.1
			var c := cl(t)
			var dd := Vector2(c.x - p.x, c.z - p.z).length()
			if dd < best:
				best = dd
				best_t = t
		var err := absf(cl(best_t).y - p.y)
		worst = maxf(worst, err)
		if best > 4.2:
			on_grass += 1
	check("height follows road surface", worst < 0.25, "worst %.3f" % worst)
	check("stays on road width", on_grass == 0, str(on_grass))
	var ground_worst := 0.0
	for p in main.trace_path:
		var g: float = main._ground_at(p.x, p.z, p.y + 3.0, {})
		ground_worst = maxf(ground_worst, absf(g - p.y))
	check("matches app ground sampler", ground_worst < 0.05, "%.4f" % ground_worst)
	print(main._trace_text())
	# редактирование: вставка отметки в середину, сдвиг, удаление
	var before_len: float = main.trace_report.length
	main._trace_insert(1, cl(150.0))
	check("insert keeps 3 anchors", main.trace_pts.size() == 3 and main.trace_legs.size() == 2)
	check("insert length ~same", absf(main.trace_report.length - before_len) / before_len < 0.02, "%.1f -> %.1f" % [before_len, main.trace_report.length])
	main._trace_move(1, cl(160.0))
	check("move ok", main.trace_pts.size() == 3 and main.trace_report.length > 0.0)
	main._trace_remove(1)
	check("remove ok", main.trace_pts.size() == 2 and main.trace_legs.size() == 1 and absf(main.trace_report.length - before_len) / before_len < 0.02)
	main._trace_append(cl(295.0))
	check("continue from end", main.trace_pts.size() == 3 and main.trace_report.legs.size() == 2)
	main._trace_undo()
	check("undo", main.trace_pts.size() == 2)
	# прямой режим и сохранение
	main.trace_auto = false
	main._trace_clear()
	# Рельеф без дороги: поверхность y = 6 sin(x/25) + 0.05 x + 2 cos(z/20), сетка 2 м.
	var hv := PackedVector3Array()
	var hi := PackedInt32Array()
	var nx := 151
	var nz := 61
	for iz in nz:
		for ix in nx:
			var x := ix * 2.0
			var z := -60.0 + iz * 2.0
			hv.append(Vector3(x, 6.0 * sin(x / 25.0) + 0.05 * x + 2.0 * cos(z / 20.0), z))
	for iz in nz - 1:
		for ix in nx - 1:
			var k := iz * nx + ix
			hi.append_array(PackedInt32Array([k, k + nx, k + 1, k + 1, k + nx, k + nx + 1]))
	var harr: Array = []
	harr.resize(Mesh.ARRAY_MAX)
	harr[Mesh.ARRAY_VERTEX] = hv
	harr[Mesh.ARRAY_INDEX] = hi
	var hmesh := ArrayMesh.new()
	hmesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, harr)
	var hnode := Node3D.new()
	var hmi := MeshInstance3D.new()
	hmi.mesh = hmesh
	hnode.add_child(hmi)
	hnode.position = Vector3(1000, 0, 0)
	main.add_child(hnode)
	main.objects.append({"model": 9100, "pos": Vector3.ZERO, "rot": Vector3.ZERO, "src": -1})
	main.nodes.append(hnode)
	await process_frame
	var hf := func(x: float, z: float) -> float: return 6.0 * sin(x / 25.0) + 0.05 * x + 2.0 * cos(z / 20.0)
	var pa := Vector3(1010, hf.call(10.0, -30.0), -30)
	var pb := Vector3(1280, hf.call(280.0, 40.0), 40)
	main._trace_append(pa)
	main._trace_append(pb)
	var exact2 := 0.0
	var m2 := 200000
	for k in m2:
		var f := (k + 0.5) / m2
		var x := 10.0 + 270.0 * f
		var z := -30.0 + 70.0 * f
		var dydt := 270.0 * (0.24 * cos(x / 25.0) + 0.05) + 70.0 * (-0.1 * sin(z / 20.0))
		exact2 += sqrt(270.0 * 270.0 + 70.0 * 70.0 + dydt * dydt) / m2
	print("STRAIGHT MODE ", main.trace_legs[0].mode, " warn ", main.trace_legs[0].warn, " len ", main.trace_report.length, " exact ", exact2)
	check("straight mode on relief: length", main.trace_legs[0].mode == "по прямой" and main.trace_legs[0].warn == 0 and absf(main.trace_report.length - exact2) / exact2 < 0.002, "%.2f vs %.2f" % [main.trace_report.length, exact2])
	var hw := 0.0
	for p in main.trace_path:
		hw = maxf(hw, absf(p.y - hf.call(p.x - 1000.0, p.z)))
	check("straight mode on relief: height on surface", hw < 0.15, "worst %.3f" % hw)
	main.trace_auto = true
	main._trace_save_to("user://trace_test.json")
	var saved = JSON.parse_string(FileAccess.get_file_as_string("user://trace_test.json"))
	check("saved json", saved is Dictionary and saved.has("report") and saved.path.size() > 100 and FileAccess.file_exists("user://trace_test_report.txt"))
	main._trace_clear()
	main._trace_open_from("user://trace_test.json")
	check("reopen", main.trace_pts.size() == 2 and main.trace_report.length > 100.0, str(main.trace_report.get("length", 0)))
	main._trace_frame()
	main.pitch = -1.2
	main._update_camera()
	for i in 14:
		await process_frame
	if DisplayServer.get_name() != "headless":
		root.get_viewport().get_texture().get_image().save_png(OUT + "tr_syn.png")
	print("FAILS ", fails)
	quit(1 if fails > 0 else 0)
