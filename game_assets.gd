extends RefCounted
## Модели из ПК-версии GTA SA: архивы .img (VER2), описания .ide, модели .dff, текстуры .txd.

var defs := {}        # id -> [имя модели, имя txd]
var files := {}       # "name.dff" -> [путь, смещение, размер]
var txd_parent := {}
var max_texture := 16384   # по умолчанию текстуры как в игре; уменьшаются только по выбору в меню
const IMPORTS := "user://imports"
const BASE := "user://base"   # основа GTA SA: читается первой, файлы карты её перекрывают
var learned := {}           # номер -> имя модели из открытых карт
var col_index := {}      # имя модели -> [файл .col, смещение записи]
var _col_cache := {}
var _col_file := ""
var _col_data := PackedByteArray()
var _tex_index = null
var _tex_all: Array = []      # имя текстуры -> txd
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
	_texdb.clear()
	_texdb_alias.clear()
	_texdb_files.clear()
	_texdb_cache.clear()
	_scan_dir(folder, 0)
	_scan_packs(BASE, 0)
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
	_texdb_cache.clear()
	_scan_packs(BASE, 0)
	_scan_packs(IMPORTS, 0)
	_read_cols()
	_numbered_models()
	_apply_learned()


func _scan_packs(path: String, depth: int) -> void:
	var dir := DirAccess.open(path)
	if dir == null or depth > 14:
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
			"toc":
				if file.to_lower().ends_with(".dxt.toc"):
					_add_texdb(full)
			"txt", "dat", "cfg", "ini":
				if file.to_lower().ends_with(".dxt.dat"):
					continue   # текстуры мобильного клиента: огромный двоичный файл, не текст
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
			if not col_index.has(model_name):
				col_index[model_name] = [file_name, p]
			p += 8 + b.decode_u32(p + 4)
	for id in names:
		if id > 0 and names[id].size() == 1 and not defs.has(id):
			var model_name: String = names[id].keys()[0]
			if files.has(model_name + ".dff"):
				defs[id] = [model_name, model_name]


## Треугольники коллизии модели из .col в осях Godot (пусто, если записи нет).
func collision_triangles(model: int) -> PackedVector3Array:
	if not defs.has(model):
		return PackedVector3Array()
	var model_name: String = defs[model][0]
	if _col_cache.has(model_name):
		return _col_cache[model_name]
	var out := PackedVector3Array()
	if col_index.has(model_name):
		var at: Array = col_index[model_name]
		if _col_file != at[0]:
			_col_file = at[0]
			_col_data = _bytes(at[0])
		out = _parse_col(_col_data, at[1])
	_col_cache[model_name] = out
	return out


static func _gta_to_godot(p: Vector3) -> Vector3:
	return Vector3(p.x, p.z, -p.y)


static func _box_triangles(lo: Vector3, hi: Vector3, out: PackedVector3Array) -> void:
	var c := [
		Vector3(lo.x, lo.y, lo.z), Vector3(hi.x, lo.y, lo.z), Vector3(hi.x, hi.y, lo.z), Vector3(lo.x, hi.y, lo.z),
		Vector3(lo.x, lo.y, hi.z), Vector3(hi.x, lo.y, hi.z), Vector3(hi.x, hi.y, hi.z), Vector3(lo.x, hi.y, hi.z)]
	for f in [[0, 2, 1], [0, 3, 2], [4, 5, 6], [4, 6, 7], [0, 1, 5], [0, 5, 4], [2, 3, 7], [2, 7, 6], [1, 2, 6], [1, 6, 5], [3, 0, 4], [3, 4, 7]]:
		for k in f:
			out.append(_gta_to_godot(c[k]))


