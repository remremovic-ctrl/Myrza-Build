extends RefCounted


## Сверка выгрузки для Годота с тем, что в приложении: переносы, модели, сцена, текстуры.
static func check(main, dir: String) -> String:
	var list = JSON.parse_string(FileAccess.get_file_as_string(dir + "/objects.json"))
	if list == null:
		return "objects.json"
	var project := dir.get_file()
	var rows := {}   # имя узла -> трансформ из tscn
	var da := DirAccess.open(dir + "/chunks")
	for f in da.get_files():
		var txt := FileAccess.get_file_as_string(dir + "/chunks/" + f)
		var ext := {}
		var cur := ""
		for line in txt.split("\n"):
			if line.begins_with("[ext_resource"):
				var pth := line.split('path="')[1].split('"')[0]
				var id := line.split('id="')[1].split('"')[0]
				ext[id] = pth
				var disk := pth.replace("res://" + project, dir)
				if not FileAccess.file_exists(disk):
					return "нет файла %s" % pth
			elif line.begins_with("[node") and "parent" in line:
				cur = line.split('name="')[1].split('"')[0]
				var eid := line.split('ExtResource("')[1].split('"')[0]
				rows[cur] = {"res": ext[eid]}
			elif line.begins_with("transform = ") and cur != "":
				rows[cur].t = str_to_var(line.substr(12))
	var bad := 0
	for o in list.objects:
		if o.file == "":
			continue
		var r = rows.get(o.name)
		if r == null:
			return "нет узла %s" % o.name
		var want: Transform3D = main.nodes[o.index].global_transform
		var got: Transform3D = r.t
		if want.origin.distance_to(got.origin) > 0.001 or not want.basis.is_equal_approx(got.basis):
			bad += 1
		if not str(r.res).ends_with(o.file):
			return "узел %s ссылается на %s, а не %s" % [o.name, r.res, o.file]
	if bad > 0:
		return "неверный трансформ у %d объектов" % bad
	var mdir := DirAccess.open(dir + "/models")
	for f in mdir.get_files():
		if not f.ends_with(".glb"):
			continue
		var doc := GLTFDocument.new()
		var st := GLTFState.new()
		if doc.append_from_file(dir + "/models/" + f, st) != OK:
			return "GLB не открылся: " + f
	return ""
