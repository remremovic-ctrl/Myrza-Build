extends RefCounted
## Расчёты для «Трассировки дороги»: сглаживание, выбор пути по кускам дороги,
## длина, повороты, перепады высоты, участки, полоса для отрисовки.
## Всё в осях Godot (X, Y вверх, Z). Геометрию карты ничего здесь не меняет.

const TURN_MIN_DEG := 30.0      # поворот: суммарное изменение курса не меньше
const TURN_WINDOW := 6.0        # курс считается по отрезкам такой длины, м
const TURN_GAP := 10.0          # два изгиба в одну сторону ближе этого - один поворот
const HEIGHT_FILTER := 0.08     # мелкие колебания высоты меньше этого в подъём и спуск не идут


static func flat_dist(a: Vector3, b: Vector3) -> float:
	return Vector2(b.x - a.x, b.z - a.z).length()


## Сглаживает ломаную по плану (уголки Чайкина), концы остаются на месте.
static func smooth(poly: Array, rounds := 2) -> Array:
	var out := poly.duplicate()
	for r in rounds:
		if out.size() < 3:
			break
		var next: Array = [out[0]]
		for i in out.size() - 1:
			var a: Vector3 = out[i]
			var b: Vector3 = out[i + 1]
			if i > 0:
				next.append(a.lerp(b, 0.25))
			if i < out.size() - 2:
				next.append(a.lerp(b, 0.75))
		next.append(out.back())
		out = next
	return out


## Точки через равные шаги по плану (последняя точка сохраняется).
static func resample(poly: Array, step: float) -> Array:
	if poly.size() < 2:
		return poly.duplicate()
	var out: Array = [poly[0]]
	var carry := 0.0
	for i in poly.size() - 1:
		var a: Vector3 = poly[i]
		var b: Vector3 = poly[i + 1]
		var seg := flat_dist(a, b)
		if seg < 0.0001:
			continue
		var at := step - carry
		while at < seg:
			out.append(a.lerp(b, at / seg))
			at += step
		carry = seg - (at - step)
	var last: Vector3 = poly.back()
	if flat_dist(out.back(), last) > 0.01:
		out.append(last)
	else:
		out[out.size() - 1] = last
	return out


# ---------- выбор пути по кускам дороги ----------

## boxes: [AABB в мировых координатах]. Куски соединены, если их рамки (с запасом gap)
## пересекаются по плану. Возвращает центры кусков от start до goal (без самих start и goal)
## или null, если пути нет.
static func route(boxes: Array, start: Vector3, goal: Vector3, gap := 1.0) -> Variant:
	var n := boxes.size()
	if n == 0:
		return null
	var rects: Array = []
	for b in boxes:
		rects.append(Rect2(b.position.x - gap, b.position.z - gap, b.size.x + gap * 2.0, b.size.z + gap * 2.0))
	var from := _nearest(rects, boxes, start)
	var to := _nearest(rects, boxes, goal)
	if from < 0 or to < 0:
		return null
	if from == to:
		return []
	var centre: Array = []
	for b in boxes:
		centre.append(Vector2(b.position.x + b.size.x * 0.5, b.position.z + b.size.z * 0.5))
	var dist: Array = []
	var prev: Array = []
	var done: Array = []
	dist.resize(n)
	prev.resize(n)
	done.resize(n)
	dist.fill(INF)
	prev.fill(-1)
	done.fill(false)
	dist[from] = 0.0
	# Рёбра ищем на лету: каждый шаг просматривает всех, этого хватает на сотни кусков.
	for step in n:
		var u := -1
		var best := INF
		for i in n:
			if not done[i] and dist[i] < best:
				best = dist[i]
				u = i
		if u < 0 or u == to:
			break
		done[u] = true
		for v in n:
			if done[v] or not rects[u].intersects(rects[v], true):
				continue
			if absf((boxes[u] as AABB).position.y - (boxes[v] as AABB).position.y) > 12.0:
				continue
			var cost: float = dist[u] + (centre[u] as Vector2).distance_to(centre[v])
			if cost < dist[v]:
				dist[v] = cost
				prev[v] = u
	if prev[to] < 0:
		return null
	var chain: Array = []
	var at := to
	while at >= 0:
		chain.append(Vector3(centre[at].x, (boxes[at] as AABB).end.y, centre[at].y))
		at = prev[at]
	chain.reverse()
	return chain


