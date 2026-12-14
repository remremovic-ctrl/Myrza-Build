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
	if main.objects.size() == 1 and main.objects[0].model == 19379:
		print("SMOKE OK")
		quit(0)
	else:
		print("SMOKE FAIL: objects = ", main.objects.size())
		quit(1)
