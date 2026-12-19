extends SceneTree
const T := preload("res://trace_math.gd")
var fails := 0

func check(name: String, ok: bool, info := "") -> void:
	print(("OK   " if ok else "FAIL ") + name + " " + info)
	if not ok:
		fails += 1

func _initialize() -> void:
	# 1. Подъём 30 м на 40 м по плану: длина 50.
	var a := T.resample([Vector3(0, 0, 0), Vector3(40, 30, 0)], 1.0)
	for i in a.size():
		a[i].y = 30.0 * a[i].x / 40.0
	check("straight slope length", absf(T.length_3d(a) - 50.0) < 0.01, str(T.length_3d(a)))
	# 2. Четверть круга радиуса 50: 78.54 м, один поворот 90 вправо.
	var arc: Array = []
	for k in 91:
		var t := deg_to_rad(k)
		arc.append(Vector3(50.0 * sin(t), 0, 50.0 - 50.0 * cos(t)))
	var arc_len := PI * 50.0 / 2.0
	var arc1 := T.resample(arc, 1.0)
	check("arc length", absf(T.length_3d(arc1) - arc_len) / arc_len < 0.003, "%.2f vs %.2f" % [T.length_3d(arc1), arc_len])
	var tn := T.turns(arc1)
	check("arc one turn", tn.size() == 1, str(tn.size()))
	if tn.size() == 1:
		check("arc angle ~90 right", absf(tn[0].angle - 90.0) < 6.0, str(tn[0].angle))
	# 3. Змейка: влево 90, потом вправо 90.
	var s: Array = []
	for k in 91:
		var t := deg_to_rad(k)
		s.append(Vector3(50.0 * sin(t), 0, -50.0 + 50.0 * cos(t)))
	var last: Vector3 = s.back()
	for k in 91:
		var t := deg_to_rad(k)
		s.append(Vector3(last.x + 50.0 - 50.0 * cos(t), 0, last.z - 50.0 * sin(t)))
	var tn2 := T.turns(T.resample(s, 1.0))
	check("S-curve two turns", tn2.size() == 2, str(tn2.size()))
	if tn2.size() == 2:
		check("S-curve opposite", signf(tn2[0].angle) != signf(tn2[1].angle), "%s %s" % [tn2[0].angle, tn2[1].angle])
	# 4. Холм y = 5 sin(x/10), x 0..100: аналитическая длина дуги.
	var hill: Array = []
	for k in 101:
		hill.append(Vector3(k, 5.0 * sin(k / 10.0), 0))
	var exact := 0.0
	var n := 100000
	for k in n:
		var x := (k + 0.5) * 100.0 / n
		exact += sqrt(1.0 + pow(0.5 * cos(x / 10.0), 2)) * 100.0 / n
	var meas := T.length_3d(hill)
	check("hill arc length", absf(meas - exact) / exact < 0.0005, "%.3f vs %.3f" % [meas, exact])
	var up := T.climb(hill)
	check("hill climb sane", up.up > 14.5 and up.up < 15.3 and up.down > 17.2 and up.down < 18.0, str(up))
	# Ровный участок с шумом +-3 см: подъём и спуск почти нулевые.
	var noise: Array = []
	for k in 200:
		noise.append(Vector3(k, 0.03 * (1 if k % 2 == 0 else -1), 0))
	var nc := T.climb(noise)
	check("noise ignored", nc.up < 0.5 and nc.down < 0.5, str(nc))
	check("no turns on straight", T.turns(T.resample([Vector3(0, 0, 0), Vector3(200, 0, 3)], 1.0)).size() == 0)
	# 5. Путь по кускам: L-образная дорога.
	var boxes: Array = []
	for k in 5:
		boxes.append(AABB(Vector3(k * 10, 0, 0), Vector3(10, 0.2, 8)))
	for k in range(1, 5):
		boxes.append(AABB(Vector3(40, 0, k * 10 - 2), Vector3(8, 0.2, 10)))
	boxes.append(AABB(Vector3(500, 0, 500), Vector3(10, 0.2, 10)))   # далёкий чужой кусок
	var chain = T.route(boxes, Vector3(2, 0, 4), Vector3(44, 0, 44))
	check("route found", chain != null and chain.size() == 8, str(chain.size() if chain != null else -1))
	var line := T.centerline(Vector3(2, 0, 4), chain, Vector3(44, 0, 44))
	var rt := T.resample(T.smooth(line), 1.0)
	check("route turn", T.turns(rt).size() == 1, str(T.turns(rt).size()))
	check("no route to island", T.route(boxes, Vector3(2, 0, 4), Vector3(505, 0, 505)) == null)
	# 5b. Растровый путь: дорога-четверть кольца радиуса 60, шириной 8, клетка 1 м.
	var gw := 100
	var gh := 100
	var mask := PackedByteArray()
	mask.resize(gw * gh)
	var lvl := PackedFloat32Array()
	lvl.resize(gw * gh)
	for z in gh:
		for x in gw:
			var rr := Vector2(x + 0.5, z + 0.5).length()   # центр кольца в (0, 0)
			if rr > 56.0 and rr < 64.0 and x < 80 and z < 80:
				mask[z * gw + x] = 1
	var edge := T.edge_distance(mask, gw, gh)
	var c0 := T.snap_cell(mask, gw, gh, 60, 1, 4)
	var c1 := T.snap_cell(mask, gw, gh, 1, 60, 4)
	check("snap cells", c0 >= 0 and c1 >= 0, "%d %d" % [c0, c1])
	var cells := T.astar(mask, lvl, gw, gh, 1.0, c0, c1, edge)
	check("astar found", cells.size() > 50, str(cells.size()))
	var poly: Array = []
	var worst := 0.0
	for ci in cells:
		var cx := ci % gw
		var cz := ci / gw
		poly.append(Vector3(cx + 0.5, 0, cz + 0.5))
		worst = maxf(worst, absf(Vector2(cx + 0.5, cz + 0.5).length() - 60.0))
	check("astar stays near centre", worst < 2.6, "%.2f" % worst)
	var traced := T.resample(T.smooth(T.simplify(poly, 0.7), 2), 1.0)
	var want := 60.0 * absf(atan2(poly[0].z, poly[0].x) - atan2(poly.back().z, poly.back().x))
	check("astar length ~ arc", absf(T.length_flat(traced) - want) / want < 0.02, "%.1f vs %.1f" % [T.length_flat(traced), want])
	var tt := T.turns(traced)
	check("astar one turn", tt.size() == 1, str(tt.size()))
	# разрыв дороги: пути нет
	for z in gh:
		for x in gw:
			if x + z > 59 and x + z < 63:
				mask[z * gw + x] = 0
	var edge2 := T.edge_distance(mask, gw, gh)
	check("astar broken road", T.astar(mask, lvl, gw, gh, 1.0, c0, c1, edge2).is_empty())
	# 6. Отчёт
	var r := T.report(hill, [0, 100], ["по дороге"])
	check("report length", absf(r.length - meas) < 0.001 and r.legs.size() == 1 and r.max_slope > 20.0 and r.max_slope < 60.0, str(r.max_slope))
	print(T.report_text(r, ["А", "Б"]))
	quit(1 if fails > 0 else 0)