static func _nearest(rects: Array, boxes: Array, point: Vector3) -> int:
	var best := -1
	var best_d := INF
	var p := Vector2(point.x, point.z)
	for i in rects.size():
		var r: Rect2 = rects[i]
		if not r.has_point(p):
			continue
		var d := r.get_center().distance_to(p)
		if d < best_d:
			best_d = d
			best = i
	return best


## Ломаная A -> центры кусков -> B без лишних зигзагов: центры, прижатые к концам, убираем.
static func centerline(start: Vector3, chain: Array, goal: Vector3) -> Array:
	var out: Array = [start]
	for c in chain:
		if flat_dist(c, out.back()) < 1.5:
			continue
		out.append(c)
	if out.size() > 1 and flat_dist(out.back(), goal) < 1.5:
		out.pop_back()
	out.append(goal)
	return out


# ---------- путь по поверхности дороги (растр) ----------

## Расстояние (в клетках) от каждой дорожной клетки до ближайшей не дорожной.
static func edge_distance(mask: PackedByteArray, w: int, h: int) -> PackedFloat32Array:
	var d := PackedFloat32Array()
	d.resize(w * h)
	var far := 1.0e6
	for i in w * h:
		d[i] = far if mask[i] != 0 else 0.0
	var diag := 1.4142
	for z in h:
		for x in w:
			var i := z * w + x
			if d[i] == 0.0:
				continue
			var v := d[i]
			# Край сетки считается краем дороги.
			if x == 0 or z == 0 or x == w - 1 or z == h - 1:
				v = minf(v, 1.0)
			if x > 0:
				v = minf(v, d[i - 1] + 1.0)
			if z > 0:
				v = minf(v, d[i - w] + 1.0)
				if x > 0:
					v = minf(v, d[i - w - 1] + diag)
				if x < w - 1:
					v = minf(v, d[i - w + 1] + diag)
			d[i] = v
	for z in range(h - 1, -1, -1):
		for x in range(w - 1, -1, -1):
			var i := z * w + x
			if d[i] == 0.0:
				continue
			var v := d[i]
			if x < w - 1:
				v = minf(v, d[i + 1] + 1.0)
			if z < h - 1:
				v = minf(v, d[i + w] + 1.0)
				if x < w - 1:
					v = minf(v, d[i + w + 1] + diag)
				if x > 0:
					v = minf(v, d[i + w - 1] + diag)
			d[i] = v
	return d


## Ближайшая дорожная клетка к (cx, cz) в радиусе reach клеток; -1, если нет.
static func snap_cell(mask: PackedByteArray, w: int, h: int, cx: int, cz: int, reach: int) -> int:
	var best := -1
	var best_d := 1.0e9
	for z in range(maxi(cz - reach, 0), mini(cz + reach + 1, h)):
		for x in range(maxi(cx - reach, 0), mini(cx + reach + 1, w)):
			if mask[z * w + x] == 0:
				continue
			var dd := float((x - cx) * (x - cx) + (z - cz) * (z - cz))
			if dd < best_d:
				best_d = dd
				best = z * w + x
	return best


