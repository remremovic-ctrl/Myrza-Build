extends RefCounted
## Потоковая запись GLB: данные сразу уходят во временный файл, в памяти держится только описание.
## Каждая сетка пишется один раз, повторы объектов - просто узлы-ссылки.

var _tmp_path := "user://glb_export.bin"
var _bin: FileAccess = null
var _bin_len := 0
var _views: Array = []
var _accessors: Array = []
var _meshes: Array = []
var _materials: Array = []
var _textures: Array = []
var _images: Array = []
var _nodes: Array = []
var _mesh_ids := {}
var _mat_ids := {}
var _tex_ids := {}
var _shared := {}


func begin() -> bool:
	_bin = FileAccess.open(_tmp_path, FileAccess.WRITE)
	return _bin != null


func size_bytes() -> int:
	return _bin_len


func node_count() -> int:
	return _nodes.size()


func has_mesh(key: String) -> bool:
	return _mesh_ids.has(key)


func mesh_index(key: String) -> int:
	return _mesh_ids.get(key, -1)


func _put(bytes: PackedByteArray, target: int) -> int:
	var view := {"buffer": 0, "byteOffset": _bin_len, "byteLength": bytes.size()}
	if target != 0:
		view["target"] = target
	_bin.store_buffer(bytes)
	_bin_len += bytes.size()
	var pad := (4 - _bin_len % 4) % 4
	if pad > 0:
		var zeros := PackedByteArray()
		zeros.resize(pad)
		_bin.store_buffer(zeros)
		_bin_len += pad
	_views.append(view)
	return _views.size() - 1


func _accessor(view: int, component: int, count: int, type: String, lo = null, hi = null) -> int:
	var a := {"bufferView": view, "componentType": component, "count": count, "type": type}
	if lo != null:
		a["min"] = lo
		a["max"] = hi
	_accessors.append(a)
	return _accessors.size() - 1


static func _signature(m: Material) -> String:
	if m is BaseMaterial3D:
		var tex := ""
		if m.albedo_texture:
			tex = _tex_key(m)
		return "%s|%s|%d|%d|%d|%s" % [tex, m.albedo_color.to_html(true), m.transparency, m.cull_mode, 1 if m.vertex_color_use_as_albedo else 0, m.resource_name]
	return "none"


func signature_of(materials: Array) -> String:
	var out := ""
	for m in materials:
		out += _signature(m) + ";"
	return out


## Одна и та же текстура, прочитанная заново, узнаётся по коду «имя|txd», а не по объекту.
static func _tex_key(m: BaseMaterial3D) -> String:
	# Подмена текстуры (замена, заливка, слоты) не должна склеиваться со старой по коду из DFF.
	if m.has_meta("tex_id"):
		return "t:" + str(m.get_meta("tex_id"))
	if m.has_meta("code") and not str(m.get_meta("code")).ends_with("|?"):
		return "c:" + str(m.get_meta("code"))
	return str(m.albedo_texture.get_instance_id())


func _texture(tex: Texture2D, key: String) -> int:
	var id := key
	if _tex_ids.has(id):
		return _tex_ids[id]
	var image := tex.get_image()
	if image == null or image.is_empty():
		_tex_ids[id] = -1
		return -1
	if image.is_compressed():
		image.decompress()
	var has_alpha := image.detect_alpha() != Image.ALPHA_NONE
	image.convert(Image.FORMAT_RGBA8 if has_alpha else Image.FORMAT_RGB8)
	var png := image.save_png_to_buffer()
	image = null
	var view := _put(png, 0)
	png = PackedByteArray()
	_images.append({"bufferView": view, "mimeType": "image/png"})
	_textures.append({"source": _images.size() - 1})
	_tex_ids[id] = _textures.size() - 1
	return _tex_ids[id]


func _material(m: Material) -> int:
	var sig := _signature(m)
	if _mat_ids.has(sig):
		return _mat_ids[sig]
	var out := {"name": "material"}
	var pbr := {"metallicFactor": 0.0, "roughnessFactor": 1.0}
	if m is BaseMaterial3D:
		if m.resource_name != "":
			out["name"] = m.resource_name
		var c: Color = m.albedo_color.srgb_to_linear()
		pbr["baseColorFactor"] = [c.r, c.g, c.b, m.albedo_color.a]
		if m.albedo_texture:
			var t := _texture(m.albedo_texture, _tex_key(m))
			if t >= 0:
				pbr["baseColorTexture"] = {"index": t}
		if m.cull_mode == BaseMaterial3D.CULL_DISABLED:
			out["doubleSided"] = true
		if m.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR:
			out["alphaMode"] = "MASK"
			out["alphaCutoff"] = m.alpha_scissor_threshold
		elif m.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
			out["alphaMode"] = "BLEND"
		if m.has_meta("code"):
			out["extras"] = {"code": str(m.get_meta("code"))}
	out["pbrMetallicRoughness"] = pbr
	_materials.append(out)
	_mat_ids[sig] = _materials.size() - 1
	return _mat_ids[sig]


