extends RefCounted
## Модели из ПК-версии GTA SA: архивы .img (VER2), описания .ide, модели .dff, текстуры .txd.

var defs := {}        # id -> [имя модели, имя txd]
var files := {}       # "name.dff" -> [путь, смещение, размер]
var txd_parent := {}
var max_texture := 16384   # по умолчанию текстуры как в игре; уменьшаются только по выбору в меню
const IMPORTS := "user://imports"
var learned := {}           # номер -> имя модели из открытых карт
var _tex_index = null      # имя текстуры -> txd
const NAMES := "user://names.json"
const DAYLIGHT := 90
const DAY_MIN := 150
var zips: Array = []       # архивы, из которых модели читаются без распаковки
var _meshes := {}
var _textures := {}
var _last_name := ""
var _last_data := PackedByteArray()


func scan(folder: String) -> String:
	_tex_index = null
	_last_name = ""
	defs.clear()
	files.clear()
	txd_parent.clear()
	_meshes.clear()
	_textures.clear()
	_scan_dir(folder, 0)
	_scan_packs(IMPORTS, 0)
	_read_cols()
	_numbered_models()
	_apply_learned()
	return "Моделей в IDE: %d, файлов DFF/TXD: %d" % [defs.size(), files.size()]


## Подключает всё распакованное из архивов.
func merge_imports() -> void:
	_tex_index = null
	_last_name = ""
	_meshes.clear()
	_textures.clear()
	_scan_packs(IMPORTS, 0)
	_read_cols()
	_numbered_models()
	_apply_learned()


func _scan_packs(path: String, depth: int) -> void:
	var dir := DirAccess.open(path)
	if dir == null or depth > 6:
		return
	for sub in dir.get_directories():
		_scan_packs(path.path_join(sub), depth + 1)
	for file in dir.get_files():
		var full := path.path_join(file)
		match file.get_extension().to_lower():
			"img":
				_read_img(full)
			"ide":
				_read_ide(full)
			"dff", "txd", "col":
				files[file.to_lower()] = [full, 0, -1]
			"txt", "dat", "cfg", "ini":
				for row in text_rows(full, 5):
					defs[row[0].to_int()] = [row[1].to_lower(), row[2].to_lower()]
				_read_simple_models(full)
			"pwn", "inc":
				_read_simple_models(full)


## Свои модели SA-MP/CRMP: AddSimpleModel(мир, основа, новый_id, "a.dff", "a.txd").
func _read_simple_models(path: String) -> void:
	var text := FileAccess.get_file_as_bytes(path)
	var pattern := RegEx.new()
	pattern.compile("AddSimpleModel(?:Timed)?\\s*\\(\\s*-?\\d+\\s*,\\s*-?\\d+\\s*,\\s*(-?\\d+)\\s*,\\s*\"([^\"]+)\"\\s*,\\s*\"([^\"]+)\"")
	for found in pattern.search_all(text.get_string_from_ascii()):
		var dff: String = found.get_string(2).get_file().get_basename().to_lower()
		var txd: String = found.get_string(3).get_file().get_basename().to_lower()
		defs[found.get_string(1).to_int()] = [dff, txd]


## В .col у каждой модели записаны имя и номер. Номер, общий для разных
## моделей, это заглушка - такие пропускаем. Описания из .ide и .txt главнее.
func _read_cols() -> void:
	var names := {}
	for file_name in files:
		if not file_name.ends_with(".col"):
			continue
		var b := _bytes(file_name)
		var p := 0
		while p + 32 <= b.size() and b.slice(p, p + 3).get_string_from_ascii() == "COL":
			var id := b.decode_u16(p + 30)
			var model_name := _cstr(b, p + 8, 22).to_lower()
			if not names.has(id):
				names[id] = {}
			names[id][model_name] = true
			p += 8 + b.decode_u32(p + 4)
	for id in names:
		if id > 0 and names[id].size() == 1 and not defs.has(id):
			var model_name: String = names[id].keys()[0]
			if files.has(model_name + ".dff"):
				defs[id] = [model_name, model_name]


## Модели, названные прямо номером (4040.dff), не требуют описания.
func _numbered_models() -> void:
	for file_name in files:
		if file_name.ends_with(".dff"):
			var base: String = file_name.get_basename()
			if base.is_valid_int() and not defs.has(base.to_int()):
				defs[base.to_int()] = [base, base]