## Поиск A* по дорожным клеткам. Идти по краю дороже, чем по середине: линия держится
## середины и повторяет изгибы. cell - размер клетки в метрах. Возвращает номера клеток или [].
static func astar(mask: PackedByteArray, level: PackedFloat32Array, w: int, h: int, cell: float, from: int, to: int, edge: PackedFloat32Array) -> PackedInt32Array:
	var n := w * h
	var g := PackedFloat32Array()
	g.resize(n)
	g.fill(INF)
	var prev := PackedInt32Array()
	prev.resize(n)
	prev.fill(-1)
	var closed := PackedByteArray()
	closed.resize(n)
	var heap_key := PackedFloat32Array()
	var heap_val := PackedInt32Array()
	g[from] = 0.0
	var goal_x := to % w
	var goal_z := to / w
	heap_key.append(0.0)
	heap_val.append(from)
	var offsets := [[1, 0], [-1, 0], [0, 1], [0, -1], [1, 1], [1, -1], [-1, 1], [-1, -1]]
	while not heap_val.is_empty():
		# достаём минимум
		var u := heap_val[0]
		var last := heap_val.size() - 1
		heap_key[0] = heap_key[last]
		heap_val[0] = heap_val[last]
		heap_key.resize(last)
		heap_val.resize(last)
		var at := 0
		while true:
			var l := at * 2 + 1
			var r := l + 1
			var m := at
			if l < last and heap_key[l] < heap_key[m]:
				m = l
			if r < last and heap_key[r] < heap_key[m]:
				m = r
			if m == at:
				break
			var tk := heap_key[at]
			var tv := heap_val[at]
			heap_key[at] = heap_key[m]
			heap_val[at] = heap_val[m]
			heap_key[m] = tk
			heap_val[m] = tv
			at = m
		if closed[u] != 0:
			continue
		closed[u] = 1
		if u == to:
			break
		var ux := u % w
		var uz := u / w
		for o in offsets:
			var vx: int = ux + o[0]
			var vz: int = uz + o[1]
			if vx < 0 or vz < 0 or vx >= w or vz >= h:
				continue
			var v := vz * w + vx
			if mask[v] == 0 or closed[v] != 0:
				continue
			var step := cell * (1.4142 if (o[0] != 0 and o[1] != 0) else 1.0)
			# Скачок по высоте круче ~70% - это другой уровень (эстакада), не соединяем.
			if absf(level[v] - level[u]) > 0.7 * step + 0.4:
				continue
			var mid := edge[v] * cell
			var cost := step * (1.0 + 4.0 / (1.0 + mid))
			var ng := g[u] + cost
			if ng < g[v]:
				g[v] = ng
				prev[v] = u
				var hx := float(vx - goal_x)
				var hz := float(vz - goal_z)
				var f := ng + sqrt(hx * hx + hz * hz) * cell
				# вставка в кучу
				heap_key.append(f)
				heap_val.append(v)
				var k := heap_val.size() - 1
				while k > 0:
					var parent := (k - 1) / 2
					if heap_key[parent] <= heap_key[k]:
						break
					var tk2 := heap_key[parent]
					var tv2 := heap_val[parent]
					heap_key[parent] = heap_key[k]
					heap_val[parent] = heap_val[k]
					heap_key[k] = tk2
					heap_val[k] = tv2
					k = parent
	var out := PackedInt32Array()
	if prev[to] < 0 and from != to:
		return out
	var cur := to
	while cur >= 0:
		out.append(cur)
		cur = prev[cur]
	out.reverse()
	return out


## Убирает лишние точки ломаной (Дуглас-Пёкер по плану).
static func simplify(poly: Array, tolerance: float) -> Array:
	if poly.size() < 3:
		return poly.duplicate()
	var keep := PackedByteArray()
	keep.resize(poly.size())
	keep[0] = 1
	keep[poly.size() - 1] = 1
	var stack: Array = [[0, poly.size() - 1]]
	while not stack.is_empty():
		var range_pair: Array = stack.pop_back()
		var a: Vector3 = poly[range_pair[0]]
		var b: Vector3 = poly[range_pair[1]]
		var far := -1.0
		var at := -1
		for i in range(range_pair[0] + 1, range_pair[1]):
			var d := _seg_dist(poly[i], a, b)
			if d > far:
				far = d
				at = i
		if far > tolerance and at >= 0:
			keep[at] = 1
			stack.append([range_pair[0], at])
			stack.append([at, range_pair[1]])
	var out: Array = []
	for i in poly.size():
		if keep[i] != 0:
			out.append(poly[i])
	return out


