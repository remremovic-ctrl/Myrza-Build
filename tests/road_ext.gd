extends SceneTree
var fails := 0
func check(name: String, ok: bool, info := "") -> void:
	print(("OK   " if ok else "FAIL ") + name + " " + info)
	if not ok:
		fails += 1
func gh(x: float, z: float) -> float:
	return 0.04 * x + 4.0 * sin(x / 30.0) + 2.0 * cos(z / 20.0)
func cl(t: float) -> Vector3:
	var x := t
	var z := 30.0 * sin(t / 45.0)
	return Vector3(x, gh(x, z), z)
func _mesh_from(verts: PackedVector3Array, idx: PackedInt32Array, uvs: PackedVector2Array, key: String) -> MeshInstance3D:
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_INDEX] = idx
	var normals := PackedVector3Array()
	for v in verts:
		normals.append(Vector3.UP)
	arrays[Mesh.ARRAY_NORMAL] = normals
	if uvs.size() == verts.size():
		arrays[Mesh.ARRAY_TEX_UV] = uvs
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var m := StandardMaterial3D.new()
	m.resource_name = key
	m.set_meta("code", key)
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
	# дорога t=0..160, ширина 8, текстура повторяется каждые 6.5 м
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	var gappy := OS.get_environment("GAPS") == "1"
	var arrows := OS.get_environment("ARROWS") == "1"
	var shoulder := OS.get_environment("SHOULDER") != ""
	var shoulder_name := "road_gravel|test" if OS.get_environment("SHOULDER") == "1" else "sand_edge|test"
	var steps := 80
	var arc := 0.0
	var prev_c := cl(0.0)
	for k in steps + 1:
		var t := k * 2.0
		arc += Vector2(cl(t).x - prev_c.x, cl(t).z - prev_c.z).length()
		prev_c = cl(t)
		var c := cl(t)
		var c2 := cl(t + 0.01)
		var d := Vector3(c2.x - c.x, 0, c2.z - c.z).normalized()
		var side := Vector3(-d.z, 0, d.x)
		for sg in [1.0, -1.0]:
			var q: Vector3 = c + side * (4.0 + 0.7 * sin(t / 2.5) if not arrows else 4.0 * minf(1.0, minf(fposmod(t, 12.0), 12.0 - fposmod(t, 12.0)) / 3.0 + 0.05)) * sg
			q.y = gh(q.x, q.z)
			verts.append(q)
			uvs.append(Vector2(0.0 if sg > 0 else 1.0, arc / 6.5))
		if k > 0 and not (gappy and int(t / 6.0) % 2 == 1 and t <= 160.0):
			var b := (k - 1) * 2
			idx.append_array(PackedInt32Array([b, b + 2, b + 1, b + 1, b + 2, b + 3]))
	var road_node := Node3D.new()
	road_node.add_child(_mesh_from(verts, idx, uvs, "road_asph|test"))
	if shoulder:
		var sv := PackedVector3Array()
		var su := PackedVector2Array()
		var si := PackedInt32Array()
		var sarc := 0.0
		var sprev := cl(0.0)
		for k in steps + 1:
			var t2 := k * 2.0
			sarc += Vector2(cl(t2).x - sprev.x, cl(t2).z - sprev.z).length()
			sprev = cl(t2)
			var c := cl(t2)
			var c2 := cl(t2 + 0.01)
			var d := Vector3(c2.x - c.x, 0, c2.z - c.z).normalized()
			var side := Vector3(-d.z, 0, d.x)
			for off in [4.0, 6.0]:
				var q: Vector3 = c + side * off
				q.y = gh(q.x, q.z)
				sv.append(q)
				su.append(Vector2((off - 4.0) / 2.0, sarc / 3.0))
			if k > 0:
				var b := (k - 1) * 2
				si.append_array(PackedInt32Array([b, b + 2, b + 1, b + 1, b + 2, b + 3]))
		road_node.add_child(_mesh_from(sv, si, su, shoulder_name))
	main.add_child(road_node)
	main.objects.append({"model": 9001, "pos": Vector3.ZERO, "rot": Vector3.ZERO, "src": -1})
	main.nodes.append(road_node)
	# рельеф: сетка 4 м, чуть ниже дороги
	var gv := PackedVector3Array()
	var gi := PackedInt32Array()
	var nx := 90
	var nz := 50
	for ix in nx + 1:
		for iz in nz + 1:
			var x := -20.0 + ix * 4.0
			var z := -100.0 + iz * 4.0
			gv.append(Vector3(x, gh(x, z) - 0.02, z))
	for ix in nx:
		for iz in nz:
			var a := ix * (nz + 1) + iz
			var b := a + 1
			var c := a + (nz + 1)
			var d := c + 1
			gi.append_array(PackedInt32Array([a, c, b, b, c, d]))
	var gnode := Node3D.new()
	gnode.add_child(_mesh_from(gv, gi, PackedVector2Array(), "grass|test"))
	main.add_child(gnode)
	main.objects.append({"model": 9002, "pos": Vector3.ZERO, "rot": Vector3.ZERO, "src": -1})
	main.nodes.append(gnode)
	# столб и крыша рядом с будущей дорогой: не должны поднимать её
	var pole := Node3D.new()
	var pm := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(0.6, 3.0, 0.6)
	pm.mesh = box
	pole.add_child(pm)
	pole.position = Vector3(cl(215.0).x, gh(cl(215.0).x, cl(215.0).z) + 1.5, cl(215.0).z)
	main.add_child(pole)
	main.objects.append({"model": 9003, "pos": Vector3.ZERO, "rot": Vector3.ZERO, "src": -1})
	main.nodes.append(pole)
	for i in 3:
		await process_frame
	main.selected = 0
	if shoulder:
		main.road_keep = [] if OS.get_environment("SHOULDER") == "1" else ["road_asph|test"]
		main._road_begin_go()
	else:
		main._road_begin()
	check("road mode started", main.road_mode)
	var tap := cl(151.0)
	if shoulder:
		var h0 := cl(151.0)
		var h1 := cl(151.01)
		var dd := Vector3(h1.x - h0.x, 0, h1.z - h0.z).normalized()
		var sd := Vector3(-dd.z, 0, dd.x)
		tap = h0 + sd * 5.0
		tap.y = gh(tap.x, tap.z)
	main._road_add_point(tap)
	if shoulder:
		check("tap material is the shoulder", main.road.get("tap_mat", "") == shoulder_name, str(main.road.get("tap_mat", "")))
		check("shoulder width measured, not the big road", float(main.road.get("wa", 0.0)) > 1.0 and float(main.road.get("wa", 0.0)) < 3.5, str(main.road.get("wa", 0.0)))
		for tt in [190.0, 230.0]:
			var pp := cl(tt)
			var hh := cl(tt + 0.01)
			var dv := Vector3(hh.x - pp.x, 0, hh.z - pp.z).normalized()
			var qq := pp + Vector3(-dv.z, 0, dv.x) * 5.0
			main._road_add_point(Vector3(qq.x, gh(qq.x, qq.z) - 0.02, qq.z))
		var nb: int = main.objects.size()
		main._road_build()
		check("shoulder road built", main.objects.size() == nb + 1, "")
		if main.objects.size() == nb + 1:
			check("shoulder road is narrow", float(main.objects[nb].road.w) < 3.5, str(main.objects[nb].road.w))
			check("report exists", main.road_last_report.contains(shoulder_name), "")
		print("FAILS ", fails)
		quit()
		return
	check("heading detected", main.road.has("det_axis") and main.road.get("det_sure", false), str(main.road.get("det_sure")))
	var c2 := cl(160.01)
	var c1 := cl(160.0)
	var want := Vector2(c2.x - c1.x, c2.z - c1.z).normalized()
	var got := Vector2(main.road.t0[0], main.road.t0[2])
	var ang := rad_to_deg(want.angle_to(got))
	check("heading matches road end", absf(ang) < (10.0 if gappy else 6.0), "%.2f deg" % ang)
	var a := Vector3(main.road.pts[0][0], main.road.pts[0][1], main.road.pts[0][2])
	var endp := cl(160.0)
	check("A snapped to road end", Vector2(a.x - endp.x, a.z - endp.z).length() < 2.5, "%.2f m" % Vector2(a.x - endp.x, a.z - endp.z).length())
	check("A height on road", absf(a.y - endp.y) < 0.3, "%.3f" % (a.y - endp.y))
	for t in [190.0, 230.0, 275.0]:
		var p := cl(t)
		main._road_add_point(Vector3(p.x, p.y - 0.02, p.z))
	var before: int = main.objects.size()
	main._road_build()
	check("road built", main.objects.size() == before + 1 and not main.road_mode, "%d -> %d" % [before, main.objects.size()])
	if main.objects.size() == before + 1:
		var rd: Dictionary = main.objects[before].road
		var node: Node3D = main.nodes[before]
		var worst := 0.0
		var lowest := INF
		var count := 0
		var lateral_worst := 0.0
		var xmax := -INF
		var xmin := INF
		for mi in main._meshes_of(node):
			var vs: PackedVector3Array = mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
			for v in vs:
				var w: Vector3 = mi.global_transform * v
				var er := absf(w.y - gh(w.x, w.z) - 0.01)
				worst = maxf(worst, er)
				if w.x > cl(165.0).x:
					lowest = minf(lowest, w.y - gh(w.x, w.z) + 0.02)
				count += 1
				xmax = maxf(xmax, w.x)
				xmin = minf(xmin, w.x)
				var best := INF
				for k in range(1500, 2900):
					var cc := cl(k * 0.1)
					best = minf(best, Vector2(cc.x - w.x, cc.z - w.z).length())
				lateral_worst = maxf(lateral_worst, best)
		check("new road vertices exist", count > 100, str(count))
		check("new road follows relief", worst < 0.35, "worst %.3f" % worst)
		check("new road does not sink into the ground", lowest > -0.12, "lowest %.3f" % lowest)
		check("new road follows the curve", lateral_worst < 6.0, "worst offset %.2f" % lateral_worst)
		check("new road reaches the last point", xmax > cl(270.0).x, "xmax %.1f" % xmax)
		check("new road starts at old end", xmin < endp.x + 4.0, "xmin %.1f end %.1f" % [xmin, endp.x])
		var sc = main._load_glb(rd.tpl)
		var tp: Array = []
		main._template_collect(sc, Transform3D.IDENTITY, tp)
		var cov: float = main._road_coverage(tp, -float(rd.a0), float(rd.cc) - float(rd.w) * 0.5, float(rd.cc) + float(rd.w) * 0.5)
		check("template has no holes", cov > 0.9, "coverage %.2f" % cov)
		check("road width kept", absf(float(rd.w) - 8.0) < 0.9, "%.2f m" % float(rd.w))
		var tpl_len: float = -float(main.objects[before].road.a0)
		check("tile length is whole number of texture periods", absf(tpl_len / 6.5 - roundf(tpl_len / 6.5)) < (0.08 if gappy else 0.02), "%.3f m" % tpl_len)
	await _connect_test(main)
	print("FAILS ", fails)
	quit()