## Строки вида "число, ..., ..." с заданным количеством полей.
static func text_rows(path: String, count: int) -> Array:
	var out: Array = []
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return out
	# Текст может быть в CP1251: нужные строки состоят только из ASCII.
	var bytes := f.get_buffer(f.get_length())
	for line in bytes.get_string_from_ascii().split("\n"):
		var parts := line.strip_edges().split(",")
		if parts.size() != count:
			continue
		var row := PackedStringArray()
		for part in parts:
			row.append(part.strip_edges())
		if row[0].is_valid_int():
			out.append(row)
	return out


## Отдельный .dff; текстуры берутся из .txd с тем же именем или из единственного .txd рядом.
func mesh_from_file(path: String) -> ArrayMesh:
	_last_name = ""
	var data := FileAccess.get_file_as_bytes(path)
	if data.is_empty():
		return null
	var key := path.get_basename().to_lower()
	var folder := path.get_base_dir()
	var found := ""
	var all: Array = []
	for file in DirAccess.get_files_at(folder):
		if file.get_extension().to_lower() == "txd":
			all.append(file)
			if file.get_basename().to_lower() == path.get_file().get_basename().to_lower():
				found = file
	if found == "" and all.size() == 1:
		found = all[0]
	_textures.erase(key)
	if found != "":
		files[key + ".txd"] = [folder.path_join(found), 0, -1]
	return _read_dff(data, key)


func _scan_dir(path: String, depth: int) -> void:
	var dir := DirAccess.open(path)
	if dir == null or depth > 5:
		return
	for sub in dir.get_directories():
		_scan_dir(path.path_join(sub), depth + 1)
	for file in dir.get_files():
		var full := path.path_join(file)
		match file.get_extension().to_lower():
			"img":
				_read_img(full)
			"ide":
				_read_ide(full)
			"dff", "txd":
				files[file.to_lower()] = [full, 0, -1]


func _read_img(path: String, base := 0) -> void:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return
	f.seek(base)
	if f.get_buffer(4).get_string_from_ascii() != "VER2":
		return
	var count := f.get_32()
	for i in count:
		var offset := base + f.get_32() * 2048
		var size := f.get_16()
		var size2 := f.get_16()
		var entry := _cstr(f.get_buffer(24), 0, 24).to_lower()
		if not files.has(entry):
			files[entry] = [path, offset, (size if size > 0 else size2) * 2048]


func _read_ide(path: String) -> void:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return
	var section := ""
	while not f.eof_reached():
		var line := f.get_line().strip_edges()
		if line == "" or line.begins_with("#"):
			continue
		if line in ["objs", "tobj", "anim", "txdp"]:
			section = line
		elif line == "end":
			section = ""
		elif section != "":
			var p := line.split(",")
			if section == "txdp" and p.size() >= 2:
				txd_parent[p[0].strip_edges().to_lower()] = p[1].strip_edges().to_lower()
			elif p.size() >= 3:
				defs[p[0].strip_edges().to_int()] = [p[1].strip_edges().to_lower(), p[2].strip_edges().to_lower()]


func _bytes(file_name: String) -> PackedByteArray:
	if not files.has(file_name):
		return PackedByteArray()
	var e: Array = files[file_name]
	if e.size() > 3:
		return zip_read(e)
	var f := FileAccess.open(e[0], FileAccess.READ)
	if f == null:
		return PackedByteArray()
	f.seek(e[1])
	return f.get_buffer(e[2] if e[2] >= 0 else f.get_length())


static func _cstr(b: PackedByteArray, at: int, length: int) -> String:
	var part := b.slice(at, at + length)
	var zero := part.find(0)
	if zero >= 0:
		part = part.slice(0, zero)
	return part.get_string_from_ascii()


## Дочерние блоки RenderWare внутри [from, to): [тип, начало данных, конец, версия].
static func _chunks(b: PackedByteArray, from: int, to: int) -> Array:
	var out: Array = []
	var p := from
	while p + 12 <= to:
		var type := b.decode_u32(p)
		var size := b.decode_u32(p + 4)
		if type == 0 or p + 12 + size > to:
			break
		out.append([type, p + 12, p + 12 + size, b.decode_u32(p + 8)])
		p += 12 + size
	return out