static func _sphere_triangles(centre: Vector3, radius: float, out: PackedVector3Array) -> void:
	# Грубый шар: 8 долей по 4 пояса достаточно для столбов и урн.
	var rings := 4
	var segments := 8
	for r in rings:
		var a0 := PI * r / rings
		var a1 := PI * (r + 1) / rings
		for s in segments:
			var b0 := TAU * s / segments
			var b1 := TAU * (s + 1) / segments
			var p00 := centre + radius * Vector3(sin(a0) * cos(b0), sin(a0) * sin(b0), cos(a0))
			var p01 := centre + radius * Vector3(sin(a0) * cos(b1), sin(a0) * sin(b1), cos(a0))
			var p10 := centre + radius * Vector3(sin(a1) * cos(b0), sin(a1) * sin(b0), cos(a1))
			var p11 := centre + radius * Vector3(sin(a1) * cos(b1), sin(a1) * sin(b1), cos(a1))
			for tri in [[p00, p10, p11], [p00, p11, p01]]:
				for q in tri:
					out.append(_gta_to_godot(q))


static func _vec(b: PackedByteArray, at: int) -> Vector3:
	return Vector3(b.decode_float(at), b.decode_float(at + 4), b.decode_float(at + 8))


## Разбор одной записи COL1, COL2 или COL3: грани, коробки и шары.
static func _parse_col(b: PackedByteArray, start: int) -> PackedVector3Array:
	var out := PackedVector3Array()
	if start + 32 > b.size():
		return out
	var kind := b.slice(start, start + 4).get_string_from_ascii()
	if kind == "COLL":
		var p := start + 32 + 40
		if p + 4 > b.size():
			return out
		var spheres := b.decode_u32(p)
		p += 4
		for i in spheres:
			if p + 20 > b.size():
				return out
			_sphere_triangles(_vec(b, p + 4), b.decode_float(p), out)
			p += 20
		p += 4
		var boxes := b.decode_u32(p)
		p += 4
		for i in boxes:
			if p + 28 > b.size():
				return out
			_box_triangles(_vec(b, p), _vec(b, p + 12), out)
			p += 28
		var vert_count := b.decode_u32(p)
		p += 4
		var vert_at := p
		p += vert_count * 12
		var face_count := b.decode_u32(p)
		p += 4
		for i in face_count:
			if p + 16 > b.size():
				return out
			var ids := [b.decode_u32(p), b.decode_u32(p + 4), b.decode_u32(p + 8)]
			p += 16
			if ids.max() >= vert_count:
				continue
			for k in ids:
				out.append(_gta_to_godot(_vec(b, vert_at + k * 12)))
		return out
	if kind != "COL2" and kind != "COL3":
		return out
	var base := start + 4
	var sphere_count := b.decode_u16(start + 72)
	var box_count := b.decode_u16(start + 74)
	var face_count2 := b.decode_u16(start + 76)
	var sphere_at := base + b.decode_u32(start + 84)
	var box_at := base + b.decode_u32(start + 88)
	var vert_at2 := base + b.decode_u32(start + 96)
	var face_at := base + b.decode_u32(start + 100)
	if sphere_count > 0 and b.decode_u32(start + 84) != 0:
		for i in sphere_count:
			var q := sphere_at + i * 20
			if q + 20 > b.size():
				break
			_sphere_triangles(_vec(b, q), b.decode_float(q + 12), out)
	if box_count > 0 and b.decode_u32(start + 88) != 0:
		for i in box_count:
			var q := box_at + i * 28
			if q + 28 > b.size():
				break
			_box_triangles(_vec(b, q), _vec(b, q + 12), out)
	if face_count2 > 0 and b.decode_u32(start + 100) != 0:
		for i in face_count2:
			var q := face_at + i * 8
			if q + 8 > b.size():
				break
			var ids2 := [b.decode_u16(q), b.decode_u16(q + 2), b.decode_u16(q + 4)]
			var ok := true
			var pts: Array = []
			for k in ids2:
				var v: int = vert_at2 + int(k) * 6
				if v + 6 > b.size():
					ok = false
					break
				pts.append(Vector3(b.decode_s16(v), b.decode_s16(v + 2), b.decode_s16(v + 4)) / 128.0)
			if ok:
				for pt in pts:
					out.append(_gta_to_godot(pt))
	return out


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
			"toc":
				if file.to_lower().ends_with(".dxt.toc"):
					_add_texdb(full)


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


