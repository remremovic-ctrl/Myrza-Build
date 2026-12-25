class_name GlbLazy
extends RefCounted
## Чтение очень больших GLB по частям: в память идёт только JSON-описание (узлы, меши),
## а вершины и картинки читаются из файла только для тех объектов, что рядом с камерой.

const MAGIC := 0x46546C67
const CHUNK_JSON := 0x4E4F534A
const CHUNK_BIN := 0x004E4942

var path := ""
var file: FileAccess
var json := {}
var bin_start := 0
var bin_len := 0
## Объекты сцены в порядке обхода: [{mesh, xf, name}]
var parts: Array = []
var cache_bytes := 0
var error := ""
var mesh_cache := {}
var mat_cache := {}
var tex_cache := {}


func open(p: String) -> bool:
	path = p
	file = FileAccess.open(p, FileAccess.READ)
	if file == null:
		error = "файл не открылся"
		return false
	if file.get_32() != MAGIC:
		error = "это не GLB"
		return false
	file.get_32()
	file.get_32()
	var jl := file.get_32()
	if file.get_32() != CHUNK_JSON:
		error = "нет JSON в GLB"
		return false
	var text := file.get_buffer(jl).get_string_from_utf8()
	var parsed = JSON.parse_string(text)
	text = ""
	if typeof(parsed) != TYPE_DICTIONARY:
		error = "JSON не читается"
		return false
	json = parsed
	# BIN-блок идёт сразу за JSON; сами данные не читаем.
	if file.get_position() + 8 <= file.get_length():
		bin_len = file.get_32()
		if file.get_32() == CHUNK_BIN:
			bin_start = file.get_position()
	if bin_start == 0:
		error = "нет бинарных данных в GLB"
		return false
	var exts: Array = json.get("extensionsRequired", [])
	for e in exts:
		if str(e) in ["KHR_draco_mesh_compression", "EXT_meshopt_compression"]:
			error = "GLB сжат (%s): в Блендере выгрузите без сжатия" % str(e)
			return false
	_collect_parts()
	return true


static func _local(n: Dictionary) -> Transform3D:
	if n.has("matrix") and n.matrix.size() == 16:
		var m: Array = n.matrix
		return Transform3D(Basis(Vector3(m[0], m[1], m[2]), Vector3(m[4], m[5], m[6]), Vector3(m[8], m[9], m[10])), Vector3(m[12], m[13], m[14]))
	var t := Vector3.ZERO
	var s := Vector3.ONE
	var q := Quaternion.IDENTITY
	if n.has("translation"):
		t = Vector3(n.translation[0], n.translation[1], n.translation[2])
	if n.has("scale"):
		s = Vector3(n.scale[0], n.scale[1], n.scale[2])
	if n.has("rotation"):
		q = Quaternion(n.rotation[0], n.rotation[1], n.rotation[2], n.rotation[3]).normalized()
	return Transform3D(Basis(q).scaled_local(s), t)


func _collect_parts() -> void:
	var nodes: Array = json.get("nodes", [])
	var scenes: Array = json.get("scenes", [])
	var roots: Array = []
	if scenes.size() > 0:
		roots = scenes[int(json.get("scene", 0)) % scenes.size()].get("nodes", [])
	else:
		var child := {}
		for n in nodes:
			for c in n.get("children", []):
				child[int(c)] = true
		for i in nodes.size():
			if not child.has(i):
				roots.append(i)
	# Обход вглубь в порядке детей, без рекурсии (деревья бывают глубокими).
	var stack: Array = []
	for k in range(roots.size() - 1, -1, -1):
		stack.append([int(roots[k]), Transform3D.IDENTITY])
	var guard := 0
	while not stack.is_empty() and guard < 5000000:
		guard += 1
		var item: Array = stack.pop_back()
		var idx: int = item[0]
		if idx < 0 or idx >= nodes.size():
			continue
		var n: Dictionary = nodes[idx]
		var g: Transform3D = item[1] * _local(n)
		if n.has("mesh"):
			parts.append({"mesh": int(n.mesh), "xf": g, "name": str(n.get("name", "mesh_%d" % idx))})
		var kids: Array = n.get("children", [])
		for k in range(kids.size() - 1, -1, -1):
			stack.append([int(kids[k]), g])


func _view_range(view_index: int) -> Array:
	var v: Dictionary = json.bufferViews[view_index]
	return [bin_start + int(v.get("byteOffset", 0)), int(v.byteLength), int(v.get("byteStride", 0))]