static func _child(list: Array, type: int) -> Array:
	for c in list:
		if c[0] == type:
			return c
	return []


## Модель уже прочитана (или прочитать её нечем).
func is_ready(model: int) -> bool:
	return _meshes.has(model) or not defs.has(model)


func get_mesh(model: int) -> ArrayMesh:
	if _meshes.has(model):
		return _meshes[model]
	var mesh: ArrayMesh = null
	if defs.has(model):
		var d: Array = defs[model]
		var data := _bytes(d[0] + ".dff")
		if not data.is_empty():
			mesh = _read_dff(data, d[1])
	_meshes[model] = mesh
	return mesh


func _read_dff(b: PackedByteArray, txd: String) -> ArrayMesh:
	var clump := _child(_chunks(b, 0, b.size()), 0x10)
	if clump.is_empty():
		return null
	var list := _child(_chunks(b, clump[1], clump[2]), 0x1A)
	if list.is_empty():
		return null
	var mesh := ArrayMesh.new()
	for g in _chunks(b, list[1], list[2]):
		if g[0] == 0x0F:
			_read_geometry(b, g, txd, mesh)
	return mesh if mesh.get_surface_count() > 0 else null


func _read_geometry(b: PackedByteArray, g: Array, txd: String, mesh: ArrayMesh) -> void:
	var kids := _chunks(b, g[1], g[2])
	var s := _child(kids, 0x01)
	var ml := _child(kids, 0x08)
	if s.is_empty() or ml.is_empty():
		return
	var p: int = s[1]
	var flags := b.decode_u32(p)
	var tri_count := b.decode_u32(p + 4)
	var vert_count := b.decode_u32(p + 8)
	p += 16
	var stamp: int = s[3]
	var version := stamp
	if stamp & 0xFFFF0000:
		version = (((stamp >> 14) & 0x3FF00) + 0x30000) | ((stamp >> 16) & 0x3F)
	if version < 0x34000:
		p += 12
	if flags & 0x01000000:
		return  # "нативная" геометрия консолей и телефонов не поддерживается

	var colors := PackedColorArray()
	if flags & 0x08:
		colors.resize(vert_count)
		for i in vert_count:
			# В игре поверх этих цветов добавляется дневной свет, иначе всё выходит тёмным.
			colors[i] = Color8(clampi(b[p] + DAYLIGHT, DAY_MIN, 255), clampi(b[p + 1] + DAYLIGHT, DAY_MIN, 255), clampi(b[p + 2] + DAYLIGHT, DAY_MIN, 255), b[p + 3])
			p += 4
	var uv_sets := (flags >> 16) & 0xFF
	if uv_sets == 0:
		uv_sets = 2 if flags & 0x80 else (1 if flags & 0x04 else 0)
	var uvs := PackedVector2Array()
	if uv_sets > 0:
		uvs.resize(vert_count)
		for i in vert_count:
			uvs[i] = Vector2(b.decode_float(p + i * 8), b.decode_float(p + i * 8 + 4))
		p += uv_sets * vert_count * 8

	var by_material := {}
	for i in tri_count:
		var v2 := b.decode_u16(p)
		var v1 := b.decode_u16(p + 2)
		var mat := b.decode_u16(p + 4)
		var v3 := b.decode_u16(p + 6)
		p += 8
		if not by_material.has(mat):
			by_material[mat] = []
		by_material[mat].append_array([v1, v3, v2])

	p += 16  # ограничивающая сфера
	var has_positions := b.decode_u32(p)
	var has_normals := b.decode_u32(p + 4)
	p += 8
	if has_positions == 0:
		return
	var verts := _read_vectors(b, p, vert_count)
	p += vert_count * 12
	var normals := PackedVector3Array()
	if has_normals:
		normals = _read_vectors(b, p, vert_count)

	# Настоящее деление по материалам лежит в BinMesh: игра берёт его.
	# В треугольниках у многих моделей везде стоит материал 0.
	var split := _read_bin_mesh(b, kids)
	if not split.is_empty():
		by_material = split
	if not uvs.is_empty():
		_rebase_uvs(uvs, by_material)

	var materials := _read_materials(b, ml, txd)
	for mat_id in by_material:
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		if not normals.is_empty():
			arrays[Mesh.ARRAY_NORMAL] = normals
		if not uvs.is_empty():
			arrays[Mesh.ARRAY_TEX_UV] = uvs
		if not colors.is_empty():
			arrays[Mesh.ARRAY_COLOR] = colors
		if by_material[mat_id].is_empty():
			continue
		arrays[Mesh.ARRAY_INDEX] = PackedInt32Array(by_material[mat_id])
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		if mat_id < materials.size():
			var material: StandardMaterial3D = materials[mat_id].duplicate()
			material.vertex_color_use_as_albedo = not colors.is_empty()
			material.vertex_color_is_srgb = true
			material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
			if normals.is_empty():
				material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			mesh.surface_set_material(mesh.get_surface_count() - 1, material)