## Забывает модель и прочитанные текстуры, чтобы освободить память.
func release(model: int) -> void:
	_meshes.erase(model)


func release_textures() -> void:
	_textures.clear()
	_texdb_cache.clear()
	_last_name = ""
	_last_data = PackedByteArray()


## Примерный объём прочитанных текстур в памяти (байт).
func texture_cache_bytes() -> int:
	var total := 0
	for key in _texdb_cache:
		var t: Array = _texdb_cache[key]
		if not t.is_empty() and t[0] is Texture2D:
			total += t[0].get_width() * t[0].get_height() * 5
	for txd in _textures:
		for name in _textures[txd].ready:
			var t = _textures[txd].ready[name]
			if t.size() > 0 and t[0] is Texture2D:
				total += t[0].get_width() * t[0].get_height() * 5
	return total + _last_data.size()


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
					if found.is_empty():
						# Текстуры нет в файлах (или формат не читается): имя всё равно запоминаем, чтобы её можно было заменить.
						material.resource_name = tex_name
						material.set_meta("code", tex_name + "|?")
					else:
						material.resource_name = tex_name
						material.set_meta("code", "%s|%s" % [tex_name, found[2] if found.size() > 2 else txd])
						material.albedo_texture = found[0]
						if found[1]:
							material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		if material.resource_name == "":
			material.resource_name = "(без текстуры)"
			material.set_meta("code", "(без текстуры)|?")
		out.append(material)
	return out


## Возвращает [ImageTexture, есть_прозрачность] или пустой массив.
## Распаковываются только те текстуры, которые нужны моделям.
func _find_texture(txd: String, tex_name: String) -> Array:
	if not _texdb.is_empty():
		var mobile := _texdb_find(tex_name)
		if not mobile.is_empty():
			return mobile
	var current := txd
	for i in 4:
		var dict := _load_txd(current)
		if dict.at.has(tex_name):
			if not dict.ready.has(tex_name):
				_read_texture(_txd_bytes(current), dict.at[tex_name], dict.ready)
			return _with_txd(dict.ready.get(tex_name, []), current)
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
			return _with_txd(found.ready.get(tex_name, []), other)
	return []


static func _with_txd(entry: Array, txd: String) -> Array:
	return [] if entry.is_empty() else [entry[0], entry[1], txd]


## Текстура по коду «имя|txd» (так различаются одноимённые текстуры из разных txd) или просто по имени.
func find_by_code(code: String) -> Array:
	var parts := code.split("|")
	if parts.size() == 2:
		return _find_texture(parts[1], parts[0])
	return _find_texture("", code)


## Все текстуры как коды «имя|txd», отсортированы по имени.
func texture_codes() -> Array:
	if _tex_index == null:
		_build_texture_index()
	var out := _tex_all.duplicate()
	out.sort()
	return out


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
	_tex_all = []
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
				_tex_all.append("%s|%s" % [tex_name, file_name.get_basename()])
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


# ---------- текстуры мобильного клиента (папка texdb) ----------
# Рядом лежат name.txt (список текстур), name.dxt.toc (смещения) и name.dxt.dat (сами текстуры).
# У каждой текстуры 12 байт заголовка: id(2), тип GL(2), ширина(2), высота|0x8000(2), размер(4),
# затем 4 байта режима (0 - блоки как есть, 1 - повторы сжаты: байт 1 и число N = ещё N-1 копий прошлого блока).

var _texdb := {}          # имя текстуры -> [файл .dat, начало, конец, база]
var _texdb_alias := {}    # имя -> имя настоящей текстуры (affiliate)
var _texdb_files := {}    # уже подключённые .toc
var _texdb_cache := {}


