extends RefCounted
## Чтение и запись карт SAMP/CRMP (.pwn) и MTA (.map).
## Объект - словарь: model, pos (координаты GTA), rot (градусы), src (номер в исходном файле).
## При сохранении весь остальной код мода остаётся как был.

const NUM := "\\s*(-?[0-9]+(?:\\.[0-9]+)?)\\s*"

var text := ""
var kind := ""      # "pwn" или "map"
var found := 0      # сколько объектов было в исходном файле
var dynamic := false
var names := {}     # номер модели -> имя из атрибута id в .map


static func _pwn_regex() -> RegEx:
	var r := RegEx.new()
	r.compile("(Create(?:Dynamic)?Object(?:Ex)?)\\s*\\(" + NUM + "," + NUM + "," + NUM + "," + NUM + "," + NUM + "," + NUM + "," + NUM)
	return r


static func _tag_regex() -> RegEx:
	var r := RegEx.new()
	r.compile("<object\\s[^>]*>")
	return r


static func _attr(tag: String, attr_name: String) -> String:
	var r := RegEx.new()
	r.compile("\\s" + attr_name + "=\"([^\"]*)\"")
	var m := r.search(tag)
	return m.get_string(1) if m else ""


static func _set_attr(tag: String, attr_name: String, value: String) -> String:
	var r := RegEx.new()
	r.compile("\\s" + attr_name + "=\"[^\"]*\"")
	var m := r.search(tag)
	var piece := " " + attr_name + "=\"" + value + "\""
	if m:
		return tag.substr(0, m.get_start()) + piece + tag.substr(m.get_end())
	var cut := tag.length() - (2 if tag.ends_with("/>") else 1)
	return tag.substr(0, cut) + piece + tag.substr(cut)


static func num(v: float) -> String:
	return "%.4f" % v


func load_text(source: String, extension: String) -> Array:
	text = source
	names = {}
	kind = "map" if extension == "map" else "pwn"
	var out: Array = []
	if kind == "pwn":
		var r := _pwn_regex()
		var mat := RegEx.new()
		mat.compile("SetDynamicObjectMaterial\\s*\\(\\s*\\w+\\s*,\\s*(\\d+)\\s*,\\s*-?\\d+\\s*,\\s*\"([^\"]*)\"\\s*,\\s*\"([^\"]*)\"")
		for line in text.split("\n"):
			if line.strip_edges().begins_with("//"):
				continue
			if line.contains("SetDynamicObjectMaterial(") or line.contains("SetObjectMaterial("):
				var mm := mat.search(line)
				if mm and not out.is_empty():
					var txd := mm.get_string(2).to_lower()
					var tex := mm.get_string(3).to_lower()
					if txd != "none" and tex != "none" and tex != "":
						var table: Dictionary = out.back().get("mats", {})
						table[mm.get_string(1).to_int()] = tex + "|" + txd
						out.back()["mats"] = table
				continue
			var m := r.search(line)
			if m:
				out.append({
					"model": int(m.get_string(2).to_float()),
					"pos": Vector3(m.get_string(3).to_float(), m.get_string(4).to_float(), m.get_string(5).to_float()),
					"rot": Vector3(m.get_string(6).to_float(), m.get_string(7).to_float(), m.get_string(8).to_float()),
					"src": out.size(),
				})
	else:
		for m in _tag_regex().search_all(text):
			var tag: String = m.get_string()
			var label := _attr(tag, "id")
			if label != "" and not label.contains(" ") and not label.begins_with("editor_"):
				names[_attr(tag, "model").to_int()] = label.to_lower()
			out.append({
				"model": _attr(tag, "model").to_int(),
				"pos": Vector3(_attr(tag, "posX").to_float(), _attr(tag, "posY").to_float(), _attr(tag, "posZ").to_float()),
				"rot": Vector3(_attr(tag, "rotX").to_float(), _attr(tag, "rotY").to_float(), _attr(tag, "rotZ").to_float()),
				"src": out.size(),
			})
	found = out.size()
	return out