## материал -> индексы вершин. Пусто, если блока BinMesh в модели нет.
func _read_bin_mesh(b: PackedByteArray, kids: Array) -> Dictionary:
	var out := {}
	var extension := _child(kids, 0x03)
	if extension.is_empty():
		return out
	var bin := _child(_chunks(b, extension[1], extension[2]), 0x50E)
	if bin.is_empty():
		return out
	var p: int = bin[1]
	var strip := b.decode_u32(p) == 1
	var count := b.decode_u32(p + 4)
	p += 12
	for m in count:
		if p + 8 > bin[2]:
			break
		var n := b.decode_u32(p)
		var material := b.decode_u32(p + 4)
		p += 8
		if p + n * 4 > bin[2]:
			break
		if not out.has(material):
			out[material] = []
		var list: Array = out[material]
		if strip:
			for i in range(n - 2):
				var x := b.decode_u32(p + i * 4)
				var y := b.decode_u32(p + i * 4 + 4)
				var z := b.decode_u32(p + i * 4 + 8)
				if x == y or y == z or x == z:
					continue
				if i % 2 == 0:
					list.append_array([x, z, y])
				else:
					list.append_array([x, y, z])
		else:
			for i in range(0, n - 2, 3):
				list.append_array([b.decode_u32(p + i * 4), b.decode_u32(p + i * 4 + 8), b.decode_u32(p + i * 4 + 4)])
		p += n * 4
	return out


## Сдвигает повторяющиеся координаты текстуры ближе к нулю на целое число.
## Картинка не меняется, но на слабых телефонах большие числа дают "кашу".
static func _rebase_uvs(uvs: PackedVector2Array, by_material: Dictionary) -> void:
	var parent := PackedInt32Array()
	parent.resize(uvs.size())
	for i in uvs.size():
		parent[i] = i
	for material in by_material:
		var list: Array = by_material[material]
		for i in range(0, list.size(), 3):
			var a := _root_of(parent, list[i])
			for k in [1, 2]:
				var other := _root_of(parent, list[i + k])
				if other != a:
					parent[other] = a
	var low := {}
	for i in uvs.size():
		var r := _root_of(parent, i)
		low[r] = uvs[i] if not low.has(r) else low[r].min(uvs[i])
	for i in uvs.size():
		uvs[i] -= low[_root_of(parent, i)].floor()


static func _root_of(parent: PackedInt32Array, i: int) -> int:
	while parent[i] != i:
		parent[i] = parent[parent[i]]
		i = parent[i]
	return i


## GTA (Z вверх) -> Godot (Y вверх).
static func _read_vectors(b: PackedByteArray, at: int, count: int) -> PackedVector3Array:
	var out := PackedVector3Array()
	out.resize(count)
	for i in count:
		var p := at + i * 12
		out[i] = Vector3(b.decode_float(p), b.decode_float(p + 8), -b.decode_float(p + 4))
	return out


func _read_materials(b: PackedByteArray, ml: Array, txd: String) -> Array:
	var kids := _chunks(b, ml[1], ml[2])
	var s := _child(kids, 0x01)
	var chunks: Array = kids.filter(func(c): return c[0] == 0x07)
	var out: Array = []
	var next := 0
	for i in b.decode_u32(s[1]):
		var reuse := b.decode_s32(s[1] + 4 + i * 4)
		if reuse >= 0 and reuse < out.size():
			out.append(out[reuse])
			continue
		var material := StandardMaterial3D.new()
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
		if next < chunks.size():
			var c: Array = chunks[next]
			next += 1
			var inner := _chunks(b, c[1], c[2])
			var st := _child(inner, 0x01)
			if not st.is_empty():
				var p: int = st[1] + 4
				material.albedo_color = Color8(b[p], b[p + 1], b[p + 2], b[p + 3])
				if b[p + 3] < 255:
					material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			var tex := _child(inner, 0x06)
			if not tex.is_empty():
				var strings: Array = _chunks(b, tex[1], tex[2]).filter(func(x): return x[0] == 0x02)
				if not strings.is_empty():
					var tex_name := _cstr(b, strings[0][1], strings[0][2] - strings[0][1]).to_lower()
					var found: Array = _find_texture(txd, tex_name)
					if not found.is_empty():
						material.resource_name = tex_name
						material.albedo_texture = found[0]
						if found[1]:
							material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		out.append(material)
	return out