const _COMPONENTS := {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}


## Читает accessor в плоский массив чисел (float).
func _read_floats(acc_i: int) -> PackedFloat32Array:
	var a: Dictionary = json.accessors[acc_i]
	var count := int(a.count)
	var comps: int = _COMPONENTS.get(str(a.type), 1)
	var out := PackedFloat32Array()
	if not a.has("bufferView"):
		out.resize(count * comps)
		return out
	var vr := _view_range(int(a.bufferView))
	var ct := int(a.componentType)
	var csize := 4
	if ct == 5120 or ct == 5121:
		csize = 1
	elif ct == 5122 or ct == 5123:
		csize = 2
	var elem := csize * comps
	var stride: int = vr[2] if vr[2] > 0 else elem
	var start: int = vr[0] + int(a.get("byteOffset", 0))
	file.seek(start)
	var span := stride * (count - 1) + elem if count > 0 else 0
	var raw := file.get_buffer(span)
	var norm: bool = a.get("normalized", false)
	if ct == 5126 and stride == elem:
		return raw.to_float32_array()
	out.resize(count * comps)
	for i in count:
		var base := i * stride
		for c in comps:
			var o := base + c * csize
			var val := 0.0
			match ct:
				5126:
					val = raw.decode_float(o)
				5121:
					val = float(raw.decode_u8(o))
					if norm:
						val /= 255.0
				5123:
					val = float(raw.decode_u16(o))
					if norm:
						val /= 65535.0
				5120:
					val = float(raw.decode_s8(o))
					if norm:
						val = maxf(val / 127.0, -1.0)
				5122:
					val = float(raw.decode_s16(o))
					if norm:
						val = maxf(val / 32767.0, -1.0)
				5125:
					val = float(raw.decode_u32(o))
			out[i * comps + c] = val
	return out


func _read_indices(acc_i: int) -> PackedInt32Array:
	var a: Dictionary = json.accessors[acc_i]
	var count := int(a.count)
	var out := PackedInt32Array()
	var vr := _view_range(int(a.bufferView))
	var ct := int(a.componentType)
	var start: int = vr[0] + int(a.get("byteOffset", 0))
	file.seek(start)
	if ct == 5125:
		return file.get_buffer(count * 4).to_int32_array()
	out.resize(count)
	if ct == 5123:
		var raw := file.get_buffer(count * 2)
		for i in count:
			out[i] = raw.decode_u16(i * 2)
	else:
		var raw := file.get_buffer(count)
		for i in count:
			out[i] = raw[i]
	return out


func _texture(tex_i: int) -> Texture2D:
	if tex_cache.has(tex_i):
		return tex_cache[tex_i]
	var tex: Texture2D = null
	var textures: Array = json.get("textures", [])
	if tex_i >= 0 and tex_i < textures.size() and textures[tex_i].has("source"):
		var img: Dictionary = json.images[int(textures[tex_i].source)]
		if img.has("bufferView"):
			var vr := _view_range(int(img.bufferView))
			file.seek(vr[0])
			var bytes := file.get_buffer(vr[1])
			var image := Image.new()
			var err := ERR_FILE_UNRECOGNIZED
			var mime := str(img.get("mimeType", ""))
			if mime == "image/png" or bytes.slice(0, 4) == PackedByteArray([0x89, 0x50, 0x4E, 0x47]):
				err = image.load_png_from_buffer(bytes)
			elif mime == "image/jpeg" or bytes.slice(0, 2) == PackedByteArray([0xFF, 0xD8]):
				err = image.load_jpg_from_buffer(bytes)
			elif mime == "image/webp":
				err = image.load_webp_from_buffer(bytes)
			if err == OK:
				image.generate_mipmaps()
				tex = ImageTexture.create_from_image(image)
				cache_bytes += int(image.get_width() * image.get_height() * 5.4)
	tex_cache[tex_i] = tex
	return tex