func _connect_test(main) -> void:
	# вторая дорога (уже, 6 м) продолжает кривую с t=300; новая дорога должна состыковаться с ней
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	var arc := 0.0
	var prev_c := cl(300.0)
	for k in 41:
		var t := 300.0 + k * 2.0
		arc += Vector2(cl(t).x - prev_c.x, cl(t).z - prev_c.z).length()
		prev_c = cl(t)
		var c := cl(t)
		var c2 := cl(t + 0.01)
		var d := Vector3(c2.x - c.x, 0, c2.z - c.z).normalized()
		var side := Vector3(-d.z, 0, d.x)
		for sg in [1.0, -1.0]:
			var q: Vector3 = c + side * 3.0 * sg
			q.y = gh(q.x, q.z)
			verts.append(q)
			uvs.append(Vector2(0.0 if sg > 0 else 1.0, arc / 6.5))
		if k > 0:
			var b := (k - 1) * 2
			idx.append_array(PackedInt32Array([b, b + 2, b + 1, b + 1, b + 2, b + 3]))
	var node := Node3D.new()
	node.add_child(_mesh_from(verts, idx, uvs, "road_asph|test"))
	main.add_child(node)
	main.objects.append({"model": 9005, "pos": Vector3.ZERO, "rot": Vector3.ZERO, "src": -1})
	main.nodes.append(node)
	var target_index: int = main.nodes.size() - 1
	for i in 3:
		await process_frame
	main.selected = 0
	main._road_begin()
	main._road_add_point(cl(151.0))
	var p1 := cl(230.0)
	main._road_add_point(Vector3(p1.x, p1.y - 0.02, p1.z))
	var tap := cl(306.0)
	main._road_add_point(Vector3(tap.x, tap.y, tap.z), target_index)
	check("end snapped to the other road", main.road.has("tend"), "")
	if not main.road.has("tend"):
		return
	var b: Array = main.road.pts[main.road.pts.size() - 1]
	var want_b := cl(300.0)
	check("B at the other road end", Vector2(b[0] - want_b.x, b[2] - want_b.z).length() < 2.5, "%.2f m" % Vector2(b[0] - want_b.x, b[2] - want_b.z).length())
	var h0 := cl(300.0)
	var h1 := cl(300.01)
	var arrive := Vector2(h1.x - h0.x, h1.z - h0.z).normalized()
	var got := Vector2(main.road.tend[0], main.road.tend[2])
	check("arrival direction along the other road", rad_to_deg(absf(arrive.angle_to(got))) < 10.0, "%.2f deg" % rad_to_deg(absf(arrive.angle_to(got))))
	check("widths measured", absf(float(main.road.wa) - 8.0) < 1.5 and absf(float(main.road.wb) - 6.0) < 1.5, "%s %s" % [main.road.wa, main.road.wb])
	var before: int = main.objects.size()
	main._road_build()
	check("connected road built", main.objects.size() == before + 1, "")
	if main.objects.size() != before + 1:
		return
	var rd: Dictionary = main.objects[before].road
	check("width ratios", rd.ra > 0.8 and rd.ra < 1.25 and rd.rb > 0.6 and rd.rb < 0.9, "%.2f %.2f" % [rd.ra, rd.rb])
	var mesh_node: Node3D = main.nodes[before]
	var smp: Array = main._road_samples_ground()
	var last_p: Vector3 = smp[smp.size() - 1][0]
	var near_end_half := 0.0
	var near_end_count := 0
	var end_y_err := 0.0
	for mi in main._meshes_of(mesh_node):
		var vs: PackedVector3Array = mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		for v in vs:
			var w: Vector3 = mi.global_transform * v
			if Vector2(w.x - last_p.x, w.z - last_p.z).length() < 6.0:
				var best := INF
				for sm in smp:
					best = minf(best, Vector2(sm[0].x - w.x, sm[0].z - w.z).length())
				near_end_half = maxf(near_end_half, best)
				near_end_count += 1
			if Vector2(w.x - last_p.x, w.z - last_p.z).length() < 3.0:
				end_y_err = maxf(end_y_err, absf(w.y - gh(w.x, w.z) - 0.01))
	check("end width matches the other road", near_end_count > 0 and near_end_half < 3.7 and near_end_half > 2.4, "half %.2f (%d verts)" % [near_end_half, near_end_count])
	check("end height matches the other road", end_y_err < 0.45, "%.3f" % end_y_err)
	main.selected = 0
	main._road_begin()
	main._road_add_point(cl(151.0))
	var p2 := cl(230.0)
	main._road_add_point(Vector3(p2.x, p2.y - 0.02, p2.z))
	main._road_add_point(Vector3(tap.x, tap.y, tap.z), target_index)
	main._road_toggle_tex()
	check("texture-from-end flag", main.road.get("tex_end", false), "")
	var before2: int = main.objects.size()
	main._road_build()
	check("road built with texture from the other end", main.objects.size() == before2 + 1 and main.objects[before2].road.get("rev", false), "")
	if main.objects.size() == before2 + 1:
		var smp2: Array = main._road_samples_ground()
		var cnt2 := 0
		var half2 := 0.0
		for mi in main._meshes_of(main.nodes[before2]):
			var vs2: PackedVector3Array = mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
			cnt2 += vs2.size()
			for v in vs2:
				var w2: Vector3 = mi.global_transform * v
				var bd := INF
				for sm in smp2:
					bd = minf(bd, Vector2(sm[0].x - w2.x, sm[0].z - w2.z).length())
				half2 = maxf(half2, bd)
		check("rev road has geometry and sane width", cnt2 > 100 and half2 < 5.5, "%d verts half %.2f" % [cnt2, half2])