## Возвращает [ImageTexture, есть_прозрачность] или пустой массив.
## Распаковываются только те текстуры, которые нужны моделям.
func _find_texture(txd: String, tex_name: String) -> Array:
	var current := txd
	for i in 4:
		var dict := _load_txd(current)
		if dict.at.has(tex_name):
			if not dict.ready.has(tex_name):
				_read_texture(_txd_bytes(current), dict.at[tex_name], dict.ready)
			return dict.ready.get(tex_name, [])
		if not txd_parent.has(current):
			break
		current = txd_parent[current]
	# Без описаний неизвестно, в каком txd текстура: ищем по всем.
	if _tex_index == null:
		_build_texture_index()
	if _tex_index.has(tex_name):
		var other: String = _tex_index[tex_name]
		var found := _load_txd(other)
		if found.at.has(tex_name):
			if not found.ready.has(tex_name):
				_read_texture(_txd_bytes(other), found.at[tex_name], found.ready)
			return found.ready.get(tex_name, [])
	return []


## Названия всех текстур из подключённых txd.
func texture_names() -> Array:
	if _tex_index == null:
		_build_texture_index()
	var out: Array = _tex_index.keys()
	out.sort()
	return out


## Читает из каждого txd только названия, не загружая картинки.
func _build_texture_index() -> void:
	_tex_index = {}
	for file_name in files:
		if not file_name.ends_with(".txd"):
			continue
		var e: Array = files[file_name]
		if e.size() > 3:
			continue
		var f := FileAccess.open(e[0], FileAccess.READ)
		if f == null:
			continue
		f.seek(e[1])
		if f.get_32() != 0x16:
			continue
		var end: int = e[1] + 12 + f.get_32()
		var p: int = e[1] + 12
		while p + 12 <= end:
			f.seek(p)
			var type := f.get_32()
			var size := f.get_32()
			if type == 0:
				break
			if type == 0x15:
				f.seek(p + 32)
				var tex_name := _cstr(f.get_buffer(32), 0, 32).to_lower()
				if not _tex_index.has(tex_name):
					_tex_index[tex_name] = file_name.get_basename()
			p += 12 + size


## Запоминает имена из карты, чтобы они работали и после перезапуска.
func learn(names: Dictionary) -> void:
	if names.is_empty():
		return
	for id in names:
		learned[id] = names[id]
	var f := FileAccess.open(NAMES, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(learned))
	_meshes.clear()
	_apply_learned()


func load_learned() -> void:
	var data = JSON.parse_string(FileAccess.get_file_as_string(NAMES)) if FileAccess.file_exists(NAMES) else null
	if data is Dictionary:
		for key in data:
			learned[key.to_int()] = data[key]


## Описания из .ide и .txt главнее, имена из карты дополняют их.
func _apply_learned() -> void:
	for id in learned:
		if not defs.has(id):
			defs[id] = [learned[id], learned[id]]


func _txd_bytes(txd: String) -> PackedByteArray:
	if _last_name != txd:
		_last_name = txd
		_last_data = _bytes(txd + ".txd")
	return _last_data


## Оглавление архива текстур: имя -> место в файле.
func _load_txd(txd: String) -> Dictionary:
	if _textures.has(txd):
		return _textures[txd]
	var out := {"at": {}, "ready": {}}
	_textures[txd] = out
	var b := _txd_bytes(txd)
	if b.is_empty():
		return out
	var root := _child(_chunks(b, 0, b.size()), 0x16)
	if root.is_empty():
		return out
	for native in _chunks(b, root[1], root[2]):
		if native[0] != 0x15:
			continue
		var s := _child(_chunks(b, native[1], native[2]), 0x01)
		if not s.is_empty():
			out.at[_cstr(b, s[1] + 8, 32).to_lower()] = s[1]
	return out


