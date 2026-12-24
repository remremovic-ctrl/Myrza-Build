extends SceneTree

const ExportVerify := preload("res://tests/export_verify.gd")
## Проверка в CI: открытие ZIP с картой.


func _initialize() -> void:
	_run()


func _run() -> void:
	var path := "user://smoke.zip"
	var zip := ZIPPacker.new()
	zip.open(path)
	zip.start_file("maps/test.pwn")
	zip.write_file("CreateObject(19379, 1.0, 2.0, 3.0, 0.0, 0.0, 90.0);\n".to_utf8_buffer())
	zip.close_file()
	zip.close()
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	for i in 3:
		await process_frame
	while not main.booted:
		await process_frame
	main._open_file(path)
	for i in 30:
		await process_frame
	if main.objects.size() != 1 or main.objects[0].model != 19379:
		_fail("pwn zip: objects = %d" % main.objects.size())
		return
	# Архив с моделью, текстурой и размещением в текстовом файле.
	main._import_zip("res://tests/pack.zip.bin")
	for i in 30:
		await process_frame
	if main.objects.size() != 1 or main.objects[0].model != 18495:
		_fail("pack: objects = %d" % main.objects.size())
		return
	var mesh = main.assets.get_mesh(18495)
	if mesh == null:
		_fail("pack: model not read")
		return
	if mesh.surface_get_material(0).albedo_texture == null:
		_fail("pack: texture not read")
		return
	if absf(main.objects[0].rot.z + 90.0) > 0.1 or main.nodes[0].get_child(0).has_meta("placeholder"):
		_fail("pack: rotation or node, rot = %s" % main.objects[0].rot)
		return
	# Повторное открытие берёт уже распакованные файлы.
	main._import_zip("res://tests/pack.zip.bin")
	for i in 30:
		await process_frame
	if main.objects.size() != 1 or main.nodes[0].get_child(0).has_meta("placeholder"):
		_fail("cached pack")
		return
	# Повторный запуск должен открыть ту же карту.
	main._remember_session()
	main._new_map()
	main._restore()
	for i in 10:
		await process_frame
	if main.objects.size() != 1 or main.objects[0].model != 18495:
		_fail("reopen: objects = %d" % main.objects.size())
		return
	# Модели читаются из архива без распаковки, в том числе из .img внутри него.
	var assets = main.assets
	if not FileAccess.file_exists("user://imports/pack.zip/mn_sobr.dff") or assets._bytes("mn_sobr.dff").is_empty():
		_fail("extract: %s" % str(assets.files.get("mn_sobr.dff")))
		return
	DirAccess.make_dir_recursive_absolute("user://imports/own")
	var art := FileAccess.open("user://imports/own/artconfig.txt", FileAccess.WRITE)
	art.store_string("AddSimpleModel(-1, 19379, -1000, \"my/house.dff\", \"my/house.txd\");\n")
	art.close()
	var numbered := FileAccess.open("user://imports/own/4040.dff", FileAccess.WRITE)
	numbered.store_8(0)
	numbered.close()
	var col := "COL3".to_ascii_buffer()
	col.resize(32)
	col.encode_u32(4, 24)
	var col_name := "mn_col".to_ascii_buffer()
	for i in col_name.size():
		col[8 + i] = col_name[i]
	col.encode_u16(30, 5555)
	var col_file := FileAccess.open("user://imports/own/pack.col", FileAccess.WRITE)
	col_file.store_buffer(col)
	col_file.close()
	var col_model := FileAccess.open("user://imports/own/mn_col.dff", FileAccess.WRITE)
	col_model.store_8(0)
	col_model.close()
	assets.merge_imports()
	if assets.defs.get(5555) != ["mn_col", "mn_col"]:
		_fail("col: %s" % str(assets.defs.get(5555)))
		return
	if assets.defs.get(-1000) != ["house", "house"] or assets.defs.get(4040) != ["4040", "4040"]:
		_fail("own models: %s %s" % [str(assets.defs.get(-1000)), str(assets.defs.get(4040))])
		return
	var body := PackedByteArray()
	body.resize(4096)
	for i in 2048:
		body[i] = i % 251
	var img := "VER2".to_ascii_buffer()
	img.resize(2048)
	img.encode_u32(4, 1)
	img.encode_u32(8, 1)
	img.encode_u16(12, 2)
	var label := "inside.dff".to_ascii_buffer()
	for i in label.size():
		img[16 + i] = label[i]
	img.append_array(body)
	var packer := ZIPPacker.new()
	packer.open("user://img.zip")
	packer.start_file("models/gta3.img")
	packer.write_file(img)
	packer.close_file()
	packer.close()
	var entry = assets.zip_entries("user://img.zip")[0]
	if not assets.zip_extract(entry, "user://out.img") or FileAccess.get_file_as_bytes("user://out.img") != img:
		_fail("img extract")
		return
	if assets.zip_read(entry) != img:
		_fail("zip read")
		return
	# Отчёт о недостающих моделях.
	var report: Dictionary = main._model_report()
	if report.missing != 0 or not "pack.zip" in report.text:
		_fail("report: " + report.text)
		return
	# Имя модели берётся из атрибута id в .map, текстура из любого txd.
	var parser = main.MapIO.new()
	parser.load_text("<map><object id=\"Kreml_NN1\" model=\"5291\" posX=\"1\" posY=\"2\" posZ=\"3\" rotX=\"0\" rotY=\"0\" rotZ=\"0\"/></map>", "map")
	assets.learn(parser.names)
	if assets.defs.get(5291) != ["kreml_nn1", "kreml_nn1"]:
		_fail("map names: %s" % str(assets.defs.get(5291)))
		return
	assets.merge_imports()
	if assets._find_texture("no_such_txd", "wall").is_empty():
		_fail("texture index")
		return
	# Экспорт GLB и повторное чтение.
	await main._export_map("user://test.glb")
	await process_frame
	var back = main._load_glb("user://test.glb")
	if back == null or main._meshes_of(back).is_empty():
		_fail("glb export")
		return
	back.free()
	# Вложенный архив.
	var inner := ZIPPacker.new()
	inner.open("user://inner.zip")
	inner.start_file("m.map")
	inner.write_file("<map><object id=\"a\" model=\"7\" posX=\"0\" posY=\"0\" posZ=\"0\" rotX=\"0\" rotY=\"0\" rotZ=\"0\"/></map>".to_utf8_buffer())
	inner.close_file()
	inner.close()
	var outer := ZIPPacker.new()
	outer.open("user://outer.zip")
	outer.start_file("inner.zip")
	outer.write_file(FileAccess.get_file_as_bytes("user://inner.zip"))
	outer.close_file()
	outer.close()
	main._new_map()
	main._import_zip("user://outer.zip")
	for i in 60:
		await process_frame
	if main.objects.size() != 1 or main.objects[0].model != 7:
		_fail("nested zip: %d" % main.objects.size())
		return
	# Большая карта: открыть, выделить всё, подвинуть пальцем, отменить.
	var lines := PackedStringArray()
	for i in 3000:
		lines.append("CreateObject(19379, %d.0, %d.0, 3.0, 0.0, 0.0, 0.0);" % [(i % 60) * 100 - 3000, (i / 60) * 100 - 2500])
	var big := FileAccess.open("user://big.pwn", FileAccess.WRITE)
	big.store_string("\n".join(lines))
	big.close()
	var started := Time.get_ticks_msec()
	main._open_file("user://big.pwn")
	for i in 10:
		await process_frame
	main._view_all()
	main._select_all()
	main._set_tool(1)
	var before: Vector3 = main.objects[10].pos
	main._begin_drag(Vector2(600, 300))
	main.moved = 100.0
	for i in 20:
		main._drag(Vector2(600 + i * 5, 300))
	if main.objects.size() != 3000 or main.objects[10].pos.is_equal_approx(before):
		_fail("big map drag")
		return
	main._undo()
	if not main.objects[10].pos.is_equal_approx(before):
		_fail("undo")
		return
	main._select_all()
	var x: float = main.objects[0].pos.x
	main._remember()
	main._lift(1.0)
	main._move_screen(Vector2(1, 0))
	if is_equal_approx(main.objects[0].pos.x, x) and is_equal_approx(main.objects[0].pos.z, 3.0):
		_fail("buttons")
		return
	# Грузятся только модели рядом с камерой.
	main._new_map()
	main.assets.defs[30001] = ["near", "near"]
	main.assets.defs[30002] = ["far", "far"]
	main._append({"model": 30001, "pos": Vector3(10, 0, 0), "rot": Vector3.ZERO, "src": -1})
	main._append({"model": 30002, "pos": Vector3(3000, 0, 0), "rot": Vector3.ZERO, "src": -1})
	main.target = Vector3.ZERO
	main.distance = 40.0
	main._queue_models(main._reach())
	if main.pending != [30001]:
		_fail("streaming queue: %s" % str(main.pending))
		return
	print("big map, ms: ", Time.get_ticks_msec() - started)
	# Полёт: вход, ход вперёд, выход.
	var fly_from: Vector3 = main.camera.global_position
	main._toggle_fly()
	main.stick_vec = Vector2(0, -1)
	for i in 10:
		await process_frame
	var moved: float = main.camera.global_position.distance_to(fly_from)
	main._toggle_fly()
	if not main.flying == false or moved < 1.0 or main.camera.global_position.distance_to(fly_from) < 1.0:
		_fail("fly: moved %f" % moved)
		return
	main.objects.append(main.objects[0].duplicate(true))
	main.autosave_needed = true
	main._notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	var saved := FileAccess.get_file_as_string("user://autosave.json")
	if not saved.contains("objects") or FileAccess.file_exists("user://autosave.json.tmp"):
		_fail("autosave on focus out")
		return
	main.target = Vector3(1234, 0, -987)
	main._update_camera()
	if absf(main.grid.position.x - 1200.0) > 1.0:
		_fail("grid does not follow")
		return
	# Точное касание: объект внутри большой коробки выбирается, а не коробка.
	main._set_marker(Vector3(10, 0, 10))
	if main._spawn_point() != Vector3(10, 0, 10):
		_fail("marker spawn")
		return
	main._clear_marker()
	# Текстура и цвет только на выбранное.
	main._select(0)
	var untouched: Node3D = main.nodes[main.nodes.size() - 1]
	main._set_game_texture("nonexistent")
	main._flat_colors()
	main.color_button.color = Color(1, 0, 0)
	main._apply_color()
	if main.objects[0].get("gtex", "") != "nonexistent" or not main.objects[0].get("flat", false) \
			or main.objects[0].get("color", "") != "ff0000" or main.objects[main.objects.size() - 1].has("gtex") \
			or not is_instance_valid(untouched):
		_fail("per-object look")
		return
	main._clear_look()
	if main.objects[0].has("gtex"):
		_fail("clear look")
		return
	main._select(0)
	main._start_eyedrop()
	if not main.eyedrop:
		_fail("eyedrop")
		return
	main.eyedrop = false
	# Посадка на землю: объект над плоскостью опускается на неё.
	main.objects.resize(main.nodes.size())
	var floor_mesh := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(50, 50)
	floor_mesh.mesh = plane
	floor_mesh.position = Vector3(500, 3, 500)
	main.add_child(floor_mesh)
	var cube := MeshInstance3D.new()
	cube.mesh = BoxMesh.new()
	var holder := Node3D.new()
	holder.add_child(cube)
	main.add_child(holder)
	holder.position = Vector3(500, 6, 500)
	main.objects.append({"model": 0, "pos": Vector3(500, -500, 6), "rot": Vector3.ZERO, "src": -1})
	main.nodes.append(holder)
	holder.set_meta("key", "x")
	main._select(main.nodes.size() - 1)
	var floor_node := Node3D.new()
	main.add_child(floor_node)
	floor_mesh.reparent(floor_node)
	main.objects.append({"model": 0, "pos": Vector3(500, -500, 3), "rot": Vector3.ZERO, "src": -1})
	main.nodes.append(floor_node)
	floor_node.set_meta("key", "y")
	main._select(main.nodes.size() - 2)
	main._to_ground()
	var z: float = main.objects[main.objects.size() - 2].pos.z
	if absf(z - 3.5) > 0.05:
		_fail("ground z=%f" % z)
		return
	var road_test := {"pts": [[0, 0, 0], [0, 0, -20], [10, 0, -40]], "t0": [0, 0, -1]}
	var road_samples: Array = main._road_samples(road_test)
	if road_samples.size() < 15 or road_samples[0][1].distance_to(Vector3(0, 0, -1)) > 0.05:
		_fail("road samples %d" % road_samples.size())
		return
	# Дорога: прямой кусок 20x10 вдоль X тянется по кривой.
	var strip := ArrayMesh.new()
	var sa := []
	sa.resize(Mesh.ARRAY_MAX)
	sa[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(0, 0, -5), Vector3(20, 0, -5), Vector3(20, 0, 5), Vector3(0, 0, -5), Vector3(20, 0, 5), Vector3(0, 0, 5)])
	sa[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 0), Vector2(1, 1), Vector2(0, 1)])
	var template := [{"arrays": sa, "mat": null, "xf": Transform3D.IDENTITY}]
	var style := {"axis": 0, "flip": false, "a0": 0.0, "a1": 20.0, "cc": 0.0, "yref": 0.0, "sc": 1.0, "as": 1.0}
	var bent: ArrayMesh = main._road_mesh_bent(style, main._road_samples(road_test), template, Vector3.ZERO)
	var bent_faces := bent.get_faces()
	if bent.get_surface_count() != 1 or bent_faces.size() < 300:
		_fail("road bent faces %d" % bent_faces.size())
		return
	var up := 0
	for k in range(0, bent_faces.size() - 2, 3):
		var n := (bent_faces[k + 1] - bent_faces[k]).cross(bent_faces[k + 2] - bent_faces[k])
		if n.y < 0.0:
			up += 1
	if up != 0 and up != bent_faces.size() / 3:
		_fail("road winding mixed")
		return
	# Скачать объект и вернуть обновлённым: позиция та же.
	var pick_index: int = main.nodes.size() - 2
	main._select(pick_index)
	var pos_before: Vector3 = main.objects[pick_index].pos
	var count_obj: int = main.objects.size()
	await main._download_picked("user://dl_test.zip")
	if not FileAccess.file_exists("user://dl_test.zip"):
		_fail("download zip")
		return
	main._select(pick_index)
	main._replace_from_file("user://dl_test.zip")
	if main.replace_dialog.visible:
		main.replace_dialog.hide()
		main._replace_apply(0)
	if main.objects.size() != count_obj or main.objects.back().model != -1 or main.objects.back().pos.distance_to(pos_before) > 0.01:
		_fail("replace object")
		return
	main._select(main.objects.size() - 1)
	main._copy_look()
	main._unify_look()
	if main.objects.back().get("flat", false) != true and main._dominant_texture(main.objects.size() - 1) != "":
		_fail("unify")
		return
	main._toggle_flat_all()
	main._toggle_flat_all()
	main.current_slot = ""
	main._autosave(true)
	if main._slot_index().is_empty() or not FileAccess.file_exists("user://slots/index.json"):
		_fail("slots index")
		return
	main._save_version()
	var versions := 0
	for row in main._slot_index():
		if str(row.id).begins_with("v"):
			versions += 1
	if versions < 1:
		_fail("version slot")
		return
	main._check_map()
	if main.check_groups.is_empty() or not main.check_groups.has("twin"):
		_fail("map check")
		return
	main.check_dialog.hide()
	var export_dir := "user://godot_export_test"
	await main._export_godot(export_dir)
	while main.exporting:
		await process_frame
	if not FileAccess.file_exists(export_dir + "/map.tscn") or not FileAccess.file_exists(export_dir + "/objects.json"):
		_fail("godot export")
		return
	var vmsg := ExportVerify.check(main, export_dir)
	if vmsg != "":
		_fail("godot verify: " + vmsg)
		return
	var project_zip := "user://project_test.zip"
	var count_before: int = main.objects.size()
	await main._save_project_zip(project_zip, true)
	main._new_map()
	var reopened: bool = await main._open_project_zip(project_zip)
	if not reopened or main.objects.size() != count_before:
		_fail("project zip %d/%d" % [main.objects.size(), count_before])
		return
	# зоны карты и отчёт
	var zs: Array = main._zones()
	if zs.is_empty() or main._model_report().text == "":
		_fail("zones")
		return
	var zdir := "user://godot_zone_test"
	main.export_subset = zs[0].duplicate()
	await main._export_godot(zdir)
	while main.exporting:
		await process_frame
	var zj = JSON.parse_string(FileAccess.get_file_as_string(zdir + "/objects.json"))
	if zj == null or zj.objects.size() != zs[0].size() or not main.export_subset.is_empty():
		_fail("zone export %d/%d" % [zj.objects.size() if zj else -1, zs[0].size()])
		return
	main._zone_only(zs[0])
	main._show_all()
	main._open_zones()
	main.zone_dialog.hide()
	# соседние, копия подряд, линейка
	main.picked = [0]
	main.selected = 0
	var n0: int = main.objects.size()
	main._select_neighbours()
	main._copy_chain(1.0)
	if main.objects.size() <= n0 or main._picked_box().size == Vector3.ZERO:
		_fail("chain copy")
		return
	main._toggle_ruler()
	main.ruler_pts = [Vector3(0, 0, 0), Vector3(3, 1, 4)]
	main._ruler_update()
	if not main.ruler_info.text.begins_with("Последний") or main.ruler_root.get_child_count() != 1:
		_fail("ruler")
		return
	main._toggle_ruler()
	OS.set_environment("MYRZA_BACKUP_TEST", "user://backup_test")
	main._mirror_backup(true)
	if not FileAccess.file_exists("user://backup_test/autosave.json") or not DirAccess.dir_exists_absolute("user://backup_test/slots"):
		_fail("backup mirror")
		return
	var gj := JSON.stringify({"chunk_size": 100, "objects": [{"model": 1337, "pos": [1, 2, 3], "rot": [0, 0, 90], "scale": 1.0, "file": "models/a.glb"}]})
	var gs: String = main._godot_to_scene(gj, "user://x")
	if not main._load_scene(gs) or main.objects.size() != 1 or main.objects[0].model != 1337 or not is_equal_approx(main.objects[0].rot.z, 90.0):
		_fail("godot folder reopen")
		return
	print("SMOKE OK")
	quit(0)


func _fail(reason: String) -> void:
	print("SMOKE FAIL: ", reason)
	quit(1)