## Записывает сетку (если ключа ещё не было) и возвращает её номер. materials: по одному на поверхность.
func add_mesh(key: String, mesh: Mesh, materials: Array) -> int:
	if _mesh_ids.has(key):
		return _mesh_ids[key]
	var prims: Array = []
	var box := mesh.get_aabb()
	var lo := [box.position.x, box.position.y, box.position.z]
	var hi := [box.end.x, box.end.y, box.end.z]
	var local_shared := {}
	for s in mesh.get_surface_count():
		if mesh.surface_get_primitive_type(s) != Mesh.PRIMITIVE_TRIANGLES:
			continue
		var arrays: Array = mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		if verts.is_empty():
			continue
		var mat: Material = materials[s] if s < materials.size() else null
		var use_color: bool = mat is BaseMaterial3D and mat.vertex_color_use_as_albedo
		var attrs := {}
		var vkey := "p%d_%d" % [verts.size(), hash(verts)]
		if local_shared.has(vkey):
			attrs["POSITION"] = local_shared[vkey]
		else:
			attrs["POSITION"] = _accessor(_put(verts.to_byte_array(), 34962), 5126, verts.size(), "VEC3", lo, hi)
			local_shared[vkey] = attrs["POSITION"]
		var normals = arrays[Mesh.ARRAY_NORMAL]
		if normals is PackedVector3Array and normals.size() == verts.size():
			var nkey := "n%d_%d" % [normals.size(), hash(normals)]
			if not local_shared.has(nkey):
				local_shared[nkey] = _accessor(_put(normals.to_byte_array(), 34962), 5126, normals.size(), "VEC3")
			attrs["NORMAL"] = local_shared[nkey]
		var uvs = arrays[Mesh.ARRAY_TEX_UV]
		if uvs is PackedVector2Array and uvs.size() == verts.size():
			var ukey := "u%d_%d" % [uvs.size(), hash(uvs)]
			if not local_shared.has(ukey):
				local_shared[ukey] = _accessor(_put(uvs.to_byte_array(), 34962), 5126, uvs.size(), "VEC2")
			attrs["TEXCOORD_0"] = local_shared[ukey]
		var colors = arrays[Mesh.ARRAY_COLOR]
		if use_color and colors is PackedColorArray and colors.size() == verts.size():
			var ckey := "c%d_%d" % [colors.size(), hash(colors)]
			if not local_shared.has(ckey):
				local_shared[ckey] = _accessor(_put(colors.to_byte_array(), 34962), 5126, colors.size(), "VEC4")
			attrs["COLOR_0"] = local_shared[ckey]
		var idx = arrays[Mesh.ARRAY_INDEX]
		var index := PackedInt32Array()
		if idx is PackedInt32Array and idx.size() > 0:
			index = idx
		else:
			index.resize(verts.size() - verts.size() % 3)
			for k in index.size():
				index[k] = k
		# У Годота и glTF разный порядок обхода треугольников.
		index.reverse()
		var prim := {"attributes": attrs, "mode": 4}
		prim["indices"] = _accessor(_put(index.to_byte_array(), 34963), 5125, index.size(), "SCALAR")
		if mat:
			prim["material"] = _material(mat)
		prims.append(prim)
	if prims.is_empty():
		_mesh_ids[key] = -1
		return -1
	_meshes.append({"primitives": prims})
	_mesh_ids[key] = _meshes.size() - 1
	return _mesh_ids[key]


func add_node(node_name: String, mesh_id: int, xf: Transform3D) -> void:
	if mesh_id < 0:
		return
	var b := xf.basis
	var o := xf.origin
	_nodes.append({"name": node_name, "mesh": mesh_id, "matrix": [
		b.x.x, b.x.y, b.x.z, 0.0,
		b.y.x, b.y.y, b.y.z, 0.0,
		b.z.x, b.z.y, b.z.z, 0.0,
		o.x, o.y, o.z, 1.0]})


func finish(path: String) -> int:
	if _bin == null:
		return ERR_FILE_CANT_OPEN
	_bin.close()
	_bin = null
	var scene_nodes: Array = []
	for k in _nodes.size():
		scene_nodes.append(k)
	var doc := {"asset": {"version": "2.0", "generator": "Myrza Build"}, "scene": 0,
		"scenes": [{"nodes": scene_nodes}], "buffers": [{"byteLength": _bin_len}]}
	if not _nodes.is_empty():
		doc["nodes"] = _nodes
	if not _meshes.is_empty():
		doc["meshes"] = _meshes
	if not _materials.is_empty():
		doc["materials"] = _materials
	if not _textures.is_empty():
		doc["textures"] = _textures
		doc["images"] = _images
	if not _accessors.is_empty():
		doc["accessors"] = _accessors
		doc["bufferViews"] = _views
	var json := JSON.stringify(doc).to_utf8_buffer()
	while json.size() % 4 != 0:
		json.append(0x20)
	var out := FileAccess.open(path, FileAccess.WRITE)
	if out == null:
		return FileAccess.get_open_error()
	var total := 12 + 8 + json.size() + 8 + _bin_len
	out.store_32(0x46546C67)
	out.store_32(2)
	out.store_32(total)
	out.store_32(json.size())
	out.store_32(0x4E4F534A)
	out.store_buffer(json)
	out.store_32(_bin_len)
	out.store_32(0x004E4942)
	var src := FileAccess.open(_tmp_path, FileAccess.READ)
	if src == null:
		return FileAccess.get_open_error()
	while src.get_position() < src.get_length():
		out.store_buffer(src.get_buffer(1048576))
	src.close()
	out.close()
	DirAccess.remove_absolute(_tmp_path)
	return OK if FileAccess.get_open_error() == OK else FileAccess.get_open_error()