func _read_texture(b: PackedByteArray, p: int, out: Dictionary) -> void:
	var platform := b.decode_u32(p)
	if platform != 8 and platform != 9:
		return
	var tex_name := _cstr(b, p + 8, 32).to_lower()
	var raster := b.decode_u32(p + 72)
	var d3d := b.decode_u32(p + 76)
	var w := b.decode_u16(p + 80)
	var h := b.decode_u16(p + 82)
	var compression := b[p + 87]
	var q := p + 88
	var palette := PackedByteArray()
	if raster & 0x2000:
		palette = b.slice(q, q + 1024)
		q += 1024
	elif raster & 0x4000:
		return
	# Берём готовую уменьшенную копию из файла: так в разы быстрее.
	var mips := b[p + 85]
	var level := 1
	while maxi(w, h) > max_texture and level < mips:
		q += 4 + b.decode_u32(q)
		w = maxi(1, w >> 1)
		h = maxi(1, h >> 1)
		level += 1
	var size := b.decode_u32(q)
	var data := b.slice(q + 4, q + 4 + size)

	var format := -1
	var alpha := false
	if (platform == 9 and d3d == 0x31545844) or (platform == 8 and compression == 1):
		format = Image.FORMAT_DXT1
		alpha = (raster & 0x0F00) == 0x0100
	elif (platform == 9 and d3d == 0x33545844) or (platform == 8 and compression == 3):
		format = Image.FORMAT_DXT3
		alpha = true
	elif platform == 9 and d3d == 0x35545844:
		format = Image.FORMAT_DXT5
		alpha = true

	var img: Image
	if format >= 0:
		var bytes_needed := int(ceil(w / 4.0)) * int(ceil(h / 4.0)) * (8 if format == Image.FORMAT_DXT1 else 16)
		if data.size() < bytes_needed:
			return
		img = Image.create_from_data(w, h, false, format, data.slice(0, bytes_needed))
		if img == null or img.decompress() != OK:
			return
	else:
		var rgba := PackedByteArray()
		rgba.resize(w * h * 4)
		var kind := raster & 0x0F00
		for i in w * h:
			var c := [0, 0, 0, 255]
			if not palette.is_empty():
				var n := data[i] * 4
				c = [palette[n], palette[n + 1], palette[n + 2], palette[n + 3]]
			elif kind == 0x0500 or kind == 0x0600:
				c = [data[i * 4 + 2], data[i * 4 + 1], data[i * 4], data[i * 4 + 3] if kind == 0x0500 else 255]
			else:
				var v := data.decode_u16(i * 2)
				if kind == 0x0200:
					c = [(v >> 11) * 255 / 31, ((v >> 5) & 63) * 255 / 63, (v & 31) * 255 / 31, 255]
				elif kind == 0x0100:
					c = [((v >> 10) & 31) * 255 / 31, ((v >> 5) & 31) * 255 / 31, (v & 31) * 255 / 31, 255 if v & 0x8000 else 0]
				else:
					c = [((v >> 8) & 15) * 17, ((v >> 4) & 15) * 17, (v & 15) * 17, (v >> 12) * 17]
			if c[3] < 255:
				alpha = true
			for k in 4:
				rgba[i * 4 + k] = c[k]
		img = Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, rgba)
	var largest := maxi(img.get_width(), img.get_height())
	if largest > max_texture:
		var k := float(max_texture) / largest
		img.resize(maxi(1, int(img.get_width() * k)), maxi(1, int(img.get_height() * k)))
	img.generate_mipmaps()
	out[tex_name] = [ImageTexture.create_from_image(img), alpha]


# ---------- ZIP без распаковки ----------