static func _seg_dist(p: Vector3, a: Vector3, b: Vector3) -> float:
	var pa := Vector2(p.x, p.z)
	var aa := Vector2(a.x, a.z)
	var ab := Vector2(b.x, b.z) - aa
	var l2 := ab.length_squared()
	if l2 < 0.0001:
		return pa.distance_to(aa)
	return pa.distance_to(aa + ab * clampf((pa - aa).dot(ab) / l2, 0.0, 1.0))


# ---------- измерения ----------

## Длина вдоль поверхности (по 3D-отрезкам).
static func length_3d(path: Array) -> float:
	var total := 0.0
	for i in range(1, path.size()):
		total += (path[i] as Vector3).distance_to(path[i - 1])
	return total


static func length_flat(path: Array) -> float:
	var total := 0.0
	for i in range(1, path.size()):
		total += flat_dist(path[i], path[i - 1])
	return total


## Накопленная длина по плану для каждой точки.
static func cumulative(path: Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var s := 0.0
	for i in path.size():
		if i > 0:
			s += (path[i] as Vector3).distance_to(path[i - 1])
		out.append(s)
	return out


## Высоты без шума: скользящее среднее по 3 точкам.
static func smooth_heights(path: Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for i in path.size():
		var sum := 0.0
		var cnt := 0
		for k in range(maxi(0, i - 1), mini(path.size(), i + 2)):
			sum += (path[k] as Vector3).y
			cnt += 1
		out.append(sum / cnt)
	return out


## Подъём и спуск с фильтром мелких колебаний.
static func climb(path: Array) -> Dictionary:
	var heights := smooth_heights(path)
	var up := 0.0
	var down := 0.0
	if heights.is_empty():
		return {"up": 0.0, "down": 0.0}
	var ref := heights[0]
	for h in heights:
		if h - ref >= HEIGHT_FILTER:
			up += h - ref
			ref = h
		elif ref - h >= HEIGHT_FILTER:
			down += ref - h
			ref = h
	return {"up": up, "down": down}


## Повороты: [{"at": расстояние от старта, "angle": градусы (+ вправо, - влево), "index": точка}].
static func turns(path: Array) -> Array:
	var out: Array = []
	if path.size() < 4:
		return out
	var cum := cumulative(path)
	# Курс в каждой точке по окну TURN_WINDOW вперёд и назад.
	var heading := PackedFloat32Array()
	for i in path.size():
		var a := i
		while a > 0 and cum[i] - cum[a] < TURN_WINDOW * 0.5:
			a -= 1
		var b := i
		while b < path.size() - 1 and cum[b] - cum[i] < TURN_WINDOW * 0.5:
			b += 1
		var d := Vector2((path[b] as Vector3).x - (path[a] as Vector3).x, (path[b] as Vector3).z - (path[a] as Vector3).z)
		heading.append(d.angle() if d.length() > 0.01 else (heading[i - 1] if i > 0 else 0.0))
	# Разворачиваем курс и ищем изгибы: изгиб заканчивается, когда курс откатывается на 5° назад.
	var unwrapped := PackedFloat32Array()
	var acc := heading[0]
	unwrapped.append(acc)
	for i in range(1, heading.size()):
		acc += wrapf(heading[i] - heading[i - 1], -PI, PI)
		unwrapped.append(acc)
	var retreat := deg_to_rad(5.0)
	var s := 0
	var ext := 0.0
	var ext_i := 0
	for i in range(1, path.size()):
		var cur := unwrapped[i] - unwrapped[s]
		if absf(cur) >= absf(ext) and (ext == 0.0 or signf(cur) == signf(ext)):
			ext = cur
			ext_i = i
		elif absf(ext) - absf(cur) > retreat or (ext != 0.0 and signf(cur) != signf(ext) and absf(cur) > retreat):
			_close_turn(out, ext, s, ext_i, cum)
			s = ext_i
			ext = unwrapped[i] - unwrapped[s]
			ext_i = i
	_close_turn(out, ext, s, ext_i, cum)
	return out


static func _close_turn(out: Array, run: float, start_index: int, end_index: int, cum: PackedFloat32Array) -> void:
	if absf(run) < deg_to_rad(TURN_MIN_DEG):
		return
	var start_at: float = cum[start_index]
	var end_at: float = cum[end_index]
	# Сверху с севером вверх положительный угол - по часовой стрелке, то есть вправо.
	var angle := rad_to_deg(run)
	if not out.is_empty() and start_at - float(out.back().end) < TURN_GAP and signf(angle) == signf(out.back().angle):
		out.back().angle += angle
		out.back().end = end_at
		out.back().at = (float(out.back().start) + end_at) * 0.5
		return
	out.append({"at": (start_at + end_at) * 0.5, "angle": angle, "end": end_at, "start": start_at})


## Отчёт по всей трассе. anchors: номера точек path, где стоят отметки (первая 0, последняя size-1).
static func report(path: Array, anchors: Array, modes: Array) -> Dictionary:
	var r := {"length": 0.0, "flat": 0.0, "up": 0.0, "down": 0.0, "min": 0.0, "max": 0.0, "start_y": 0.0, "end_y": 0.0,
		"max_slope": 0.0, "turns": [], "legs": []}
	if path.size() < 2:
		return r
	r.length = length_3d(path)
	r.flat = length_flat(path)
	var c := climb(path)
	r.up = c.up
	r.down = c.down
	r.min = INF
	r.max = -INF
	for p in path:
		r.min = minf(r.min, p.y)
		r.max = maxf(r.max, p.y)
	r.start_y = (path[0] as Vector3).y
	r.end_y = (path.back() as Vector3).y
	r.turns = turns(path)
	# Уклон по окнам 10 и 20 м (так же, как в таблице выгрузки), а не между соседними точками.
	r["max_slope20"] = 0.0
	for v in slope_series(path, 10.0):
		r.max_slope = maxf(r.max_slope, absf(v))
	for v in slope_series(path, 20.0):
		r.max_slope20 = maxf(r.max_slope20, absf(v))
	for k in range(1, anchors.size()):
		var seg: Array = path.slice(anchors[k - 1], anchors[k] + 1)
		var len3 := length_3d(seg)
		var lenf := length_flat(seg)
		var dy := (seg.back() as Vector3).y - (seg[0] as Vector3).y
		r.legs.append({"length": len3, "flat": lenf, "dy": dy, "slope": (dy / lenf * 100.0) if lenf > 0.1 else 0.0,
			"mode": modes[k - 1] if k - 1 < modes.size() else ""})
	return r


static func label(index: int) -> String:
	if index == 0:
		return "А"
	return "Б" if index == 1 else str(index + 1)


static func meters(v: float) -> String:
	return "%.1f м" % v if v < 1000.0 else "%.2f км (%.0f м)" % [v / 1000.0, v]


## Текст отчёта. names: подписи отметок.
static func report_text(r: Dictionary, names: Array) -> String:
	var t := "Длина трассы по поверхности: %s\n" % meters(r.length)
	t += "По карте сверху (горизонталь): %s\n" % meters(r.flat)
	t += "Поворотов (от %d°): %d\n" % [int(TURN_MIN_DEG), r.turns.size()]
	t += "\nВысота: старт %.1f м, финиш %.1f м, самая низкая %.1f м, самая высокая %.1f м\n" % [r.start_y, r.end_y, r.min, r.max]
	t += "Перепад (макс - мин): %.1f м, подъём всего: %.1f м, спуск всего: %.1f м\n" % [r.max - r.min, r.up, r.down]
	t += "Самый крутой уклон: %.1f%% (окно 10 м), %.1f%% (окно 20 м)\n" % [r.max_slope, r.get("max_slope20", 0.0)]
	if r.turns.size() > 0:
		t += "\nПовороты:\n"
		for k in r.turns.size():
			var turn: Dictionary = r.turns[k]
			t += "%d) на %.0f м: %s %.0f°\n" % [k + 1, turn.at, "вправо" if turn.angle > 0.0 else "влево", absf(turn.angle)]
	t += "\nУчастки:\n"
	for k in r.legs.size():
		var leg: Dictionary = r.legs[k]
		t += "%s → %s: %.1f м, высота %+.1f м, уклон %+.1f%%%s\n" % [names[k], names[k + 1], leg.length, leg.dy, leg.slope, (" [" + leg.mode + "]") if leg.mode != "" else ""]
	return t


# ---------- полоса для отрисовки ----------

## Лента вдоль пути шириной width, чуть выше земли. colors: цвет для каждой точки или пусто.
static func ribbon(path: Array, width: float, lift: float, colors: PackedColorArray) -> Array:
	var verts := PackedVector3Array()
	var cols := PackedColorArray()
	var idx := PackedInt32Array()
	var normals := PackedVector3Array()
	var n := path.size()
	for i in n:
		var a: Vector3 = path[maxi(i - 1, 0)]
		var b: Vector3 = path[mini(i + 1, n - 1)]
		var d := Vector3(b.x - a.x, 0.0, b.z - a.z)
		if d.length() < 0.0001:
			d = Vector3(0, 0, 1)
		var side := Vector3(-d.z, 0.0, d.x).normalized() * width * 0.5
		var p: Vector3 = path[i] + Vector3(0, lift, 0)
		verts.append(p + side)
		verts.append(p - side)
		normals.append(Vector3.UP)
		normals.append(Vector3.UP)
		var col := colors[i] if i < colors.size() else Color.WHITE
		cols.append(col)
		cols.append(col)
		if i > 0:
			var k := (i - 1) * 2
			idx.append_array(PackedInt32Array([k, k + 1, k + 2, k + 1, k + 3, k + 2]))
	return [verts, normals, cols, idx]


static func gradient(count: int) -> PackedColorArray:
	var out := PackedColorArray()
	for i in count:
		var t := float(i) / maxf(count - 1, 1)
		out.append(Color.from_hsv(lerpf(0.36, 0.0, t), 0.9, 1.0))
	return out


## Сериализация для сохранения.
static func to_json(anchors: Array, modes: Array, path: Array, r: Dictionary, names: Array) -> String:
	var a: Array = []
	for p in anchors:
		a.append([p.x, p.y, p.z])
	var line: Array = []
	for p in path:
		line.append([snappedf(p.x, 0.01), snappedf(p.y, 0.01), snappedf(p.z, 0.01)])
	return JSON.stringify({"myrza_trace": 1, "coordinates": "Godot: x, y(вверх), z. GTA: x, -z, y",
		"anchors": a, "modes": modes, "path": line, "report": r, "names": names}, "\t")


# ---------- выгрузка: таблица, A и Б, meta.json, оси ----------

static func gta(p: Vector3) -> Vector3:
	return Vector3(p.x, -p.z, p.y)


## Азимут по компасу (0 - север, 90 - восток, по часовой) от a к b, оси Godot.
static func azimuth(a: Vector3, b: Vector3) -> float:
	return fposmod(rad_to_deg(atan2(b.x - a.x, -(b.z - a.z))), 360.0)


## Угол rot.z объекта GTA/приложения (против часовой, градусы), при котором локальный +Y
## модели смотрит от a к b. rot.z = -азимут.
static func rot_z(a: Vector3, b: Vector3) -> float:
	return wrapf(-azimuth(a, b), -180.0, 180.0)


## Координаты точки в системе объекта: начало в a, +Y вдоль направления rz, z - высота над a.
static func local_of(p: Vector3, a: Vector3, rz_deg: float) -> Vector3:
	var d := gta(p) - gta(a)
	var c := cos(deg_to_rad(rz_deg))
	var s := sin(deg_to_rad(rz_deg))
	return Vector3(d.x * c + d.y * s, -d.x * s + d.y * c, d.z)


## Уклон в процентах по окну window метров (центральная разность по длине вдоль плана).
static func slope_series(path: Array, window: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var cum := PackedFloat32Array()
	var s := 0.0
	for i in path.size():
		if i > 0:
			s += flat_dist(path[i], path[i - 1])
		cum.append(s)
	var heights := smooth_heights(path)
	var lo := 0
	var hi := 0
	for i in path.size():
		while lo < i and cum[i] - cum[lo] > window * 0.5:
			lo += 1
		hi = maxi(hi, i)
		while hi < path.size() - 1 and cum[hi] - cum[i] < window * 0.5:
			hi += 1
		var run := cum[hi] - cum[lo]
		out.append((heights[hi] - heights[lo]) / run * 100.0 if run > window * 0.4 else 0.0)
	return out


## Точки через равные шаги вдоль пути (по горизонтали); у каждой - накопленные длины.
## Возвращает [{"p": Vector3, "flat": float, "surf": float}].
static func stations(path: Array, step: float) -> Array:
	var out: Array = []
	if path.is_empty():
		return out
	var flat := 0.0
	var surf := 0.0
	var next := 0.0
	out.append({"p": path[0], "flat": 0.0, "surf": 0.0})
	next = step
	for i in range(1, path.size()):
		var a: Vector3 = path[i - 1]
		var b: Vector3 = path[i]
		var seg_f := flat_dist(a, b)
		var seg_s := a.distance_to(b)
		while seg_f > 0.0 and flat + seg_f >= next - 0.0001:
			var t := (next - flat) / seg_f
			out.append({"p": a.lerp(b, t), "flat": next, "surf": surf + seg_s * t})
			next += step
		flat += seg_f
		surf += seg_s
	var last: Vector3 = path.back()
	if flat - (next - step) > 0.05:
		out.append({"p": last, "flat": flat, "surf": surf})
	return out


static func num(v: float, digits := 3) -> String:
	if is_nan(v):
		return ""
	return String.num(v, digits)


## Нормаль вправо по ходу (в плане, оси Godot) для точки i.
static func right_of(points: Array, i: int) -> Vector3:
	var a: Vector3 = points[maxi(i - 1, 0)]
	var b: Vector3 = points[mini(i + 1, points.size() - 1)]
	var d := Vector3(b.x - a.x, 0.0, b.z - a.z)
	if d.length() < 0.0001:
		return Vector3(1, 0, 0)
	d = d.normalized()
	return Vector3(-d.z, 0.0, d.x)


## Вставляет пропущенные (NaN) высоты линейно между соседями, по краям берёт ближайшую.
## Возвращает true для заполненных.
static func fill_gaps(values: PackedFloat32Array) -> PackedByteArray:
	var filled := PackedByteArray()
	filled.resize(values.size())
	var n := values.size()
	var i := 0
	while i < n:
		if not is_nan(values[i]):
			i += 1
			continue
		var j := i
		while j < n and is_nan(values[j]):
			j += 1
		var left := values[i - 1] if i > 0 else NAN
		var right := values[j] if j < n else NAN
		for k in range(i, j):
			if is_nan(left) and is_nan(right):
				pass
			elif is_nan(left):
				values[k] = right
			elif is_nan(right):
				values[k] = left
			else:
				values[k] = lerpf(left, right, float(k - i + 1) / float(j - i + 1))
			filled[k] = 1
		i = j
	return filled


static func readme() -> String:
	return """Myrza Build: выгрузка трассы. Оси, единицы и что лежит в архиве.

ОСИ (координаты игры GTA / CRMP / SAMP, как в .pwn)
  x - на восток (вправо на карте сверху)
  y - на север (вверх на карте сверху)
  z - ВВЕРХ, высота в метрах над нулевым уровнем карты
  Единицы: метры. Всё в таблицах и meta.json - в этих осях.
  Азимут - как на компасе: 0 = север, 90 = восток, 180 = юг, 270 = запад, по часовой.

УГЛЫ ОБЪЕКТА (rot в meta.json и в карте)
  rot = [rx, ry, rz] в градусах.
  rz - поворот вокруг вертикали ПРОТИВ часовой стрелки, если смотреть сверху.
  Связь с азимутом: rz = -азимут. Объект с rz = 0 своей осью +Y смотрит на север.
  Если модель сделана так, что дорога идёт вдоль её оси +Y (в Blender: "вперёд"), то
  при rz из meta.json её +Y смотрит от точки А к точке Б (по прямой между отметками).
pos = [x, y, z] - где в мире стоит НАЧАЛО модели (локальная точка 0,0,0).
  pos.z - высота начала модели. В meta.json это высота поверхности дороги в точке А.
  То есть: верх дороги в модели нужно делать на уровне z = 0, начало модели - в точке А.

ФАЙЛЫ
  trace_points.csv / trace_points.json - точки трассы через равные шаги:
    dist_surface_m - расстояние от А по поверхности (по 3D-ломаной)
    dist_flat_m    - расстояние от А по горизонтали (сверху)
    x, y, z        - координаты игры; z - высота линии (дорога, а где дороги нет - земля)
    road_z         - высота поверхности дороги (пусто, если дороги под точкой нет)
    ground_z       - высота земли БЕЗ дороги (то, на что дорога должна лечь)
    on_road        - 1, если под точкой найдена дорожная поверхность
    slope10_pct, slope20_pct - уклон в процентах по окну 10 и 20 м вокруг точки
    azimuth_deg    - направление движения в точке
    local_x, local_y, local_z - те же точки в системе объекта: начало в А, +Y вдоль
                     направления из meta.json, z - над точкой А. Рисуйте дорогу прямо по ним.
  terrain_strip.csv - сетка рельефа вдоль трассы: s - расстояние от А, t - смещение вбок
    (плюс вправо по ходу), x, y, z - координаты игры, ground_z - земля без дороги,
    surface_z - верхняя поверхность (дорога, если есть), filled=1 - значение достроено
    (под дорогой земли в карте нет, взято по соседним точкам).
  terrain_strip.glb - та же полоса рельефа моделью: узлы "ground" (земля) и "surface"
    (верхняя поверхность). Внутри glTF ось Y вверх; Blender при импорте даёт координаты
    как в игре (x восток, y север, z вверх), ничего вращать не нужно.
  meta.json - для замены: положите свой model.glb рядом, упакуйте в ZIP и в приложении
    «Объект > Заменить выбранное обновлённым» (ничего не выделяя) - модель встанет в точку А.
  report.txt - отчёт: длины, повороты, перепады, уклоны, участки.
  A_B.json - координаты А и Б, азимуты, rot.z.
  top_view.png - вид строго сверху без перспективы, масштабная линейка и стрелка севера.
  profile.png - профиль высот, подписанные оси в метрах.

КАК СЧИТАЕТСЯ
  Длина по поверхности - сумма длин 3D-отрезков между точками (шаг ~1 м).
  Длина по горизонтали - то же, но без высоты (как по карте сверху).
  Уклон - разность высот на окне 10 м (и 20 м), делённая на длину окна по горизонтали;
  высоты предварительно сглажены по 3 соседним точкам. Самый крутой уклон в отчёте -
  максимум по этим окнам. Подъём и спуск суммируются с фильтром колебаний меньше 8 см.
  Высота линии берётся с дороги: треугольники с дорожной текстурой (road, asph... и те,
  на которые вы нажимали) или модели отмеченных точек. Где дороги нет - с земли.
  Земля (ground_z) - всё остальное, кроме найденной дороги. Если у карты дорога и земля
  в одной текстуре, эти две высоты совпадут.
  Приложение ничего не меняет в карте: это только измерение и отметка.
"""