func _material(mat_i: int) -> Material:
	if mat_cache.has(mat_i):
		return mat_cache[mat_i]
	var m := StandardMaterial3D.new()
	m.roughness = 1.0
	var mats: Array = json.get("materials", [])
	if mat_i >= 0 and mat_i < mats.size():
		var d: Dictionary = mats[mat_i]
		m.resource_name = str(d.get("name", ""))
		var pbr: Dictionary = d.get("pbrMetallicRoughness", {})
		var f: Array = pbr.get("baseColorFactor", [1, 1, 1, 1])
		m.albedo_color = Color(f[0], f[1], f[2], f[3])
		m.metallic = float(pbr.get("metallicFactor", 0.0))
		m.roughness = float(pbr.get("roughnessFactor", 1.0))
		if pbr.has("baseColorTexture"):
			var t := _texture(int(pbr.baseColorTexture.index))
			if t:
				m.albedo_texture = t
		var mode := str(d.get("alphaMode", "OPAQUE"))
		if mode == "MASK":
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
			m.alpha_scissor_threshold = float(d.get("alphaCutoff", 0.5))
		elif mode == "BLEND":
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		if d.get("doubleSided", false):
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
		if d.has("emissiveFactor"):
			var e: Array = d.emissiveFactor
			if e[0] > 0 or e[1] > 0 or e[2] > 0:
				m.emission_enabled = true
				m.emission = Color(e[0], e[1], e[2])
	mat_cache[mat_i] = m
	return m


## Меш по номеру из GLB; null, если не удалось.
func get_mesh(mesh_i: int) -> ArrayMesh:
	if mesh_cache.has(mesh_i):
		return mesh_cache[mesh_i]
	var meshes: Array = json.get("meshes", [])
	if mesh_i < 0 or mesh_i >= meshes.size():
		return null
	var mesh := ArrayMesh.new()
	for prim in meshes[mesh_i].get("primitives", []):
		if int(prim.get("mode", 4)) != 4 or not prim.get("attributes", {}).has("POSITION"):
			continue
		var attrs: Dictionary = prim.attributes
		var pos := _vec3(_read_floats(int(attrs.POSITION)))
		if pos.is_empty():
			continue
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = pos
		var has_normals := attrs.has("NORMAL")
		if has_normals:
			arrays[Mesh.ARRAY_NORMAL] = _vec3(_read_floats(int(attrs.NORMAL)))
		if attrs.has("TEXCOORD_0"):
			arrays[Mesh.ARRAY_TEX_UV] = _vec2(_read_floats(int(attrs.TEXCOORD_0)))
		if attrs.has("COLOR_0"):
			var acc: Dictionary = json.accessors[int(attrs.COLOR_0)]
			var cf := _read_floats(int(attrs.COLOR_0))
			var cc: int = _COMPONENTS.get(str(acc.type), 3)
			var cols := PackedColorArray()
			cols.resize(pos.size())
			for i in pos.size():
				cols[i] = Color(cf[i * cc], cf[i * cc + 1], cf[i * cc + 2], cf[i * cc + 3] if cc == 4 else 1.0)
			arrays[Mesh.ARRAY_COLOR] = cols
		var idx: PackedInt32Array
		if prim.has("indices"):
			idx = _read_indices(int(prim.indices))
		else:
			idx = PackedInt32Array()
			idx.resize(pos.size())
			for i in pos.size():
				idx[i] = i
		# В Godot лицевая сторона по часовой стрелке, в glTF против: меняем порядок вершин, как делает импорт Годота.
		var tri := idx.size() / 3
		for t in tri:
			var b := t * 3
			var tmp := idx[b + 1]
			idx[b + 1] = idx[b + 2]
			idx[b + 2] = tmp
		arrays[Mesh.ARRAY_INDEX] = idx
		if not has_normals:
			var st := SurfaceTool.new()
			st.create_from_arrays(arrays)
			st.generate_normals()
			arrays = st.commit_to_arrays()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(mesh.get_surface_count() - 1, _material(int(prim.get("material", -1))))
		cache_bytes += pos.size() * 40 + idx.size() * 4
	if mesh.get_surface_count() == 0:
		mesh_cache[mesh_i] = null
		return null
	mesh_cache[mesh_i] = mesh
	return mesh


static func _vec3(f: PackedFloat32Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	var n := f.size() / 3
	out.resize(n)
	for i in n:
		out[i] = Vector3(f[i * 3], f[i * 3 + 1], f[i * 3 + 2])
	return out


static func _vec2(f: PackedFloat32Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	var n := f.size() / 2
	out.resize(n)
	for i in n:
		out[i] = Vector2(f[i * 2], f[i * 2 + 1])
	return out


func clear_cache() -> void:
	mesh_cache.clear()
	mat_cache.clear()
	tex_cache.clear()
	cache_bytes = 0