## Оглавление архива. Запись: [архив, заголовок, сжатый размер, метод, размер, crc, имя].
static func zip_entries(path: String) -> Array:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return []
	var length := f.get_length()
	var tail_size := mini(length, 65557)
	f.seek(length - tail_size)
	var tail := f.get_buffer(tail_size)
	var at := tail.size() - 22
	while at >= 0 and tail.decode_u32(at) != 0x06054b50:
		at -= 1
	if at < 0:
		return []
	var count := tail.decode_u16(at + 10)
	var size := tail.decode_u32(at + 12)
	var start := tail.decode_u32(at + 16)
	if start >= length:
		return []
	f.seek(start)
	var dir := f.get_buffer(size)
	var out: Array = []
	var p := 0
	for i in count:
		if p + 46 > dir.size() or dir.decode_u32(p) != 0x02014b50:
			break
		var flags := dir.decode_u16(p + 8)
		var name_length := dir.decode_u16(p + 28)
		var raw := dir.slice(p + 46, p + 46 + name_length)
		for k in raw.size():
			if raw[k] > 127:
				raw[k] = 95
		var entry_name := raw.get_string_from_ascii()
		if not (flags & 1) and not entry_name.ends_with("/"):
			out.append([path, dir.decode_u32(p + 42), dir.decode_u32(p + 20), dir.decode_u16(p + 10), dir.decode_u32(p + 24), dir.decode_u32(p + 16), entry_name])
		p += 46 + name_length + dir.decode_u16(p + 30) + dir.decode_u16(p + 32)
	return out


static func _data_start(f: FileAccess, header: int) -> int:
	f.seek(header + 26)
	var name_length := f.get_16()
	var extra := f.get_16()
	return header + 30 + name_length + extra


## ZIP хранит "голый" deflate. Godot умеет gzip, поэтому добавляем к данным его обёртку.
static func _gzip_head() -> PackedByteArray:
	return PackedByteArray([31, 139, 8, 0, 0, 0, 0, 0, 0, 3])


static func _gzip_tail(e: Array) -> PackedByteArray:
	var tail := PackedByteArray()
	tail.resize(8)
	tail.encode_u32(0, e[5])
	tail.encode_u32(4, e[4])
	return tail


static func zip_read(e: Array) -> PackedByteArray:
	var f := FileAccess.open(e[0], FileAccess.READ)
	if f == null or e[4] == 0:
		return PackedByteArray()
	f.seek(_data_start(f, e[1]))
	var data := f.get_buffer(e[2])
	if e[3] == 0:
		return data
	if e[3] != 8:
		return PackedByteArray()
	var packed := _gzip_head()
	packed.append_array(data)
	packed.append_array(_gzip_tail(e))
	return packed.decompress(e[4], FileAccess.COMPRESSION_GZIP)


## Большой файл (например .img) распаковывается на диск по частям.
static func zip_extract(e: Array, out_path: String) -> bool:
	var f := FileAccess.open(e[0], FileAccess.READ)
	var out := FileAccess.open(out_path, FileAccess.WRITE)
	if f == null or out == null:
		return false
	f.seek(_data_start(f, e[1]))
	var left: int = e[2]
	if e[3] == 0:
		while left > 0:
			var part := f.get_buffer(mini(left, 1 << 20))
			if part.is_empty():
				return false
			out.store_buffer(part)
			left -= part.size()
		return true
	var gz := StreamPeerGZIP.new()
	gz.start_decompression(false, 1 << 20)
	var chunk := _gzip_head()
	var tail_sent := false
	var written := 0
	while true:
		var result := gz.put_partial_data(chunk)
		if result[0] != OK:
			return false
		var sent: int = result[1]
		chunk = chunk.slice(sent)
		var ready := gz.get_available_bytes()
		if ready > 0:
			out.store_buffer(gz.get_data(ready)[1])
			written += ready
		if not chunk.is_empty():
			if sent == 0 and ready == 0:
				break
		elif left > 0:
			chunk = f.get_buffer(mini(left, 65536))
			if chunk.is_empty():
				return false
			left -= chunk.size()
		elif not tail_sent:
			chunk = _gzip_tail(e)
			tail_sent = true
		elif ready == 0:
			break
	return written == e[4]


func _index_zips() -> void:
	for path in zips:
		if FileAccess.file_exists(path):
			add_zip(zip_entries(path))


## Только записывает, где что лежит. Сами файлы читаются, когда понадобятся.
func add_zip(entries: Array) -> void:
	for e in entries:
		var file_name: String = e[6].get_file().to_lower()
		var extension := file_name.get_extension()
		if extension == "dff" or extension == "txd":
			files[file_name] = e
		elif extension == "img" and e[3] == 0:
			var f := FileAccess.open(e[0], FileAccess.READ)
			if f:
				_read_img(e[0], _data_start(f, e[1]))