func texdb_count() -> int:
	return _texdb.size()


func _add_texdb(toc_path: String) -> void:
	if _texdb_files.has(toc_path):
		return
	var base := toc_path.substr(0, toc_path.length() - 8)
	var dat_path := base + ".dxt.dat"
	var txt_path := base + ".txt"
	if not FileAccess.file_exists(dat_path) or not FileAccess.file_exists(txt_path):
		return
	var toc := FileAccess.get_file_as_bytes(toc_path)
	var dat := FileAccess.open(dat_path, FileAccess.READ)
	if toc.size() < 8 or dat == null:
		return
	_texdb_files[toc_path] = true
	var length := dat.get_length()
	var count := (toc.size() - 4) / 4
	var db := base.get_file()
	var index := 0
	for line in FileAccess.get_file_as_string(txt_path).split("\n"):
		var text := line.strip_edges()
		if not text.begins_with("\""):
			continue
		var close := text.find("\"", 1)
		if close < 0:
			continue
		var tex_name := text.substr(1, close - 1).to_lower()
		if index >= count:
			break
		var start := toc.decode_u32(4 + index * 4)
		var finish := toc.decode_u32(8 + index * 4) if index + 1 < count else length
		index += 1
		var at := text.find("affiliate=")
		if at >= 0:
			var rest := text.substr(at + 10)
			var stop := rest.find("\"")
			var target := (rest.substr(0, stop) if stop >= 0 else rest).strip_edges().to_lower()
			if target != "" and target != tex_name:
				_texdb_alias[tex_name] = target
			continue
		if finish - start > 16 and not _texdb.has(tex_name):
			_texdb[tex_name] = [dat_path, start, finish, db]


## Число блоков во всей цепочке уменьшенных копий.
static func _mip_blocks(w: int, h: int) -> int:
	var total := 0
	while true:
		total += maxi(1, (w + 3) / 4) * maxi(1, (h + 3) / 4)
		if w == 1 and h == 1:
			break
		w = maxi(1, w / 2)
		h = maxi(1, h / 2)
	return total


func _texdb_find(tex_name: String) -> Array:
	var key := tex_name.to_lower()
	if _texdb_cache.has(key):
		return _texdb_cache[key]
	var target := key
	var hops := 0
	while _texdb_alias.has(target) and hops < 4:
		target = _texdb_alias[target]
		hops += 1
	var out: Array = []
	if _texdb.has(target):
		out = _texdb_decode(_texdb[target])
	_texdb_cache[key] = out
	return out


func _texdb_decode(e: Array) -> Array:
	var f := FileAccess.open(e[0], FileAccess.READ)
	if f == null:
		return []
	f.seek(e[1])
	var head := f.get_buffer(16)
	if head.size() < 16:
		return []
	var gl := head.decode_u16(2)
	var w := head.decode_u16(4)
	var h := head.decode_u16(6) & 0x7FFF
	var mode := head.decode_u32(12)
	var format := -1
	var block := 16
	if gl == 0x83F0 or gl == 0x83F1:
		format = Image.FORMAT_DXT1
		block = 8
	elif gl == 0x83F2:
		format = Image.FORMAT_DXT3
	elif gl == 0x83F3:
		format = Image.FORMAT_DXT5
	if format < 0 or w < 1 or h < 1 or mode > 1:
		return []
	var need := maxi(1, (w + 3) / 4) * maxi(1, (h + 3) / 4) * block
	var body := f.get_buffer(maxi(0, int(e[2]) - int(e[1]) - 16))
	var data := PackedByteArray()
	if mode == 0:
		if body.size() < need:
			return []
		data = body.slice(0, need)
	else:
		var prev := PackedByteArray()
		prev.resize(block)
		var p := 0
		var n := body.size()
		var total := 0
		while p < n:
			if body[p] == 1:
				if p + 1 >= n:
					return []
				var again := body[p + 1] - 1
				p += 2
				total += again
				if data.size() < need:
					for k in again:
						data.append_array(prev)
			else:
				if p + block > n:
					return []
				prev = body.slice(p, p + block)
				if data.size() < need:
					data.append_array(prev)
				p += block
				total += 1
		# Проверка: блоков должно быть примерно как в полной цепочке уменьшенных копий, иначе формат не тот.
		var expected := _mip_blocks(w, h)
		if data.size() < need or total > expected or total < expected - 3:
			return []
		data = data.slice(0, need)
	var img := Image.create_from_data(w, h, false, format, data)
	if img == null or img.decompress() != OK:
		return []
	var alpha := img.detect_alpha() != Image.ALPHA_NONE
	var largest := maxi(w, h)
	if largest > max_texture:
		var k := float(max_texture) / largest
		img.resize(maxi(1, int(w * k)), maxi(1, int(h * k)))
	img.generate_mipmaps()
	return [ImageTexture.create_from_image(img), alpha, e[3]]


