extends SceneTree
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
	print("SMOKE OK")
	quit(0)


func _fail(reason: String) -> void:
	print("SMOKE FAIL: ", reason)
	quit(1)