## target: "pwn" или "map". objects: только объекты игры (без GLB).
func save_text(objects: Array, target: String) -> String:
	if target == kind and text != "":
		return _patch_pwn(objects) if kind == "pwn" else _patch_map(objects)
	return _fresh(objects, target)


static func pwn_line(o: Dictionary, streamer: bool) -> String:
	var p: Vector3 = o.pos
	var r: Vector3 = o.rot
	var call_name := "CreateDynamicObject" if streamer else "CreateObject"
	return "%s(%d, %s, %s, %s, %s, %s, %s);" % [call_name, o.model, num(p.x), num(p.y), num(p.z), num(r.x), num(r.y), num(r.z)]


static func _map_tag(o: Dictionary, index: int) -> String:
	var p: Vector3 = o.pos
	var r: Vector3 = o.rot
	return "<object id=\"editor_%d\" model=\"%d\" interior=\"0\" dimension=\"0\" posX=\"%s\" posY=\"%s\" posZ=\"%s\" rotX=\"%s\" rotY=\"%s\" rotZ=\"%s\"></object>" % [index, o.model, num(p.x), num(p.y), num(p.z), num(r.x), num(r.y), num(r.z)]


func _fresh(objects: Array, target: String) -> String:
	var lines := PackedStringArray()
	if target == "map":
		lines.append("<map edf:definitions=\"editor_main\">")
		for i in objects.size():
			lines.append("    " + _map_tag(objects[i], i))
		lines.append("</map>")
	else:
		for o in objects:
			lines.append(pwn_line(o, dynamic))
	return "\n".join(lines) + "\n"


func _by_source(objects: Array) -> Dictionary:
	var d := {}
	for o in objects:
		if o.src >= 0:
			d[o.src] = o
	return d


func _patch_pwn(objects: Array) -> String:
	var keep := _by_source(objects)
	var r := _pwn_regex()
	var lines := text.split("\n")
	var index := 0
	var last := -1
	for i in lines.size():
		var line: String = lines[i]
		if line.strip_edges().begins_with("//"):
			continue
		var m := r.search(line)
		if not m:
			continue
		if keep.has(index):
			var o: Dictionary = keep[index]
			var p: Vector3 = o.pos
			var rot: Vector3 = o.rot
			var head := line.substr(0, m.get_start(2))
			var tail := line.substr(m.get_end(8))
			lines[i] = head + "%d, %s, %s, %s, %s, %s, %s" % [o.model, num(p.x), num(p.y), num(p.z), num(rot.x), num(rot.y), num(rot.z)] + tail
		else:
			lines[i] = "// удалено редактором: " + line.strip_edges()
		last = i
		index += 1
	var added := PackedStringArray()
	for o in objects:
		if o.src < 0:
			added.append("\t" + pwn_line(o, dynamic))
	var result := Array(lines)
	var at := last + 1 if last >= 0 else result.size()
	for j in added.size():
		result.insert(at + j, added[j])
	return "\n".join(PackedStringArray(result))


func _patch_map(objects: Array) -> String:
	var keep := _by_source(objects)
	var out := ""
	var from := 0
	var index := 0
	for m in _tag_regex().search_all(text):
		out += text.substr(from, m.get_start() - from)
		from = m.get_end()
		var tag: String = m.get_string()
		if keep.has(index):
			var o: Dictionary = keep[index]
			var p: Vector3 = o.pos
			var r: Vector3 = o.rot
			var values := {"model": str(o.model), "posX": num(p.x), "posY": num(p.y), "posZ": num(p.z), "rotX": num(r.x), "rotY": num(r.y), "rotZ": num(r.z)}
			for key in values:
				tag = _set_attr(tag, key, values[key])
			out += tag
		elif not tag.ends_with("/>"):
			var close := text.find("</object>", from)
			if close >= 0:
				from = close + 9
		index += 1
	out += text.substr(from)
	var added := ""
	var n := 0
	for o in objects:
		if o.src < 0:
			added += "    " + _map_tag(o, n) + "\n"
			n += 1
	var end := out.rfind("</map>")
	if end >= 0:
		out = out.substr(0, end) + added + out.substr(end)
	return out
