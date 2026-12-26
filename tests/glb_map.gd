extends SceneTree

const ExportVerify := preload("res://tests/export_verify.gd")
var fails := 0
func check(name: String, ok: bool, info := "") -> void:
	print(("OK   " if ok else "FAIL ") + name + " " + info)
	if not ok:
		fails += 1
func _mesh(size: Vector3) -> ArrayMesh:
	var bm := BoxMesh.new()
	bm.size = size
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, bm.get_mesh_arrays())
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.3, 0.6, 0.2)
	am.surface_set_material(0, m)
	return am
func _initialize() -> void:
	_run()
func _all_world_points(main, i: int) -> PackedVector3Array:
	var out := PackedVector3Array()
	for mi in main._meshes_of(main.nodes[i]):
		var vs: PackedVector3Array = mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		for v in vs:
			out.append(mi.global_transform * v)
	return out
func _run() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	while not main.booted:
		await process_frame
	main.start_screen.hide()
	main._new_map()
	var lazy := OS.get_environment("LAZY") == "1"
	if lazy:
		main.lazy_glb_min = 0
	# сцена как из Блендера: коллекция (пустышка) с поворотом, внутри объекты; один с неравномерным масштабом, один зеркальный
	var scene := Node3D.new()
	scene.name = "Scene"
	var coll := Node3D.new()
	coll.name = "Collection"
	coll.transform = Transform3D(Basis.from_euler(Vector3(0, deg_to_rad(30), 0)), Vector3(100, 5, -40))
	scene.add_child(coll)
	var specs := [
		[Vector3(2, 1, 3), Transform3D(Basis.from_euler(Vector3(0.2, 0.5, -0.3)), Vector3(1, 2, 3))],
		[Vector3(1, 1, 1), Transform3D(Basis.from_euler(Vector3(0, 1.0, 0)).scaled_local(Vector3(1.0, 2.0, 0.5)), Vector3(-4, 0, 8))],
		[Vector3(1, 2, 1), Transform3D(Basis.from_euler(Vector3(0, -0.4, 0)).scaled_local(Vector3(2, 2, 2)), Vector3(10, 1, 10))],
		[Vector3(3, 1, 1), Transform3D(Basis.from_euler(Vector3(0, 0.3, 0)).scaled_local(Vector3(-1, 1, 1)), Vector3(0, 0, -6))],
	]
	var expected: Array = []
	for k in specs.size():
		var mi := MeshInstance3D.new()
		mi.name = "Obj%d" % k
		mi.mesh = _mesh(specs[k][0])
		if k == 0:
			var img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
			img.fill(Color(1, 0, 0))
			var sm := StandardMaterial3D.new()
			sm.albedo_texture = ImageTexture.create_from_image(img)
			(mi.mesh as ArrayMesh).surface_set_material(0, sm)
		mi.transform = specs[k][1]
		coll.add_child(mi)
		expected.append(coll.transform * (specs[k][1] as Transform3D))
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	doc.append_from_scene(scene, state)
	var path := "user://blender_like.glb"
	check("glb written", doc.write_to_filesystem(state, path) == OK)
	var ok: bool = main._open_glb_map(path)
	check("opened as a map", ok)
	check("each Blender object is an object", main.objects.size() == specs.size(), str(main.objects.size()))
	if main.objects.size() != specs.size():
		print("FAILS ", fails)
		quit()
		return
	await process_frame
	if lazy:
		check("big GLB uses lazy reader", main.glb_lazy.size() == 1)
		var stubs := 0
		main.target = Vector3(100, 0, 40)
		main.lazy_dirty = true
		for k in 5:
			main._lazy_step()
			await process_frame
		stubs = 0
		for n in main.nodes:
			if main._lazy_is_stub(n):
				stubs += 1
		check("nearby objects loaded from file", stubs == 0, str(stubs))
		check("bounds follow the real mesh", main._bounds(main.nodes[0]).size.length() > 3.0, str(main._bounds(main.nodes[0]).size))
	var mm: Array = main._meshes_of(main.nodes[0])
	var smat = mm[0].mesh.surface_get_material(0) if mm.size() > 0 else null
	check("texture survives", smat != null and smat.albedo_texture != null)
	var box := BoxMesh.new()
	for i in specs.size():
		var want: Transform3D = expected[i]
		var got := _all_world_points(main, i)
		var worst := 0.0
		var src_vs: PackedVector3Array = specs[i][0] * 0.5 as Vector3 if false else PackedVector3Array()
		var arrays := (_mesh(specs[i][0]) as ArrayMesh).surface_get_arrays(0)
		var vs: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		# в GLB порядок вершин сохраняется; сравниваем множество точек по ближайшему
		for v in vs:
			var w: Vector3 = want * v
			var best := INF
			for g in got:
				best = minf(best, w.distance_to(g))
			worst = maxf(worst, best)
		check("object %d sits where it was in Blender" % i, worst < 0.01, "worst %.4f" % worst)
	await main._export_godot("user://glb_map_export")
	while main.exporting:
		await process_frame
	var ex = JSON.parse_string(FileAccess.get_file_as_string("user://glb_map_export/objects.json"))
	check("Godot export keeps all objects", ex != null and ex.objects.size() == specs.size(), str(ex.objects.size() if ex else -1))
	var vmsg: String = ExportVerify.check(main, "user://glb_map_export")
	check("export matches the app (transforms, files, GLB open)", vmsg == "", vmsg)
	var mc := 0
	for f in DirAccess.get_files_at("user://glb_map_export/models"):
		if f.ends_with(".glb"):
			mc += 1
	check("every part has its model file", mc >= specs.size(), str(mc))
	# сохранение и повторное открытие сцены
	var json: String = main._scene_json()
	main._new_map()
	check("scene loads back", main._load_scene(json))
	main._reset_document()
	check("same object count after reload", main.objects.size() == specs.size())
	await process_frame
	var worst2 := 0.0
	for i in mini(main.objects.size(), specs.size()):
		var want: Transform3D = expected[i]
		var got := _all_world_points(main, i)
		var vs: PackedVector3Array = (_mesh(specs[i][0]) as ArrayMesh).surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		for v in vs:
			var w: Vector3 = want * v
			var best := INF
			for g in got:
				best = minf(best, w.distance_to(g))
			worst2 = maxf(worst2, best)
	check("after save/reload still in place", worst2 < 0.01, "worst %.4f" % worst2)
	print("FAILS ", fails)
	quit()