# ---------- ZIP без распаковки ----------

## Оглавление архива. Запись: [архив, заголовок, сжатый размер, метод, размер, crc, имя].
static var zip_encrypted := 0   # сколько файлов в последнем прочитанном архиве зашифровано (их не прочитать)
static var zip_total := 0


static func zip_entries(path: String) -> Array:
	zip_encrypted = 0
	zip_total = 0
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
	# ZIP64 (архивы больше 4 ГБ или больше 65535 файлов): настоящие числа лежат в отдельной записи.
	var locator := at - 20
	if locator >= 0 and tail.decode_u32(locator) == 0x07064b50:
		f.seek(tail.decode_u64(locator + 8))
		var record := f.get_buffer(56)
		if record.size() == 56 and record.decode_u32(0) == 0x06064b50:
			count = record.decode_u64(32)
			size = record.decode_u64(40)
			start = record.decode_u64(48)
	if start >= length:
		return []
	f.seek(start)
	var dir := f.get_buffer(size)
	var out: Array = []
	var p := 0
	# Идём по оглавлению до конца, а не по счётчику: он бывает неверным.
	while p + 46 <= dir.size():
		if dir.decode_u32(p) != 0x02014b50:
			break
		var flags := dir.decode_u16(p + 8)
		var name_length := dir.decode_u16(p + 28)
		var packed_size := dir.decode_u32(p + 20)
		var plain_size := dir.decode_u32(p + 24)
		var header_at := dir.decode_u32(p + 42)
		if packed_size == 0xFFFFFFFF or plain_size == 0xFFFFFFFF or header_at == 0xFFFFFFFF:
			var q := p + 46 + name_length
			var extra_end := q + dir.decode_u16(p + 30)
			while q + 4 <= extra_end:
				var tag := dir.decode_u16(q)
				var ln := dir.decode_u16(q + 2)
				if tag == 1:
					var r := q + 4
					if plain_size == 0xFFFFFFFF:
						plain_size = dir.decode_u64(r)
						r += 8
					if packed_size == 0xFFFFFFFF:
						packed_size = dir.decode_u64(r)
						r += 8
					if header_at == 0xFFFFFFFF:
						header_at = dir.decode_u64(r)
					break
				q += 4 + ln
		var raw := dir.slice(p + 46, p + 46 + name_length)
		for k in raw.size():
			if raw[k] > 127:
				raw[k] = 95
		var entry_name := raw.get_string_from_ascii()
		if not entry_name.ends_with("/"):
			zip_total += 1
		if flags & 1:
			zip_encrypted += 1
		elif not entry_name.ends_with("/"):
			out.append([path, header_at, packed_size, dir.decode_u16(p + 10), plain_size, dir.decode_u32(p + 16), entry_name])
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
