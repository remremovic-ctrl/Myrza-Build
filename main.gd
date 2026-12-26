extends Node3D
## Редактор: 3D-вид, интерфейс в духе Blender, манипуляторы, файлы, GLB.

const GlbStream := preload("res://glb_stream.gd")
const MapIO = preload("res://map_io.gd")
const GameAssets = preload("res://game_assets.gd")

enum Tool { SELECT, MOVE, ROTATE, SCALE }

const SETTINGS := "user://settings.cfg"
const AUTOSAVE := "user://autosave.json"
const OPEN_FILTER := "*.zip*,*.pwn,*.map,*.inc,*.txt,*.json,*.glb,*.dff"
## Оси GTA (X, Y, Z) в координатах Godot.
const AXES: Array[Vector3] = [Vector3(1, 0, 0), Vector3(0, 0, -1), Vector3(0, 1, 0)]
const AXIS_COLORS: Array[Color] = [Color(0.95, 0.25, 0.3), Color(0.45, 0.85, 0.2), Color(0.25, 0.55, 1.0)]

var map := MapIO.new()
var assets := GameAssets.new()
var objects: Array = []   # игра: model, pos, rot, src; GLB: model=-1, glb, pos, rot, scale
var nodes: Array = []     # узлы сцены, по порядку objects
var selected := -1
var history: Array = []
var future: Array = []
var dirty := false
var autosave_needed := false
var current_path := ""
var step := 1.0
var snap := false
var move_speed := 1.0
var draw_distance := 1500.0
var repeat_timer := Timer.new()
var repeat_action := Callable()
var placeholder_mesh := BoxMesh.new()
var missing_material: StandardMaterial3D
var missing_mesh: ArrayMesh
var export_no_tex := {}   # код текстуры -> сколько раз материал остался без картинки при выгрузке
var export_tex_ok := 0
var pending: Array = []     # модели, которые ещё читаются
var pending_total := 0
var waiting := {}           # модель -> узлы, которые ждут её
var load_radius := 250.0    # модели грузятся только в этом радиусе от камеры
var stream_dirty := false
var stream_center := Vector3.ZERO
var stream_reach := 0.0
var importing := false
var snap_button: Button
var tool_mode: int = Tool.MOVE
var picked: Array = []      # все выделенные; selected - активный из них
var multi := false
var recent: Array = []      # недавно добавленные модели
var dynamic := false        # новые строки как CreateDynamicObject
var drag_starts := {}
var press_timer := Timer.new()
var long_fired := false
var last_tap := 0
var last_tap_pos := Vector2.ZERO
var ui_scale := 1.0
var quick := HFlowContainer.new()
var context := PopupMenu.new()
var start_screen := AcceptDialog.new()
var report_dialog := AcceptDialog.new()

# камера
var camera := Camera3D.new()
var target := Vector3.ZERO
var yaw := 0.6
var pitch := -0.7
var distance := 40.0

# полёт
var flying := false
var fly_speed := 40.0
var fly_up := 0.0
var fly_saved_distance := 40.0
var stick_index := -1
var stick_origin := Vector2.ZERO
var stick_vec := Vector2.ZERO
var look_index := -1
var look_moved := 0.0
var look_started := 0
var fly_edit := false
var fly_edit_button: Button
var fly_bar := PanelContainer.new()
var marker := MeshInstance3D.new()
var marker_set := false
var adding := false
var press_point := Vector3.ZERO
var press_has_point := false
var fly_pad := Control.new()

# касания
var touches := {}
var moved := 0.0
var fingers_max := 0
var drag_kind := "camera"   # "camera", "axis", "plane"
var drag_axis := -1
var drag_origin := Vector2.ZERO
var drag_screen := Vector2.ZERO
var drag_start := {}
var drag_saved := false

# сцена и интерфейс
var spawn_pin := MeshInstance3D.new()
var gizmo := Node3D.new()
var grid := MeshInstance3D.new()
var ui := Control.new()
var status := Label.new()
var outliner := ItemList.new()
var search := LineEdit.new()
var side_panel := PanelContainer.new()
var name_label := Label.new()
var color_button := ColorPickerButton.new()
var collision_mode := 1
var flat_all := false
var look_clip := {}
var eyedrop := false
var eyedrop_part := false
var paint_mode := false
var paint_spec := {}
var paint_bar := PanelContainer.new()
var tex_part := false
var file_textures := {}
var last_input := 0
var tex_dialog := AcceptDialog.new()
var tex_search := LineEdit.new()
var tex_hint := Label.new()
var fill_dialog := AcceptDialog.new()
var fill_target := OptionButton.new()
var paint_swatch := TextureRect.new()
var paint_label := Label.new()
var tex_list := ItemList.new()
var spins: Array[SpinBox] = []   # pos XYZ, rot XYZ, размер
var tool_buttons: Array[Button] = []
var dialog := FileDialog.new()
var dialog_action := Callable()
var dialog_ext := ""
var confirm := ConfirmationDialog.new()
var confirm_action := Callable()
var browser := AcceptDialog.new()
var browser_search := LineEdit.new()
var browser_list := ItemList.new()
var browser_replace := false
var extra_markers := Node3D.new()
var array_dialog := AcceptDialog.new()
var array_spins: Array[SpinBox] = []
var goto_dialog := AcceptDialog.new()
var goto_input := LineEdit.new()


var game_folder := ""
var booted := false


func _ready() -> void:
	get_tree().quit_on_go_back = false
	_restore_backup()
	assets.load_learned()
	OS.request_permissions()
	_build_world()
	_build_ui()
	_update_camera()
	var timer := Timer.new()
	timer.wait_time = 8.0
	timer.autostart = true
	timer.timeout.connect(_autosave)
	add_child(timer)
	var config := ConfigFile.new()
	if config.load(SETTINGS) == OK:
		recent = config.get_value("main", "recent", [])
		dynamic = config.get_value("main", "dynamic", false)
		ui_scale = config.get_value("main", "ui_scale", 1.0)
		move_speed = config.get_value("main", "move_speed", 1.0)
		draw_distance = config.get_value("main", "draw_distance", 1500.0)
		collision_mode = config.get_value("main", "collision", 1)
		flat_all = config.get_value("main", "flat_all", false)
		load_radius = config.get_value("main", "load_radius", 250.0)
		assets.zips = config.get_value("main", "zips", [])
		assets.max_texture = config.get_value("main", "texture_limit", 16384)
		_update_camera()
		get_window().content_scale_factor = ui_scale
		game_folder = config.get_value("main", "game", "")
	press_timer.one_shot = true
	press_timer.wait_time = 0.5
	press_timer.timeout.connect(_on_long_press)
	add_child(press_timer)
	repeat_timer.timeout.connect(func():
		repeat_timer.wait_time = 0.08
		repeat_action.call())
	add_child(repeat_timer)
	# Сначала показываем окно, тяжёлое чтение файлов — в фоне, чтобы не висеть на заставке.
	_say("Читаю список моделей…")
	await get_tree().process_frame
	await get_tree().process_frame
	var worker := Thread.new()
	worker.start(assets.merge_imports)
	while worker.is_alive():
		await get_tree().create_timer(0.1).timeout
	worker.wait_to_finish()
	_say("Готово")
	if game_folder != "" and DirAccess.dir_exists_absolute(game_folder):
		await _load_game(game_folder)
	_reopen_last(config)
	booted = true


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		_remember_session()
		_unless_dirty("Выйти без сохранения?", func(): get_tree().quit())
	elif what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_APPLICATION_FOCUS_OUT \
			or what == NOTIFICATION_WM_CLOSE_REQUEST:
		_remember_session()


func _build_world() -> void:
	add_child(camera)
	camera.near = 0.5
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, 35, 0)
	add_child(sun)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.22, 0.22, 0.23)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color.WHITE
	env.environment.ambient_light_energy = 0.5
	add_child(env)

	marker.mesh = BoxMesh.new()
	var glow := _flat(Color(1.0, 0.6, 0.1, 0.22))
	marker.material_override = glow
	marker.visible = false
	add_child(marker)
	add_child(extra_markers)

	var lines := ImmediateMesh.new()
	lines.surface_begin(Mesh.PRIMITIVE_LINES)
	for i in range(-35, 36):
		var at := i * 100.0
		lines.surface_add_vertex(Vector3(at, 0, -3500))
		lines.surface_add_vertex(Vector3(at, 0, 3500))
		lines.surface_add_vertex(Vector3(-3500, 0, at))
		lines.surface_add_vertex(Vector3(3500, 0, at))
	lines.surface_end()
	grid.mesh = lines
	grid.material_override = _flat(Color(0.6, 0.6, 0.6, 0.25))
	add_child(grid)
	var pin := CylinderMesh.new()
	pin.top_radius = 0.0
	pin.bottom_radius = 1.2
	pin.height = 5.0
	spawn_pin.mesh = pin
	var pin_material := StandardMaterial3D.new()
	pin_material.albedo_color = Color(1.0, 0.45, 0.0)
	pin_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	pin_material.no_depth_test = true
	spawn_pin.material_override = pin_material
	spawn_pin.visible = false
	add_child(spawn_pin)

	for axis in 3:
		var material := _flat(AXIS_COLORS[axis])
		material.no_depth_test = true
		material.render_priority = 10
		var turn := Basis(Quaternion(Vector3.UP, AXES[axis]))
		var shaft := CylinderMesh.new()
		shaft.top_radius = 0.025
		shaft.bottom_radius = 0.025
		shaft.height = 1.0
		var tip := BoxMesh.new()
		tip.size = Vector3.ONE * 0.16
		for part in [[shaft, 0.5], [tip, 1.0]]:
			var mi := MeshInstance3D.new()
			mi.mesh = part[0]
			mi.material_override = material
			mi.transform = Transform3D(turn, AXES[axis] * float(part[1]))
			gizmo.add_child(mi)
	gizmo.visible = false
	add_child(gizmo)


static func _flat(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return m


# ---------- интерфейс ----------

func _button(parent: Node, title: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = title
	b.custom_minimum_size = Vector2(64, 48)
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(action)
	parent.add_child(b)
	return b


## items: [[название, действие], [], ...] - пустой массив это разделитель.
func _menu(parent: Node, title: String, items: Array) -> void:
	var button := MenuButton.new()
	button.text = title
	button.flat = false
	button.custom_minimum_size = Vector2(100, 48)
	parent.add_child(button)
	var popup := button.get_popup()
	for i in items.size():
		if items[i].is_empty():
			popup.add_separator()
		else:
			popup.add_item(items[i][0], i)
	popup.id_pressed.connect(func(id): items[id][1].call())


func _box(parent: Node, box: BoxContainer) -> BoxContainer:
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(box)
	return box


func _build_ui() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var theme := Theme.new()
	theme.default_font_size = 18
	theme.set_constant("v_separation", "PopupMenu", 20)
	ui.theme = theme
	ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(ui)
	_build_fly_ui(layer)
	_build_road_ui(layer)
	_build_ruler_ui(layer)
	_build_trace_ui(layer)
	_build_part_ui(layer)
	paint_bar.visible = false
	paint_bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	paint_bar.position.y = 56
	var paint_row := HBoxContainer.new()
	paint_bar.add_child(paint_row)
	paint_swatch.custom_minimum_size = Vector2(48, 48)
	paint_swatch.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	paint_swatch.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	paint_row.add_child(paint_swatch)
	paint_label.text = ""
	paint_row.add_child(paint_label)
	_button(paint_row, "Заливка: готово", _stop_paint)
	layer.add_child(paint_bar)

	var root := _box(ui, VBoxContainer.new())
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	# верхнее меню
	var top_panel := PanelContainer.new()
	root.add_child(top_panel)
	var top := _box(top_panel, HBoxContainer.new())
	_menu(top, "Файл", [
		["Новая карта", func(): _unless_dirty("Начать новую карту?", _new_map)],
		["Открыть...", func(): _unless_dirty("Открыть другой файл?", func(): _ask_file(false, [OPEN_FILTER], _open_file))],
		["Добавить кэш / файлы игры (ZIP)...", _add_cache],
		["Добавить ГТА СА (основа, только помощь)...", _add_base],
		["Сохранить", _save],
		["Сохранить проект в ZIP (с моделями игры)...", func(): _ask_file(true, ["*.zip"], _save_project_zip.bind(true))],
		["Сохранить проект в ZIP (лёгкий, без моделей)...", func(): _ask_file(true, ["*.zip"], _save_project_zip.bind(false))],
		["Сохранить версию (слот)", _save_version],
		["Проверка карты...", _check_map],
		["Последние карты и версии...", _show_slots],
		["Сохранить как PWN...", func(): _ask_file(true, ["*.pwn"], _save_map.bind("pwn"))],
		["Сохранить как MAP...", func(): _ask_file(true, ["*.map"], _save_map.bind("map"))],
		["Сохранить сцену...", func(): _ask_file(true, ["*.json"], _save_scene)],
		["Восстановить автосохранение", func(): _unless_dirty("Заменить сцену автосохранением?", _restore)],
		[],
		["Для Годота: папка с моделями и сценой...", func(): _show_dialog(FileDialog.FILE_MODE_OPEN_DIR, [], _export_godot)],
		["Экспорт карты в GLB...", func(): _ask_file(true, ["*.glb"], _export_map)],
		["Экспорт выделенного в GLB...", func(): _ask_file(true, ["*.glb"], _export_picked)],
		["Коллизия в GLB: переключить", _cycle_collision],
		["Экспорт модели в GLB...", func(): _ask_file(true, ["*.glb"], _export_model)],
		[],
		["Статистика карты", _statistics],
		["Проверка моделей", _show_report],
		["Новые строки: обычные / Dynamic", _toggle_dynamic],
		["Папка игры...", func(): _show_dialog(FileDialog.FILE_MODE_OPEN_DIR, [], _load_game)],
	])
	_menu(top, "Правка", [
		["Отменить", _undo],
		["Повторить", _redo],
		[],
		["Привязка к шагу вкл/выкл", _toggle_snap],
		[],
		["Выделить всё", _select_all],
		["Выделить ту же модель", _select_same],
		["Выбор: целый объект / только часть (нажал - взял кусок)", _toggle_part_pick],
		["Часть: захват (связная / вся текстура / кисть)", _cycle_part_grab],
		["Снять выделение", _select.bind(-1)],
		[],
		["Копировать код выбранного", _copy_code],
		["Вставить код из буфера", _paste_code],
	])
	_menu(top, "Добавить", [
		["Объект игры...", _open_browser],
		["GLB-модель...", func(): _ask_file(false, ["*.glb"], _add_glb)],
		["Из файла: ZIP, DFF, GLB (карта остаётся)...", func(): _ask_file(false, ["*.zip*,*.dff,*.glb"], _add_from_file)],
		["Метка: поставить в центре экрана", func(): _set_marker(target)],
		["Метка: убрать", _clear_marker],
		["Дорога: продолжить от выбранной", _road_begin],
		["Открыть ZIP вместо карты...", func(): _unless_dirty("Карта из архива заменит текущую.", func(): _ask_file(false, ["*.zip*,*.dff,*.glb"], _open_file))],
	])
	_menu(top, "Объект", [
		["Копия", _copy_selected],
		["Удалить", _delete],
		["Копировать рядом...", _open_array],
		["Выделить соседние (бордюры, обочины)", _select_neighbours],
		["Радиус соседних: сменить", _cycle_neighbor_r],
		["Копия подряд вперёд (с боковыми)", _copy_chain.bind(1.0)],
		["Копия подряд назад (с боковыми)", _copy_chain.bind(-1.0)],
		["Размер выбранного (написать)", _say_size],
		["Приставить +X", _attach.bind(Vector3(1, 0, 0))],
		["Приставить −X", _attach.bind(Vector3(-1, 0, 0))],
		["Приставить +Y", _attach.bind(Vector3(0, 1, 0))],
		["Приставить −Y", _attach.bind(Vector3(0, -1, 0))],
		["Приставить сверху", _attach.bind(Vector3(0, 0, 1))],
		["Заменить модель...", _open_replace],
		[],
		["Скачать выбранное в ZIP (править и вернуть)...", func(): _ask_file(true, ["*.zip"], _download_picked, "myrza_object.zip")],
		["Заменить выбранное обновлённым (ZIP/GLB)...", func(): _ask_file(false, ["*.zip*,*.glb"], _replace_from_file)],
		[],
		["Скрыть", _hide],
		["Показать всё", _show_all],
		[],
		["Сбросить поворот", _reset_rotation],
		["Выровнять по сетке", _align],
		["Посадить на землю", _to_ground],
		[],
		["Земля/дороги: выделить с такой же текстурой", _select_same_texture],
		["Земля/дороги: выровнять выделенное (одна текстура, без пятен)", _unify_look],
		["Текстуры объекта: слить травы/земли в одну...", _open_surfaces],
		["Земля: эта текстура ВО ВСЕЙ карте одинаковая (выбрать кусок травы)", _unify_everywhere],
		["Копировать вид объекта", _copy_look],
		["Вставить вид на выделенное", _paste_look],
		["Заливка текстуры...", _open_fill],
		["Выбрать часть объекта (отделить кусок)...", _part_begin],
		["Убрать запечённый цвет (тёмная земля)", _flat_colors],
		["Убрать цвет и текстуру", _clear_look],
	])
	_menu(top, "Вид", [
		["Сверху", _view.bind(0.0, -PI / 2.0)],
		["Спереди", _view.bind(0.0, 0.0)],
		["Сбоку", _view.bind(PI / 2.0, 0.0)],
		["Режим полёта", _toggle_fly],
		["Перспектива / орто", _toggle_ortho],
		["К выбранному", _focus],
		["Вся карта", _view_all],
		["Скорость перемещения", _cycle_speed],
		["Дальность прорисовки", _cycle_distance],
		["Радиус загрузки моделей", _cycle_radius],
		["Качество текстур", _cycle_textures],
		["Перейти к координатам...", _open_goto],
		[],
		["Ровные цвета на всей карте вкл/выкл (без пятен)", _toggle_flat_all],
		["Зоны карты (районы, интерьеры)...", _open_zones],
		["Линейка вкл/выкл", _toggle_ruler],
		["Трассировка дороги вкл/выкл", _toggle_trace],
		["Отчёт по последней дороге", _show_road_report],
		["Сетка вкл/выкл", func(): grid.visible = not grid.visible],
		["Панель объектов вкл/выкл", func(): side_panel.visible = not side_panel.visible],
		[],
		["Кнопки крупнее", _scale_ui.bind(0.1)],
		["Кнопки мельче", _scale_ui.bind(-0.1)],
	])
	var space := Control.new()
	space.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	space.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(space)
	_button(top, "☰", func(): side_panel.visible = not side_panel.visible)
	_button(top, "↶", _undo)
	_button(top, "↷", _redo)

	# середина: инструменты, вид, панель объектов
	var middle := _box(root, HBoxContainer.new())
	middle.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(124, 0)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	middle.add_child(scroll)
	var tools := _box(scroll, VBoxContainer.new())
	var group := ButtonGroup.new()
	var titles := ["Камера", "Двигать", "Вращать", "Размер"]
	for i in titles.size():
		var b := _button(tools, titles[i], _set_tool.bind(i))
		b.custom_minimum_size = Vector2(112, 52)
		b.toggle_mode = true
		b.button_group = group
		tool_buttons.append(b)
	tool_buttons[tool_mode].button_pressed = true
	var many := _button(tools, "Несколько", func(): pass)
	many.toggle_mode = true
	many.toggled.connect(func(on): multi = on)
	_button(tools, "+ Объект", _open_browser)
	_button(tools, "Копия", _copy_selected)
	_button(tools, "Удалить", _delete)

	var view_space := _box(middle, VBoxContainer.new())
	view_space.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var gap := Control.new()
	gap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	view_space.add_child(gap)
	quick.mouse_filter = Control.MOUSE_FILTER_IGNORE
	quick.alignment = FlowContainer.ALIGNMENT_CENTER
	quick.visible = false
	view_space.add_child(quick)
	_button(quick, "Фокус", _focus)
	_button(quick, "Копия", _copy_selected)
	_button(quick, "+X", _attach.bind(Vector3(1, 0, 0)))
	_button(quick, "−X", _attach.bind(Vector3(-1, 0, 0)))
	_button(quick, "+Y", _attach.bind(Vector3(0, 1, 0)))
	_button(quick, "−Y", _attach.bind(Vector3(0, -1, 0)))
	_hold_button(quick, "←", _move_screen.bind(Vector2(-1, 0)))
	_hold_button(quick, "→", _move_screen.bind(Vector2(1, 0)))
	_hold_button(quick, "↑", _move_screen.bind(Vector2(0, 1)))
	_hold_button(quick, "↓", _move_screen.bind(Vector2(0, -1)))
	_hold_button(quick, "Выше", _lift.bind(1.0))
	_hold_button(quick, "Ниже", _lift.bind(-1.0))
	_button(quick, "На землю", _to_ground)
	_button(quick, "Скрыть", _hide)
	_button(quick, "Удалить", _delete)
	_button(quick, "✕", _select.bind(-1))
	_build_side_panel(middle)

	# нижняя строка
	var bottom_panel := PanelContainer.new()
	root.add_child(bottom_panel)
	var bottom := _box(bottom_panel, HBoxContainer.new())
	var steps := OptionButton.new()
	steps.focus_mode = Control.FOCUS_NONE
	for s in ["0.1", "1", "10"]:
		steps.add_item("шаг " + s)
	steps.select(1)
	steps.item_selected.connect(func(i): step = [0.1, 1.0, 10.0][i])
	bottom.add_child(steps)
	snap_button = _button(bottom, "Привязка", _toggle_snap)
	snap_button.toggle_mode = true
	status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status.text = "Файл → Папка игры, затем Файл → Открыть."
	bottom.add_child(status)

	_build_dialogs()
	_build_slots_dialog()
	_build_check_dialog()
	_build_fill_dialog()
	_build_road_pick()
	_build_surf_dialog()
	_build_replace_dialog()
	_build_popups()


func _build_side_panel(parent: Node) -> void:
	side_panel.custom_minimum_size = Vector2(290, 0)
	parent.add_child(side_panel)
	var column := _box(side_panel, VBoxContainer.new())
	search.placeholder_text = "Поиск объекта"
	search.text_changed.connect(func(_text): _refresh_outliner())
	column.add_child(search)
	outliner.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outliner.item_selected.connect(_on_outliner)
	column.add_child(outliner)
	name_label.clip_text = true
	column.add_child(name_label)
	var table := GridContainer.new()
	table.columns = 2
	column.add_child(table)
	var titles := ["Позиция X", "Позиция Y", "Позиция Z", "Поворот X", "Поворот Y", "Поворот Z", "Размер"]
	for i in titles.size():
		var label := Label.new()
		label.text = titles[i]
		table.add_child(label)
		var spin := SpinBox.new()
		spin.min_value = 0.01 if i == 6 else -100000.0
		spin.max_value = 100000.0
		spin.step = 0.001
		spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		spin.value_changed.connect(_on_spin.bind(i))
		table.add_child(spin)
		spins.append(spin)
	color_button.text = "Цвет объекта"
	color_button.custom_minimum_size = Vector2(0, 40)
	color_button.popup_closed.connect(_apply_color)
	column.add_child(color_button)


func _build_dialogs() -> void:
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.use_native_dialog = false
	dialog.file_selected.connect(func(path):
		if dialog.file_mode == FileDialog.FILE_MODE_SAVE_FILE:
			var clean: String = str(path).get_file()
			for bad in ["\\", ":", "*", "?", "\"", "<", ">", "|"]:
				clean = clean.replace(bad, "_")
			path = str(path).get_base_dir().path_join(clean.strip_edges())
			if dialog_ext != "" and not path.to_lower().ends_with("." + dialog_ext):
				path += "." + dialog_ext
		dialog_action.call(path))
	dialog.dir_selected.connect(func(path): dialog_action.call(path))
	ui.add_child(dialog)

	confirm.confirmed.connect(func(): confirm_action.call())
	ui.add_child(confirm)

	browser.title = "Добавить объект"
	browser.ok_button_text = "Добавить"
	var column := VBoxContainer.new()
	browser.add_child(column)
	browser_search.placeholder_text = "ID или название модели"
	browser_search.text_changed.connect(func(_text): _fill_browser())
	column.add_child(browser_search)
	browser_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	browser_list.custom_minimum_size = Vector2(0, 380)
	browser_list.item_activated.connect(func(_i):
		_add_from_browser()
		browser.hide())
	column.add_child(browser_list)
	browser.confirmed.connect(_add_from_browser)
	ui.add_child(browser)

	tex_dialog.title = "Текстура из игры"
	tex_dialog.ok_button_text = "Залить"
	var tex_column := VBoxContainer.new()
	tex_dialog.add_child(tex_column)
	tex_search.placeholder_text = "Название текстуры"
	tex_search.text_changed.connect(func(_t): _fill_textures())
	tex_column.add_child(tex_search)
	tex_column.add_child(tex_hint)
	tex_list.icon_mode = ItemList.ICON_MODE_LEFT
	tex_list.fixed_icon_size = Vector2i(72, 72)
	tex_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tex_list.custom_minimum_size = Vector2(0, 380)
	tex_list.item_activated.connect(func(i):
		_texture_chosen(tex_list.get_item_metadata(i))
		tex_dialog.hide())
	tex_column.add_child(tex_list)
	tex_dialog.confirmed.connect(func():
		var rows := tex_list.get_selected_items()
		if not rows.is_empty():
			_texture_chosen(tex_list.get_item_metadata(rows[0])))
	ui.add_child(tex_dialog)

	array_dialog.title = "Копировать рядом"
	array_dialog.ok_button_text = "Создать"
	var table := GridContainer.new()
	table.columns = 2
	array_dialog.add_child(table)
	var rows := [["Количество копий", 5.0], ["Сдвиг X", 5.0], ["Сдвиг Y", 0.0], ["Сдвиг Z", 0.0], ["Поворот Z на копию", 0.0]]
	for i in rows.size():
		var label := Label.new()
		label.text = rows[i][0]
		table.add_child(label)
		var spin := SpinBox.new()
		spin.min_value = 1.0 if i == 0 else -10000.0
		spin.max_value = 200.0 if i == 0 else 10000.0
		spin.step = 1.0 if i == 0 else 0.001
		spin.value = rows[i][1]
		table.add_child(spin)
		array_spins.append(spin)
	array_dialog.confirmed.connect(_make_array)
	ui.add_child(array_dialog)

	goto_dialog.title = "Координаты: x, y, z"
	goto_input.placeholder_text = "1958.3, 1343.1, 15.4"
	goto_input.custom_minimum_size = Vector2(420, 48)
	goto_dialog.add_child(goto_input)
	goto_dialog.confirmed.connect(_goto)
	ui.add_child(goto_dialog)


func _build_popups() -> void:
	var items := [
		["Поставить метку здесь", _marker_here],
		["Добавить объект сюда", _add_here],
		["Убрать метку", _clear_marker],
		["Вставить код из буфера", _paste_code],
		["Выделить всё", _select_all],
		["Показать скрытые", _show_all],
	]
	for i in items.size():
		context.add_item(items[i][0], i)
	context.id_pressed.connect(func(id): items[id][1].call())
	ui.add_child(context)

	report_dialog.title = "Проверка моделей"
	report_dialog.dialog_autowrap = true
	report_dialog.add_button("Добавить кэш / файлы игры", false, "cache")
	report_dialog.add_button("ГТА СА (основа)", false, "base")
	report_dialog.add_button("Зоны карты", false, "zones")
	report_dialog.custom_action.connect(func(action: StringName):
		report_dialog.hide()
		if action == &"cache":
			_add_cache()
		elif action == &"base":
			_add_base()
		elif action == &"zones":
			_open_zones.call_deferred())
	ui.add_child(report_dialog)
	_build_zone_ui(ui)

	start_screen.title = "Myrza Build"
	start_screen.ok_button_text = "Закрыть"
	var column := VBoxContainer.new()
	start_screen.add_child(column)
	_start_button(column, "Открыть карту", func(): _ask_file(false, [OPEN_FILTER], _open_file))
	_start_button(column, "Новая карта", _new_map)
	_start_button(column, "Продолжить (автосохранение)", _restore)
	_start_button(column, "Последние карты и версии", func():
		start_screen.hide()
		_show_slots())
	_start_button(column, "Выбрать папку игры", func(): _show_dialog(FileDialog.FILE_MODE_OPEN_DIR, [], _load_game))
	ui.add_child(start_screen)


func _start_button(parent: Node, title: String, action: Callable) -> void:
	var b := _button(parent, title, func():
		start_screen.hide()
		action.call_deferred())
	b.custom_minimum_size = Vector2(420, 64)


func _scale_ui(delta: float) -> void:
	ui_scale = clampf(ui_scale + delta, 0.8, 1.3)
	get_window().content_scale_factor = ui_scale
	_set_config("ui_scale", ui_scale)


## Кнопка, которая повторяет действие, пока её держат. Вся серия отменяется за раз.
func _hold_button(parent: Node, title: String, action: Callable) -> void:
	var b := _button(parent, title, func(): pass)
	b.button_down.connect(func():
		if selected < 0:
			return
		_remember()
		action.call()
		repeat_action = action
		repeat_timer.wait_time = 0.4
		repeat_timer.start())
	b.button_up.connect(repeat_timer.stop)


func _move_by(delta: Vector3) -> void:
	if selected < 0:
		repeat_timer.stop()
		return
	_transform_picked(_snapshot(), delta, -1, 0.0)
	_moved_picked()


func _lift(direction: float) -> void:
	_move_by(Vector3(0, 0, direction * step))


## Стрелки: направление на экране, выровненное по ближайшей оси карты.
func _move_screen(direction: Vector2) -> void:
	var turn := snappedf(yaw, PI / 2.0)
	_move_by(Vector3(direction.x, direction.y, 0).rotated(Vector3(0, 0, 1), turn) * step)


func _show_dialog(mode: int, filters: Array, action: Callable, default_name := "") -> void:
	touches.clear()
	dialog_action = action
	dialog.file_mode = mode
	dialog.filters = PackedStringArray(filters)
	dialog_ext = ""
	if mode == FileDialog.FILE_MODE_SAVE_FILE:
		# Заранее вписываем имя: пустое имя давало скрытый файл ".zip".
		var ext := str(filters[0]).get_extension() if filters.size() > 0 else ""
		if ext != "" and not ext.contains(",") and not ext.contains("*"):
			dialog_ext = ext
		# Без фильтра окно не придирается к расширению ("Invalid extension"): дописываем его сами.
		dialog.filters = PackedStringArray()
		dialog.current_file = default_name if default_name != "" else ("myrza." + ext if ext != "" and not ext.contains(",") else "myrza")
	if OS.get_name() == "Android" and not dialog.current_dir.begins_with("/storage"):
		dialog.current_dir = "/storage/emulated/0"
	dialog.popup_centered_ratio(0.9)


func _ask_file(save: bool, filters: Array, action: Callable, default_name := "") -> void:
	_show_dialog(FileDialog.FILE_MODE_SAVE_FILE if save else FileDialog.FILE_MODE_OPEN_FILE, filters, action, default_name)


func _unless_dirty(question: String, action: Callable) -> void:
	if not dirty:
		action.call()
		return
	touches.clear()
	confirm_action = action
	confirm.dialog_text = "Есть несохранённые изменения. " + question
	confirm.popup_centered()


func _say(message: String) -> void:
	status.text = message


func _open_browser() -> void:
	browser_replace = false
	_show_browser("Добавить объект", "Добавить")


func _open_replace() -> void:
	if selected < 0:
		_say("Сначала выберите объект")
		return
	browser_replace = true
	_show_browser("Заменить модель", "Заменить")


func _show_browser(title: String, ok: String) -> void:
	touches.clear()
	browser.title = title
	browser.ok_button_text = ok
	_fill_browser()
	browser.popup_centered(Vector2i(640, 560))


func _fill_browser() -> void:
	browser_list.clear()
	var query := browser_search.text.strip_edges().to_lower()
	var ids := assets.defs.keys()
	ids.sort()
	if query == "":
		# сначала недавние
		var first: Array = recent.duplicate()
		for id in ids:
			if not first.has(id):
				first.append(id)
		ids = first
	for id in ids:
		var model_name: String = assets.defs[id][0] if assets.defs.has(id) else ""
		if query == "" or str(id).begins_with(query) or model_name.contains(query):
			var row := browser_list.add_item("%d   %s" % [id, model_name])
			browser_list.set_item_metadata(row, id)
			if browser_list.item_count >= 300:
				break


func _add_from_browser() -> void:
	var id := -1
	var rows := browser_list.get_selected_items()
	if not rows.is_empty():
		id = browser_list.get_item_metadata(rows[0])
	elif browser_search.text.strip_edges().is_valid_int():
		id = browser_search.text.strip_edges().to_int()
	if id < 0:
		_say("Выберите модель или введите её ID")
		return
	recent.erase(id)
	recent.push_front(id)
	if recent.size() > 20:
		recent.pop_back()
	_set_config("recent", recent)
	if browser_replace:
		_remember()
		for i in picked:
			if objects[i].model >= 0:
				objects[i].model = id
				nodes[i].queue_free()
				nodes[i] = _make_node(objects[i])
		_refresh_outliner()
		_refresh_selection()
	else:
		_append({"model": id, "pos": _to_gta(_spawn_point()), "rot": Vector3.ZERO, "src": -1})


func _title(o: Dictionary) -> String:
	if o.model < 0:
		return o.glb.get_file()
	if assets.defs.has(o.model):
		return "%d %s" % [o.model, assets.defs[o.model][0]]
	return "модель %d" % o.model


var outliner_row := {}
var lit_rows: Array = []


func _refresh_outliner() -> void:
	outliner.clear()
	outliner_row = {}
	lit_rows = []
	var query := search.text.strip_edges().to_lower()
	for i in objects.size():
		var title := _title(objects[i])
		if query == "" or title.to_lower().contains(query):
			var row := outliner.add_item(title)
			outliner.set_item_metadata(row, i)
			outliner_row[i] = row
			if picked.has(i):
				outliner.set_item_custom_bg_color(row, Color(0.8, 0.45, 0.1, 0.45))
				lit_rows.append(row)


func _on_outliner(row: int) -> void:
	var index: int = outliner.get_item_metadata(row)
	if multi:
		_toggle(index)
	else:
		_select(index)
		_focus()


func _update_properties() -> void:
	var has := selected >= 0
	quick.visible = has
	for spin in spins:
		spin.editable = has
	color_button.disabled = not has
	if not has:
		name_label.text = "Ничего не выбрано"
		return
	var o: Dictionary = objects[selected]
	name_label.text = _title(o) if picked.size() < 2 else "Выбрано: %d" % picked.size()
	var box := _picked_box()
	if box.size != Vector3.ZERO:
		name_label.text += "  [%s]" % _size_text(box)
	var p: Vector3 = o.pos
	var r: Vector3 = o.rot
	var values := [p.x, p.y, p.z, r.x, r.y, r.z, o.get("scale", 1.0)]
	for i in spins.size():
		spins[i].set_value_no_signal(values[i])
	spins[6].editable = o.model < 0
	color_button.color = Color.html(o.get("color", "ffffff"))


func _on_spin(value: float, index: int) -> void:
	if selected < 0:
		return
	_remember()
	var active: Dictionary = objects[selected]
	if index < 3:
		var move := Vector3.ZERO
		move[index] = value - active.pos[index]
		_transform_picked(_snapshot(), move, -1, 0.0)
	elif index < 6:
		_transform_picked(_snapshot(), Vector3.ZERO, index - 3, value - active.rot[index - 3])
	else:
		active["scale"] = value
	_changed()


func _snapshot() -> Dictionary:
	var out := {}
	for i in picked:
		out[i] = objects[i].duplicate(true)
	return out


## Сдвиг и поворот всей группы. Поворот по Z вращает группу вокруг активного объекта.
func _transform_picked(starts: Dictionary, move: Vector3, axis: int, degrees: float) -> void:
	var pivot: Vector3 = starts[selected].pos
	for i in starts:
		var pos: Vector3 = starts[i].pos
		var rot: Vector3 = starts[i].rot
		if axis == 2:
			pos = pivot + (pos - pivot).rotated(Vector3(0, 0, 1), deg_to_rad(degrees))
		if axis >= 0:
			rot[axis] = wrapf(rot[axis] + degrees, -180.0, 180.0)
		objects[i].pos = pos + move
		objects[i].rot = rot


# ---------- узлы ----------

static func _basis(rot: Vector3) -> Basis:
	return Basis.from_euler(Vector3(deg_to_rad(rot.x), deg_to_rad(rot.z), deg_to_rad(-rot.y)), EULER_ORDER_YXZ)


static func _to_godot(p: Vector3) -> Vector3:
	return Vector3(p.x, p.z, -p.y)


static func _to_gta(p: Vector3) -> Vector3:
	return Vector3(p.x, -p.z, p.y)


func _load_glb(path: String) -> Node3D:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file(path, state) != OK:
		return null
	return doc.generate_scene(state) as Node3D


var glb_cache := {}
var glb_mesh_list := {}
var mat_textures := {}


## Все узлы с мешами внутри загруженного GLB в порядке обхода: это «объекты Блендера».
func _glb_collect_meshes(node: Node, out: Array) -> void:
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		out.append(node)
	for c in node.get_children():
		_glb_collect_meshes(c, out)


## Положение узла относительно корня GLB.
func _glb_relative_transform(node: Node3D, root: Node3D) -> Transform3D:
	var t := Transform3D.IDENTITY
	var cur: Node = node
	while cur != null and cur != root:
		if cur is Node3D:
			t = (cur as Node3D).transform * t
		cur = cur.get_parent()
	return t


## Открывает GLB-карту по частям: каждый объект Блендера (узел с мешем) становится отдельным объектом редактора
## на своём месте. Возвращает false, если в файле меньше двух объектов.
func _open_glb_map(path: String) -> bool:
	if _file_size(path) > lazy_glb_min:
		return _open_glb_lazy(path)
	var root := _load_glb(path)
	if root == null:
		return false
	var meshes: Array = []
	_glb_collect_meshes(root, meshes)
	if meshes.size() < 2:
		root.queue_free()
		return false
	var key: String = path + "|" + str(FileAccess.get_modified_time(path))
	glb_cache[key] = root
	glb_mesh_list[key] = meshes
	var list: Array = []
	for i in meshes.size():
		var mi: MeshInstance3D = meshes[i]
		var g := _glb_relative_transform(mi, root)
		var sc := g.basis.get_scale()
		var rot_basis := g.basis.orthonormalized()
		var e := rot_basis.get_euler(EULER_ORDER_YXZ)
		var entry := {"model": -1, "glb": path, "gnode": i, "gname": str(mi.name),
			"pos": _to_gta(g.origin), "rot": Vector3(rad_to_deg(e.x), -rad_to_deg(e.z), rad_to_deg(e.y)), "scale": 1.0, "src": -1}
		var uniform := absf(sc.x - sc.y) < 0.001 * maxf(absf(sc.x), 0.001) and absf(sc.y - sc.z) < 0.001 * maxf(absf(sc.y), 0.001) and sc.x > 0.0
		if uniform:
			entry.scale = sc.x
		else:
			entry["gscale"] = [sc.x, sc.y, sc.z]
		list.append(entry)
	_append_many(list)
	_say("Карта из GLB открыта по частям: %d объектов, как в Блендере" % list.size())
	return true


## Размер GLB, начиная с которого файл читается по кускам (целиком он в память телефона не влезет).
var lazy_glb_min := 80 * 1024 * 1024
var glb_lazy := {}
var lazy_cap := 220 * 1024 * 1024
var lazy_queue: Array = []
var lazy_center := Vector3(INF, 0, 0)
var lazy_dirty := true


func _glb_entry(path: String, i: int, gname: String, g: Transform3D) -> Dictionary:
	var sc := g.basis.get_scale()
	var e := g.basis.orthonormalized().get_euler(EULER_ORDER_YXZ)
	var entry := {"model": -1, "glb": path, "gnode": i, "gname": gname,
		"pos": _to_gta(g.origin), "rot": Vector3(rad_to_deg(e.x), -rad_to_deg(e.z), rad_to_deg(e.y)), "scale": 1.0, "src": -1}
	var uniform := absf(sc.x - sc.y) < 0.001 * maxf(absf(sc.x), 0.001) and absf(sc.y - sc.z) < 0.001 * maxf(absf(sc.y), 0.001) and sc.x > 0.0
	if uniform:
		entry.scale = sc.x
	else:
		entry["gscale"] = [sc.x, sc.y, sc.z]
	return entry


func _lazy_key(path: String) -> String:
	return path + "|" + str(FileAccess.get_modified_time(path))


## Очень большой GLB: читаем только описание, вершины и картинки подгружаем рядом с камерой.
func _open_glb_lazy(path: String) -> bool:
	_say("Большой GLB: читаю описание сцены...")
	var lz := GlbLazy.new()
	if not lz.open(path):
		_say("GLB не открыт: " + lz.error)
		return false
	if lz.parts.size() < 1:
		_say("В GLB нет мешей")
		return false
	glb_lazy[_lazy_key(path)] = lz
	var list: Array = []
	for i in lz.parts.size():
		var p: Dictionary = lz.parts[i]
		list.append(_glb_entry(path, i, p.name, p.xf))
	_append_many(list)
	part_pick = true   # в большой карте часто несколько предметов склеены в один: нажатие берёт только кусок
	_say("Большой GLB открыт: %d объектов. Рядом с камерой подгружаются, остальное серые коробки. Нажатие берёт отдельный кусок (двойное: объект целиком)." % list.size())
	return true


## Достраивает меш объекта из большого GLB. Возвращает true, если получилось.
func _lazy_fill(holder: Node3D) -> bool:
	var o: Dictionary = holder.get_meta("lazy_o")
	var lz: GlbLazy = glb_lazy.get(_lazy_key(o.glb))
	if lz == null:
		return false
	var gi := int(o.gnode)
	if gi < 0 or gi >= lz.parts.size():
		return false
	var mesh := lz.get_mesh(int(lz.parts[gi].mesh))
	if mesh == null:
		holder.set_meta("lazy_failed", true)
		return false
	for child in holder.get_children():
		holder.remove_child(child)
		child.queue_free()
	var part := MeshInstance3D.new()
	part.mesh = mesh
	if o.has("gscale"):
		part.transform = Transform3D(Basis.from_scale(Vector3(o.gscale[0], o.gscale[1], o.gscale[2])), Vector3.ZERO)
	_limit_range(part)
	holder.add_child(part)
	holder.remove_meta("bounds")   # коробка заглушки больше не годится для выбора пальцем
	_apply_look(holder, o)
	return true


func _lazy_stub(holder: Node3D) -> void:
	for child in holder.get_children():
		holder.remove_child(child)
		child.queue_free()
	var box := MeshInstance3D.new()
	box.mesh = placeholder_mesh
	box.visibility_range_end = 500.0
	box.set_meta("placeholder", true)
	holder.add_child(box)
	if holder.has_meta("bounds"):
		holder.remove_meta("bounds")


func _lazy_is_stub(holder: Node3D) -> bool:
	for c in holder.get_children():
		if c.has_meta("placeholder"):
			return true
	return holder.get_child_count() == 0


## Рядом с камерой достраиваем объекты большого GLB, далёкие возвращаем в коробки, когда память кончается.
func _lazy_step() -> void:
	if glb_lazy.is_empty():
		return
	var reach := minf(maxf(load_radius, distance * 1.2), 700.0)
	if lazy_dirty or target.distance_to(lazy_center) > reach * 0.25:
		lazy_dirty = false
		lazy_center = target
		var found: Array = []
		for i in mini(objects.size(), nodes.size()):
			var node: Node3D = nodes[i]
			if not node.has_meta("lazy_o") or node.has_meta("lazy_failed") or not _lazy_is_stub(node):
				continue
			var d := Vector2(node.position.x - target.x, node.position.z - target.z).length()
			if d <= reach:
				found.append([d, node])
		found.sort_custom(func(a, b): return a[0] < b[0])
		lazy_queue = found.slice(0, 4000)
	if lazy_queue.is_empty():
		return
	var started := Time.get_ticks_msec()
	var budget := 10 if (not touches.is_empty() or flying) else 35
	while not lazy_queue.is_empty() and Time.get_ticks_msec() - started < budget:
		var item: Array = lazy_queue.pop_front()
		if is_instance_valid(item[1]) and _lazy_is_stub(item[1]):
			_lazy_fill(item[1])
	var used := 0
	for lz in glb_lazy.values():
		used += lz.cache_bytes
	if used > lazy_cap:
		_lazy_evict(reach * 0.7)


func _lazy_evict(keep_within: float) -> void:
	for i in mini(objects.size(), nodes.size()):
		var node: Node3D = nodes[i]
		if node.has_meta("lazy_o") and not _lazy_is_stub(node):
			if Vector2(node.position.x - target.x, node.position.z - target.z).length() > keep_within:
				_lazy_stub(node)
	for lz in glb_lazy.values():
		lz.clear_cache()
	lazy_dirty = true


func _node_key(o: Dictionary) -> String:
	return "%d|%s%s|%s|%s|%s|%s|%s|%s" % [o.model, o.get("glb", ""), ("#" + str(o.gnode)) if o.has("gnode") else "", o.get("color", ""), o.get("texture", ""), o.get("gtex", ""), o.get("flat", false), str(o.get("retex", "")) + str(o.get("mats", "")), flat_all]


func _make_node(o: Dictionary) -> Node3D:
	var holder := Node3D.new()
	holder.set_meta("key", _node_key(o))
	if o.model < 0:
		if o.glb.get_extension().to_lower() == "dff":
			var custom := assets.mesh_from_file(o.glb)
			if custom:
				var part := MeshInstance3D.new()
				part.mesh = custom
				holder.add_child(part)
		else:
			var cache_key: String = o.glb + "|" + str(FileAccess.get_modified_time(o.glb))
			if o.has("gnode") and not glb_lazy.has(cache_key) and not glb_cache.has(cache_key) and _file_size(o.glb) > lazy_glb_min:
				var lz := GlbLazy.new()
				if lz.open(o.glb):
					glb_lazy[cache_key] = lz
			if glb_lazy.has(cache_key) and o.has("gnode"):
				holder.set_meta("lazy_o", o)
				lazy_dirty = true
			elif not glb_cache.has(cache_key):
				glb_cache[cache_key] = _load_glb(o.glb)
			var cached: Node = glb_cache.get(cache_key)
			if cached and o.has("gnode"):
				if not glb_mesh_list.has(cache_key):
					var found: Array = []
					_glb_collect_meshes(cached, found)
					glb_mesh_list[cache_key] = found
				var list: Array = glb_mesh_list[cache_key]
				var gi := int(o.gnode)
				if gi >= 0 and gi < list.size():
					var src: MeshInstance3D = list[gi]
					var part := MeshInstance3D.new()
					part.mesh = src.mesh
					for si in src.mesh.get_surface_count():
						var ov := src.get_surface_override_material(si)
						if ov:
							part.set_surface_override_material(si, ov)
					if o.has("gscale"):
						part.transform = Transform3D(Basis.from_scale(Vector3(o.gscale[0], o.gscale[1], o.gscale[2])), Vector3.ZERO)
					_limit_range(part)
					holder.add_child(part)
			elif cached:
				holder.add_child(cached.duplicate())
		if holder.get_child_count() > 0:
			_apply_look(holder, o)
	else:
		var mesh: ArrayMesh = null
		if assets.is_ready(o.model):
			mesh = assets.get_mesh(o.model)
		else:
			stream_dirty = true
		if mesh:
			var mi := MeshInstance3D.new()
			mi.mesh = mesh
			_limit_range(mi)
			holder.add_child(mi)
			_apply_look(holder, o)
		holder.set_meta("look_o", o)
	if holder.has_meta("lazy_o"):
		_lazy_stub(holder)
	elif holder.get_child_count() == 0:
		var box := MeshInstance3D.new()
		box.mesh = placeholder_mesh
		box.set_meta("placeholder", true)
		holder.add_child(box)
		if objects.size() <= 300:
			var label := Label3D.new()
			label.text = str(o.model)
			label.position.y = 1.0
			label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
			holder.add_child(label)
	add_child(holder)
	_place(holder, o)
	return holder


## Радиус растёт при отдалении, но не больше чем втрое: вся карта сразу не грузится.
func _reach() -> float:
	return minf(maxf(load_radius, distance * 1.2), load_radius * 3.0)


## Очередь: только модели рядом с камерой, ближние первыми.
func _queue_models(reach: float) -> void:
	stream_dirty = false
	stream_center = target
	stream_reach = reach
	waiting = {}
	var nearest := {}
	for i in mini(objects.size(), nodes.size()):
		var model: int = objects[i].model
		if model < 0 or assets.is_ready(model):
			continue
		var node: Node3D = nodes[i]
		var d := Vector2(node.position.x - target.x, node.position.z - target.z).length()
		if not waiting.has(model):
			waiting[model] = []
			nearest[model] = d
		waiting[model].append(node)
		nearest[model] = minf(nearest[model], d)
	pending = waiting.keys().filter(func(m): return nearest[m] <= reach)
	pending.sort_custom(func(x, y): return nearest[x] < nearest[y])
	pending_total = pending.size()


func _process(delta: float) -> void:
	if flying:
		_fly_step(delta)
	if exporting:
		return
	_lazy_step()
	var reach := _reach()
	if stream_dirty or target.distance_to(stream_center) > stream_reach * 0.25 or reach > stream_reach * 1.25:
		_queue_models(reach)
	if pending.is_empty():
		return
	var started := Time.get_ticks_msec()
	# Пока палец на экране, грузим понемногу, чтобы не дёргалось.
	var budget := 14 if (not touches.is_empty() or flying) else 45
	while not pending.is_empty() and Time.get_ticks_msec() - started < budget:
		_load_next_model()
	if pending.is_empty():
		_say("Модели рядом загружены")
		_update_markers()
	else:
		_say("Модели рядом: %d из %d. Можно уже работать." % [pending_total - pending.size(), pending_total])


## Мелкие предметы далеко не рисуются: меньше вызовов отрисовки на слабом телефоне.
func _limit_range(mi: MeshInstance3D) -> void:
	var size := mi.mesh.get_aabb().size.length()
	if size < 150.0:
		mi.visibility_range_end = maxf(200.0, size * 45.0)


func _load_next_model() -> void:
	var model: int = pending.pop_front()
	_fill_model(model, waiting.get(model, []))
	waiting.erase(model)


func _fill_model(model: int, holders: Array) -> void:
	var mesh := assets.get_mesh(model)
	if mesh == null:
		return
	for holder in holders:
		if not is_instance_valid(holder):
			continue
		for child in holder.get_children():
			holder.remove_child(child)
			child.queue_free()
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		_limit_range(mi)
		holder.add_child(mi)
		if holder.has_meta("look_o"):
			_apply_look(holder, holder.get_meta("look_o"))
		if holder.has_meta("bounds"):
			holder.remove_meta("bounds")


## Дорога может идти туда, где модели ещё не подгружены (камера далеко): грузим всё в полосе вокруг неё сразу.
func _ensure_models_in_rect(lo: Vector2, hi: Vector2, margin := 300.0) -> int:
	var by_model := {}
	for i in mini(objects.size(), nodes.size()):
		var model: int = objects[i].model
		if model < 0:
			continue
		var node: Node3D = nodes[i]
		var is_stub := node.get_child_count() == 0
		for c in node.get_children():
			if c.has_meta("placeholder"):
				is_stub = true
				break
		if not is_stub:
			continue
		if node.position.x < lo.x - margin or node.position.x > hi.x + margin or node.position.z < lo.y - margin or node.position.z > hi.y + margin:
			continue
		if not by_model.has(model):
			by_model[model] = []
		by_model[model].append(node)
	var loaded := 0
	for model in by_model:
		_fill_model(model, by_model[model])
		pending.erase(model)
		waiting.erase(model)
		loaded += 1
		if loaded >= 200:
			break
	if loaded > 0:
		stream_dirty = true
	return loaded


## Перед экспортом нужны все модели карты.
func _finish_loading() -> void:
	_queue_models(INF)
	while not pending.is_empty():
		_load_next_model()
	stream_dirty = true


## Как _finish_loading, но с прогрессом и без зависания окна: интерфейс успевает обновляться.
func _finish_loading_async(label: String) -> void:
	_queue_models(INF)
	var total := maxi(pending.size(), 1)
	var shown := Time.get_ticks_msec()
	while not pending.is_empty():
		_load_next_model()
		if Time.get_ticks_msec() - shown > 250:
			_say("%s: загружаю модели %d из %d..." % [label, total - pending.size(), total])
			await get_tree().process_frame
			shown = Time.get_ticks_msec()
	stream_dirty = true


## Даёт окну выбора файла закрыться и показывает сообщение, прежде чем начнётся тяжёлая работа.
func _before_export(text: String) -> void:
	_say(text)
	await get_tree().process_frame
	await get_tree().process_frame


## Загружает модели только выбранных объектов (не всей карты).
func _load_picked_models() -> void:
	var need := {}
	var wanted: Array = picked.duplicate()
	if selected >= 0 and not wanted.has(selected):
		wanted.append(selected)
	for i in wanted:
		var m: int = objects[i].model
		if m >= 0 and not assets.is_ready(m):
			need[m] = []
	if need.is_empty():
		return
	for j in mini(objects.size(), nodes.size()):
		if need.has(objects[j].model):
			need[objects[j].model].append(nodes[j])
	waiting = need
	pending = need.keys()
	while not pending.is_empty():
		_load_next_model()
	stream_dirty = true


func _place(node: Node3D, o: Dictionary) -> void:
	var size: float = o.get("scale", 1.0)
	node.visible = not o.get("hidden", false)
	node.transform = Transform3D(_basis(o.rot).scaled_local(Vector3.ONE * size), _to_godot(o.pos))


## Готовые узлы используются повторно, поэтому отмена на большой карте быстрая.
func _rebuild(force := false) -> void:
	var pool := {}
	for n in nodes:
		if force:
			n.queue_free()
			continue
		var old: String = n.get_meta("key")
		if not pool.has(old):
			pool[old] = []
		pool[old].append(n)
	nodes = []
	for o in objects:
		var key := _node_key(o)
		if pool.has(key) and not pool[key].is_empty():
			var reused: Node3D = pool[key].pop_back()
			_place(reused, o)
			nodes.append(reused)
		else:
			nodes.append(_make_node(o))
	for list in pool.values():
		for n in list:
			n.queue_free()
	_select(mini(selected, objects.size() - 1))
	_refresh_outliner()


static func _meshes_of(root: Node) -> Array:
	var out: Array = []
	if root is MeshInstance3D and root.mesh:
		out.append(root)
	for c in root.get_children():
		out.append_array(_meshes_of(c))
	return out


func _bounds(node: Node3D) -> AABB:
	if node.has_meta("bounds"):
		return node.get_meta("bounds")
	var box := AABB()
	var first := true
	var inverse := node.global_transform.affine_inverse()
	for mi in _meshes_of(node):
		var part: AABB = (inverse * mi.global_transform) * mi.get_aabb()
		box = part if first else box.merge(part)
		first = false
	node.set_meta("bounds", box)
	return box


func _select(index: int) -> void:
	selected = index
	picked = [] if index < 0 else [index]
	_refresh_selection()


func _toggle(index: int) -> void:
	if index < 0:
		return
	if picked.has(index):
		picked.erase(index)
		selected = -1 if picked.is_empty() else picked.back()
	else:
		picked.append(index)
		selected = index
	_refresh_selection()


func _marker_transform(node: Node3D) -> Transform3D:
	var box := _bounds(node)
	return node.global_transform * Transform3D(Basis.from_scale(box.size.max(Vector3.ONE * 0.2) * 1.03), box.get_center())


func _update_markers() -> void:
	for child in extra_markers.get_children():
		child.queue_free()
	marker.visible = selected >= 0
	if selected < 0:
		return
	marker.global_transform = _marker_transform(nodes[selected])
	if picked.size() < 2:
		return
	var boxes: Array = []
	if picked.size() <= 30:
		for i in picked:
			if i != selected:
				boxes.append(_marker_transform(nodes[i]))
	else:
		# Для большой группы одна общая рамка: так не тормозит.
		var all := AABB(nodes[selected].position, Vector3.ZERO)
		for i in picked:
			all = all.expand(nodes[i].position)
		all = all.grow(2.0)
		boxes.append(Transform3D(Basis.from_scale(all.size), all.get_center()))
	for place in boxes:
		var copy := MeshInstance3D.new()
		copy.mesh = marker.mesh
		copy.material_override = marker.material_override
		extra_markers.add_child(copy)
		copy.global_transform = place


func _refresh_selection() -> void:
	_update_markers()
	outliner.deselect_all()
	for row in lit_rows:
		if row < outliner.item_count:
			outliner.set_item_custom_bg_color(row, Color(0, 0, 0, 0))
	lit_rows = []
	for i in picked:
		if outliner_row.has(i):
			outliner.set_item_custom_bg_color(outliner_row[i], Color(0.8, 0.45, 0.1, 0.45))
			lit_rows.append(outliner_row[i])
	if outliner_row.has(selected):
		outliner.select(outliner_row[selected])
		outliner.ensure_current_is_visible()
	_update_gizmo()
	_update_properties()


func _update_gizmo() -> void:
	gizmo.visible = selected >= 0 and tool_mode != Tool.SELECT and not trace_pretty
	if gizmo.visible:
		gizmo.position = nodes[selected].position
		gizmo.scale = Vector3.ONE * distance * 0.14


func _set_tool(value: int) -> void:
	tool_mode = value
	_update_gizmo()
	if value == Tool.SCALE:
		_say("Размер меняется только у GLB-моделей: карты SAMP/MTA его не хранят.")


# ---------- правка ----------

func _remember() -> void:
	history.append(objects.duplicate(true))
	# Копия большой карты тяжёлая: на ней хранится меньше шагов.
	var keep := clampi(60000 / maxi(objects.size(), 1), 4, 50)
	while history.size() > keep:
		history.pop_front()
	future.clear()
	dirty = true
	autosave_needed = true


func _undo() -> void:
	if history.is_empty():
		return
	future.append(objects.duplicate(true))
	objects = history.pop_back()
	dirty = true
	autosave_needed = true
	_rebuild()


func _redo() -> void:
	if future.is_empty():
		return
	history.append(objects.duplicate(true))
	objects = future.pop_back()
	dirty = true
	autosave_needed = true
	_rebuild()


func _changed() -> void:
	for i in picked:
		_place(nodes[i], objects[i])
	_refresh_selection()


## Только положение: список объектов не трогаем, чтобы палец не тормозил.
func _moved_picked() -> void:
	for i in picked:
		_place(nodes[i], objects[i])
	_update_markers()
	_update_gizmo()
	_update_properties()


func _append(o: Dictionary) -> void:
	_remember()
	objects.append(o)
	nodes.append(_make_node(o))
	selected = objects.size() - 1
	_refresh_outliner()
	_select(selected)


func _reset_document_after_glb(path: String) -> void:
	current_path = path
	current_slot = ""
	selected = -1
	picked = []
	_refresh_selection()
	_view_all()
	_remember_session()


func _add_glb(path: String) -> void:
	_append({"model": -1, "glb": path, "pos": _to_gta(_spawn_point()), "rot": Vector3.ZERO, "scale": 1.0, "src": -1})


func _copy_selected() -> void:
	if selected < 0:
		return
	var copies: Array = []
	for i in picked:
		var o: Dictionary = objects[i].duplicate(true)
		o.pos.x += step
		o.src = -1
		copies.append(o)
	_append_many(copies)


## Добавляет объекты и выделяет их.
func _append_many(list: Array) -> void:
	if list.is_empty():
		return
	_remember()
	var added: Array = []
	for o in list:
		added.append(objects.size())
		objects.append(o)
		nodes.append(_make_node(o))
	picked = added
	selected = added.back()
	_refresh_outliner()
	_refresh_selection()


func _delete() -> void:
	if selected < 0:
		return
	_remember()
	var order: Array = picked.duplicate()
	order.sort()
	order.reverse()
	for i in order:
		objects.remove_at(i)
		nodes[i].queue_free()
		nodes.remove_at(i)
	picked = []
	selected = -1
	_refresh_outliner()
	_refresh_selection()
	_say("Удалено: %d. Вернуть: ↶" % order.size())


func _reset_rotation() -> void:
	if selected < 0:
		return
	_remember()
	for i in picked:
		objects[i].rot = Vector3.ZERO
	_changed()


## Высота поверхности под точкой: самая верхняя из тех, что ниже from_y.
func _ground_at(x: float, z: float, from_y: float, skip: Dictionary) -> float:
	var origin := Vector3(x, from_y, z)
	var best := -INF
	for i in nodes.size():
		if skip.has(i):
			continue
		var node: Node3D = nodes[i]
		if not node.visible:
			continue
		var world: AABB = node.global_transform * _bounds(node)
		if x < world.position.x or x > world.end.x or z < world.position.z or z > world.end.z or world.position.y > from_y:
			continue
		for mi in _meshes_of(node):
			if mi.has_meta("placeholder"):
				continue
			var tri = mi.mesh.get_meta("tri") if mi.mesh.has_meta("tri") else null
			if tri == null:
				tri = mi.mesh.generate_triangle_mesh()
				mi.mesh.set_meta("tri", tri)
			if tri == null:
				continue
			var local: Transform3D = mi.global_transform.affine_inverse()
			var found: Dictionary = tri.intersect_ray(local * origin, (local.basis * Vector3.DOWN).normalized())
			if not found.is_empty():
				best = maxf(best, (mi.global_transform * found.position).y)
	return best


## Опускает (или поднимает) выбранные объекты так, чтобы их низ лёг на поверхность под ними.
func _to_ground() -> void:
	if selected < 0:
		_say("Сначала выберите объект")
		return
	var skip := {}
	for i in picked:
		skip[i] = true
	var plan := {}
	for i in picked:
		var node: Node3D = nodes[i]
		var world: AABB = node.global_transform * _bounds(node)
		var centre := world.get_center()
		var ground := _ground_at(centre.x, centre.z, world.position.y + 2.0, skip)
		if ground > -INF:
			plan[i] = ground - world.position.y
	if plan.is_empty():
		_say("Под объектом нет поверхности: земля не найдена или ещё не загружена")
		return
	_remember()
	for i in plan:
		objects[i].pos.z += plan[i]
	_changed()
	_say("Посажено на землю: %d из %d" % [plan.size(), picked.size()])


func _align() -> void:
	if selected < 0:
		return
	_remember()
	for i in picked:
		var p: Vector3 = objects[i].pos
		objects[i].pos = p.snapped(Vector3.ONE * step)
	_changed()


func _toggle_snap() -> void:
	snap = not snap
	snap_button.set_pressed_no_signal(snap)
	_say("Привязка к шагу: " + ("включена" if snap else "выключена"))


# ---------- строительство ----------

func _open_array() -> void:
	if selected < 0:
		_say("Сначала выберите объект")
		return
	touches.clear()
	array_dialog.popup_centered()


func _make_array() -> void:
	if selected < 0:
		return
	var count := int(array_spins[0].value)
	var offset := Vector3(array_spins[1].value, array_spins[2].value, array_spins[3].value)
	var turn: float = array_spins[4].value
	var pivot: Vector3 = objects[selected].pos
	var walked := Vector3.ZERO
	var list: Array = []
	for n in range(1, count + 1):
		walked += offset.rotated(Vector3(0, 0, 1), deg_to_rad(turn * (n - 1)))
		for i in picked:
			var o: Dictionary = objects[i].duplicate(true)
			var from: Vector3 = o.pos
			o.pos = pivot + walked + (from - pivot).rotated(Vector3(0, 0, 1), deg_to_rad(turn * n))
			o.rot.z = wrapf(o.rot.z + turn * n, -180.0, 180.0)
			o.src = -1
			list.append(o)
	_append_many(list)


## Копия вплотную к активному объекту вдоль его собственной оси.
func _attach(direction: Vector3) -> void:
	if selected < 0:
		_say("Сначала выберите объект")
		return
	var o: Dictionary = objects[selected].duplicate(true)
	var size := _bounds(nodes[selected]).size * float(o.get("scale", 1.0))
	var offset := direction * Vector3(size.x, size.z, size.y)
	var r: Vector3 = o.rot
	offset = offset.rotated(Vector3(0, 1, 0), deg_to_rad(r.y))
	offset = offset.rotated(Vector3(1, 0, 0), deg_to_rad(r.x))
	offset = offset.rotated(Vector3(0, 0, 1), deg_to_rad(r.z))
	o.pos += offset
	o.src = -1
	_append_many([o])


func _select_all() -> void:
	picked = []
	for i in objects.size():
		if nodes[i].visible:
			picked.append(i)
	selected = -1 if picked.is_empty() else picked.back()
	_refresh_selection()


func _select_same() -> void:
	if selected < 0:
		return
	var model: int = objects[selected].model
	var path: String = objects[selected].get("glb", "")
	for i in objects.size():
		if i != selected and nodes[i].visible and objects[i].model == model and objects[i].get("glb", "") == path and not picked.has(i):
			picked.append(i)
	_refresh_selection()


func _hide() -> void:
	if selected < 0:
		return
	_remember()
	for i in picked:
		objects[i]["hidden"] = true
		nodes[i].visible = false
	_select(-1)


func _show_all() -> void:
	_remember()
	for i in objects.size():
		objects[i].erase("hidden")
		nodes[i].visible = true


func _copy_code() -> void:
	var lines := PackedStringArray()
	for i in picked:
		if objects[i].model >= 0:
			lines.append(MapIO.pwn_line(objects[i], dynamic))
	DisplayServer.clipboard_set("\n".join(lines))
	_say("Скопировано строк: %d" % lines.size())


func _paste_code() -> void:
	var content := DisplayServer.clipboard_get()
	var parser := MapIO.new()
	var list: Array = parser.load_text(content, "map" if content.contains("<object") else "pwn")
	for o in list:
		o.src = -1
	if list.is_empty():
		_say("В буфере нет строк CreateObject или <object>")
		return
	_append_many(list)
	_focus()
	_say("Вставлено объектов: %d" % list.size())


func _open_goto() -> void:
	touches.clear()
	goto_dialog.popup_centered()


func _goto() -> void:
	var parts := goto_input.text.replace(",", " ").split(" ", false)
	if parts.size() < 3:
		_say("Нужны три числа: x, y, z")
		return
	target = _to_godot(Vector3(parts[0].to_float(), parts[1].to_float(), parts[2].to_float()))
	_update_camera()


## Объясняет, почему вместо моделей кубики, и где искать недостающее.
func _model_report() -> Dictionary:
	var used := {}
	for o in objects:
		if o.model >= 0:
			used[o.model] = used.get(o.model, 0) + 1
	var no_description: Array = []
	var no_file: Array = []
	var lost := 0
	for id in used:
		if not assets.defs.has(id):
			no_description.append(id)
			lost += used[id]
		elif not assets.files.has(assets.defs[id][0] + ".dff"):
			no_file.append(assets.defs[id][0])
			lost += used[id]
	no_description.sort_custom(func(x, y): return used[x] > used[y])
	var dff := 0
	var txd := 0
	for file_name in assets.files:
		if file_name.ends_with(".dff"):
			dff += 1
		elif file_name.ends_with(".txd"):
			txd += 1
	var text := "Моделей на карте: %d (объектов: %d)\n" % [used.size(), objects.size()]
	text += "Найдено моделей: %d, без модели (кубики): %d объектов\n" % [used.size() - no_description.size() - no_file.size(), lost]
	text += "Подключено файлов: описаний .ide: %d, .dff: %d, .txd: %d, текстур клиента (texdb): %d\n" % [assets.defs.size(), dff, txd, assets.texdb_count()]
	if not no_description.is_empty():
		var top := PackedStringArray()
		for id in no_description.slice(0, 8):
			top.append("%d (×%d)" % [id, used[id]])
		text += "\n1) НЕТ ОПИСАНИЯ (.ide) для %d моделей: %s\n" % [no_description.size(), ", ".join(top)]
		text += "   Это обычные модели GTA SA. Их названия записаны в файлах .ide папки data/maps (в клиенте это папка data рядом с texdb: …/files/data) или в обычной GTA SA. Добавьте основу GTA SA кнопкой «ГТА СА (основа)»: она только заполнит пробелы, карту не заменит.\n"
	if not no_file.is_empty():
		text += "\n2) НЕТ ФАЙЛА МОДЕЛИ для %d: %s\n" % [no_file.size(), ", ".join(PackedStringArray(no_file.slice(0, 8)))]
		text += "   Модель описана, но самого .dff нет. Ищите в .img (gta3.img, samp.img, gta_int.img в папке texdb) или в кэше сервера (папки cache, download, files рядом с texdb).\n"
	for path in assets.zips:
		var kinds := {}
		for e in GameAssets.zip_entries(path):
			var extension: String = e[6].get_extension().to_lower()
			kinds[extension] = kinds.get(extension, 0) + 1
		var parts := PackedStringArray()
		for extension in kinds:
			parts.append("%s: %d" % [extension, kinds[extension]])
		text += "\nВ архиве %s: %s" % [path.get_file(), ", ".join(parts.slice(0, 14))]
	var zones := _zones()
	if zones.size() > 1:
		text += "\n\nКарта состоит из %d отдельных зон (районы и интерьеры лежат далеко друг от друга и на разной высоте). Кнопка «Зоны карты» показывает каждую отдельно." % zones.size()
	return {"text": text, "missing": no_description.size() + no_file.size()}


# ---------- зоны карты ----------

var zone_dialog := AcceptDialog.new()
var zone_list := ItemList.new()
var zone_cache: Array = []


func _build_zone_ui(ui: Control) -> void:
	zone_dialog.title = "Зоны карты"
	zone_dialog.ok_button_text = "Закрыть"
	zone_dialog.add_button("Перейти", false, "go")
	zone_dialog.add_button("Только эта", false, "only")
	zone_dialog.add_button("Показать всё", false, "all")
	zone_dialog.add_button("В Годот (этот район)", false, "godot")
	var column := VBoxContainer.new()
	var hint := Label.new()
	hint.text = "Карта лежит в нескольких местах: улицы и интерьеры. Выберите зону."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(hint)
	zone_list.custom_minimum_size = Vector2(700, 360)
	zone_list.add_theme_font_size_override("font_size", 20)
	column.add_child(zone_list)
	zone_dialog.add_child(column)
	zone_dialog.custom_action.connect(func(action: StringName):
		var pick := zone_list.get_selected_items()
		if action == &"all":
			_show_all()
			_say("Показаны все объекты")
		elif action == &"godot":
			if pick.is_empty():
				_say("Выберите район в списке")
			else:
				var ids: Array = zone_cache[pick[0]].duplicate()
				zone_dialog.hide()
				_show_dialog(FileDialog.FILE_MODE_OPEN_DIR, [], func(f: String):
					if not exporting:
						export_subset = ids
					_export_godot(f))
		elif not pick.is_empty():
			_zone_go(zone_cache[pick[0]])
			if action == &"only":
				_zone_only(zone_cache[pick[0]]))
	zone_list.item_activated.connect(func(index: int): _zone_go(zone_cache[index]))
	ui.add_child(zone_dialog)


## Делит объекты на группы: соседние (до ~60 м по каждой оси) считаются одной зоной.
func _zones() -> Array:
	var cell := 60.0
	var grid := {}
	for i in objects.size():
		var p: Vector3 = objects[i].pos
		var key := Vector3i(floori(p.x / cell), floori(p.y / cell), floori(p.z / cell))
		if not grid.has(key):
			grid[key] = []
		grid[key].append(i)
	var seen := {}
	var zones: Array = []
	for key in grid:
		if seen.has(key):
			continue
		seen[key] = true
		var stack: Array = [key]
		var members: Array = []
		while not stack.is_empty():
			var k: Vector3i = stack.pop_back()
			members.append_array(grid[k])
			for dx in range(-1, 2):
				for dy in range(-1, 2):
					for dz in range(-1, 2):
						var n := k + Vector3i(dx, dy, dz)
						if grid.has(n) and not seen.has(n):
							seen[n] = true
							stack.append(n)
		zones.append(members)
	zones.sort_custom(func(x, y): return x.size() > y.size())
	return zones


func _zone_box(zone: Array) -> AABB:
	var box := AABB(objects[zone[0]].pos, Vector3.ZERO)
	for i in zone:
		box = box.expand(objects[i].pos)
	return box


func _open_zones() -> void:
	touches.clear()
	zone_cache = _zones()
	zone_list.clear()
	for n in zone_cache.size():
		var zone: Array = zone_cache[n]
		var box := _zone_box(zone)
		var c := box.get_center()
		var kind := "улица" if c.z < 300.0 else "интерьер / высота"
		zone_list.add_item("%d. %d объектов, %s\n    центр %d, %d, %d · размер %d × %d м" % [n + 1, zone.size(), kind, c.x, c.y, c.z, box.size.x, box.size.y])
	if zone_cache.is_empty():
		_say("На карте нет объектов")
		return
	zone_list.select(0)
	zone_dialog.popup_centered(Vector2i(760, 640))


func _zone_go(zone: Array) -> void:
	var box := _zone_box(zone)
	target = _to_godot(box.get_center())
	distance = clampf(maxf(box.size.x, box.size.y) * 0.9, 30.0, 700.0)
	_update_camera()


func _zone_only(zone: Array) -> void:
	var inside := {}
	for i in zone:
		inside[i] = true
	for i in objects.size():
		if inside.has(i):
			objects[i].erase("hidden")
			nodes[i].visible = true
		else:
			objects[i]["hidden"] = true
			nodes[i].visible = false
	stream_dirty = true
	_say("Показана одна зона (%d объектов). «Показать всё» вернёт остальное" % zone.size())


## Куда смотреть после загрузки: самая большая зона на улице, иначе самая большая вообще.
func _zone_start(zones: Array) -> Array:
	for zone in zones:
		if _zone_box(zone).get_center().z < 300.0:
			return zone
	return zones[0]


func _add_cache() -> void:
	report_dialog.hide()
	_ask_file(false, ["*.zip"], _import_zip)


func _show_road_report() -> void:
	touches.clear()
	if road_report_dialog.get_parent() == null:
		road_report_dialog.title = "Отчёт по дороге"
		road_report_dialog.dialog_autowrap = true
		add_child(road_report_dialog)
	road_report_dialog.dialog_text = road_last_report
	road_report_dialog.popup_centered(Vector2i(760, 520))


func _show_report() -> void:
	touches.clear()
	report_dialog.dialog_text = _model_report().text
	report_dialog.popup_centered(Vector2i(760, 520))


func _report_if_missing() -> void:
	if _model_report().missing > 0 and not start_screen.visible:
		_show_report()


func _statistics() -> void:
	var models := {}
	var glb := 0
	var hidden := 0
	for o in objects:
		if o.model < 0:
			glb += 1
		else:
			models[o.model] = true
		if o.get("hidden", false):
			hidden += 1
	var game := objects.size() - glb
	var text := "Объектов: %d, разных моделей: %d, GLB: %d, скрыто: %d" % [game, models.size(), glb, hidden]
	if game > 1000 and not dynamic:
		text += "\nБольше 1000 объектов: для SA-MP нужен CreateDynamicObject (streamer)."
	_say(text)


func _set_config(key: String, value: Variant) -> void:
	var config := ConfigFile.new()
	config.load(SETTINGS)
	config.set_value("main", key, value)
	config.save(SETTINGS)


func _toggle_dynamic() -> void:
	dynamic = not dynamic
	map.dynamic = dynamic
	_set_config("dynamic", dynamic)
	_say("Новые строки: " + ("CreateDynamicObject" if dynamic else "CreateObject"))


# ---------- изменение GLB-моделей ----------

func _is_glb() -> bool:
	if selected >= 0 and objects[selected].model < 0:
		return true
	_say("Эта команда работает только с выбранной GLB-моделью")
	return false


## Накладывает цвет и текстуру на копии мешей, чтобы не менять другие объекты.
func _apply_look(holder: Node3D, o: Dictionary) -> void:
	var retex: Dictionary = o.get("retex", {})
	var flat: bool = o.get("flat", false) or flat_all
	var mats: Dictionary = o.get("mats", {})
	if not (o.has("color") or o.has("texture") or o.has("gtex") or flat or not retex.is_empty() or not mats.is_empty()):
		return
	var texture: ImageTexture = null
	if o.has("texture"):
		var img := Image.load_from_file(o.texture)
		if img:
			img.generate_mipmaps()
			texture = ImageTexture.create_from_image(img)
	elif o.has("gtex"):
		var found: Array = assets.find_by_code(o.gtex)
		if not found.is_empty():
			texture = found[0]
	for mi in _meshes_of(holder):
		var mesh: Mesh = mi.mesh.duplicate()
		for i in mesh.get_surface_count():
			var old: Material = mesh.surface_get_material(i)
			var m: StandardMaterial3D = old.duplicate() if old is StandardMaterial3D else StandardMaterial3D.new()
			if o.has("color"):
				m.albedo_color = Color.html(o.color)
			if texture:
				m.albedo_texture = texture
				m.set_meta("tex_id", "o:%s" % (o.get("texture", "") if o.has("texture") else o.get("gtex", "")))
			if retex.has(old.resource_name if old else ""):
				var part := _texture_from_spec(retex[old.resource_name])
				if part:
					m.albedo_texture = part
					m.set_meta("tex_id", "r:%s" % str(retex[old.resource_name]))
					m.vertex_color_use_as_albedo = false
					m.albedo_color = Color.WHITE
			if mats.has(i) or mats.has(str(i)):
				var slot := _mat_texture(String(mats.get(i, mats.get(str(i), ""))))
				if slot:
					m.albedo_texture = slot
					m.set_meta("tex_id", "m:%s" % String(mats.get(i, mats.get(str(i), ""))))
					m.vertex_color_use_as_albedo = false
					m.albedo_color = Color.WHITE
			if flat:
				m.vertex_color_use_as_albedo = false
			mesh.surface_set_material(i, m)
		mi.mesh = mesh


## Замена текстуры из SetDynamicObjectMaterial: код «имя|txd», с запасным поиском по имени.
func _mat_texture(code: String) -> Texture2D:
	if mat_textures.has(code):
		return mat_textures[code]
	var found: Array = assets.find_by_code(code)
	if found.is_empty():
		found = assets.find_by_code(code.get_slice("|", 0))
	var tex: Texture2D = found[0] if not found.is_empty() else null
	mat_textures[code] = tex
	return tex


## Текстура по описанию: {"g": имя из игры} или {"f": путь к картинке}.
func _texture_from_spec(spec: Dictionary) -> Texture2D:
	if spec.has("g"):
		var found: Array = assets.find_by_code(spec.g)
		return found[0] if not found.is_empty() else null
	if spec.has("f"):
		if file_textures.has(spec.f):
			return file_textures[spec.f]
		var img := Image.load_from_file(spec.f)
		if img:
			img.generate_mipmaps()
			var tex := ImageTexture.create_from_image(img)
			file_textures[spec.f] = tex
			return tex
	return null


func _refresh_selected() -> void:
	nodes[selected].queue_free()
	nodes[selected] = _make_node(objects[selected])
	_refresh_selection()


func _look_targets() -> Array:
	return picked.duplicate() if selected >= 0 else []


func _apply_color() -> void:
	if selected < 0:
		return
	var value := color_button.color.to_html(false)
	if value == objects[selected].get("color", "ffffff"):
		return
	_remember()
	for i in _look_targets():
		objects[i]["color"] = value
	_refresh_looks()


func _refresh_looks() -> void:
	for i in _look_targets():
		nodes[i].queue_free()
		nodes[i] = _make_node(objects[i])
	_refresh_selection()


func _need_selection() -> bool:
	if selected < 0:
		_say("Сначала выберите объект (или несколько)")
		return false
	return true


func _ask_texture() -> void:
	if _need_selection():
		_ask_file(false, ["*.png,*.jpg,*.jpeg"], _set_texture)


func _set_texture(path: String) -> void:
	if not _need_selection():
		return
	_remember()
	for i in _look_targets():
		objects[i]["texture"] = path
		objects[i].erase("gtex")
	_refresh_looks()
	_say("Текстура залита на выбранное: %d" % picked.size())


func _set_game_texture(tex_name: String) -> void:
	if not _need_selection():
		return
	_remember()
	for i in _look_targets():
		objects[i]["gtex"] = tex_name
		objects[i].erase("texture")
	_refresh_looks()
	_say("Текстура %s залита на выбранное: %d" % [tex_name.split("|")[0], picked.size()])


## Какая поверхность модели под пальцем: возвращает её исходное название текстуры.
func _surface_pick(index: int, screen: Vector2) -> Array:
	var origin := camera.project_ray_origin(screen)
	var direction := camera.project_ray_normal(screen)
	var best := INF
	var name := ""
	var code := ""
	for mi in _meshes_of(nodes[index]):
		if mi.has_meta("placeholder"):
			continue
		var cache: Dictionary = mi.mesh.get_meta("stris") if mi.mesh.has_meta("stris") else {}
		var local: Transform3D = mi.global_transform.affine_inverse()
		for sidx in mi.mesh.get_surface_count():
			var material: Material = mi.mesh.surface_get_material(sidx)
			if material == null or material.resource_name == "":
				continue
			if not cache.has(sidx):
				var part := ArrayMesh.new()
				part.add_surface_from_arrays(mi.mesh.surface_get_primitive_type(sidx), mi.mesh.surface_get_arrays(sidx))
				cache[sidx] = part.generate_triangle_mesh()
			var tri: TriangleMesh = cache[sidx]
			if tri == null:
				continue
			var found: Dictionary = tri.intersect_ray(local * origin, (local.basis * direction).normalized())
			if found.is_empty():
				continue
			var d := origin.distance_to(mi.global_transform * found.position)
			if d < best:
				best = d
				name = material.resource_name
				code = material.get_meta("code") if material.has_meta("code") else name
		mi.mesh.set_meta("stris", cache)
	return [name, code]


func _start_paint(spec: Dictionary) -> void:
	paint_spec = spec
	paint_mode = true
	paint_bar.visible = true
	paint_swatch.texture = _texture_from_spec(spec)
	paint_label.text = " Текстура: %s. Нажимайте на поверхности " % str(spec.get("g", str(spec.get("f", "")).get_file())).split("|")[0]
	_say("Заливка части: нажимайте на ту поверхность, которую нужно перекрасить. Остальное не изменится.")


func _stop_paint() -> void:
	paint_mode = false
	paint_bar.visible = false
	_say("Заливка закончена")


func _paint_at(index: int, screen: Vector2) -> void:
	if index < 0:
		_say("Мимо объекта")
		return
	var hit: String = _surface_pick(index, screen)[0]
	if hit == "":
		_say("Тут нет текстуры из игры, которую можно заменить")
		return
	_remember()
	var table: Dictionary = objects[index].get("retex", {})
	table[hit] = paint_spec
	objects[index]["retex"] = table
	nodes[index].queue_free()
	nodes[index] = _make_node(objects[index])
	_refresh_selection()
	_say("Заменена только текстура «%s» на этом объекте" % hit)


func _paint_from_file() -> void:
	_ask_file(false, ["*.png,*.jpg,*.jpeg"], func(path): _start_paint({"f": path}))


func _paint_from_game() -> void:
	tex_part = true
	touches.clear()
	tex_dialog.popup_centered(Vector2i(640, 560))
	_fill_textures()


func _paint_eyedrop() -> void:
	eyedrop = true
	eyedrop_part = true
	_say("Пипетка: нажмите на поверхность, чью текстуру взять. Потом нажимайте, куда её залить.")


func _start_eyedrop() -> void:
	if not _need_selection():
		return
	eyedrop = true
	_say("Пипетка: нажмите на объект, чью текстуру взять. Она зальётся на выбранное.")


## Главная текстура объекта: у поверхности с наибольшим числом треугольников.
func _dominant_texture(index: int) -> String:
	var o: Dictionary = objects[index]
	if o.has("gtex"):
		return o.gtex
	var best := ""
	var best_size := -1
	for mi in _meshes_of(nodes[index]):
		for i in mi.mesh.get_surface_count():
			var m: Material = mi.mesh.surface_get_material(i)
			if m == null or m.resource_name == "":
				continue
			var size: int = mi.mesh.surface_get_array_index_len(i)
			if size <= 0:
				size = mi.mesh.surface_get_array_len(i)
			if size > best_size:
				best_size = size
				best = m.get_meta("code") if m.has_meta("code") else m.resource_name
	return best



# ---------- скачать объект и заменить обновлённым ----------

## Если имя не введено (получается скрытый файл ".zip"), подставляем своё.
func _zip_name(path: String, base: String) -> String:
	var name := path.get_file()
	if name.to_lower() == ".zip" or name == "":
		var t := Time.get_datetime_dict_from_system()
		return path.get_base_dir().path_join("myrza_%s_%02d%02d_%02d%02d%02d.zip" % [base, t.month, t.day, t.hour, t.minute, t.second])
	if not path.to_lower().ends_with(".zip"):
		path += ".zip"
	return path


func _picked_center() -> Vector3:
	var box := AABB(nodes[picked[0]].global_position, Vector3.ZERO)
	for i in picked:
		box = box.expand(nodes[i].global_position)
	return box.get_center()


## Выбранное -> ZIP с model.glb и meta.json. Один объект выгружается "как есть" (без поворота и масштаба).
func _download_picked(path: String) -> void:
	if picked.is_empty():
		_say("Сначала выделите объект")
		return
	if exporting:
		return
	exporting = true
	_say("Готовлю объект для скачивания...")
	await get_tree().process_frame
	await get_tree().process_frame
	_download_now(path)
	exporting = false


func _download_now(path: String) -> void:
	_load_picked_models()
	path = _zip_name(path, "object")
	var single := picked.size() == 1
	var root := Node3D.new()
	var meta := {"myrza_object": 1, "single": single, "count": picked.size()}
	if single:
		var o: Dictionary = objects[picked[0]]
		root.add_child(_clean_copy(nodes[picked[0]], Transform3D.IDENTITY))
		meta["pos"] = [o.pos.x, o.pos.y, o.pos.z]
		meta["rot"] = [o.rot.x, o.rot.y, o.rot.z]
		meta["scale"] = o.get("scale", 1.0)
		meta["model"] = o.model
	else:
		var origin := _picked_center()
		for i in picked:
			root.add_child(_clean_copy(nodes[i], Transform3D(Basis(), -origin) * nodes[i].global_transform))
		var gta := _to_gta(origin)
		meta["pos"] = [gta.x, gta.y, gta.z]
	var parts := 0
	for c in root.get_children():
		parts += c.get_child_count()
	if parts == 0:
		root.free()
		_say("У выбранного ещё нет модели (не загрузилась). Подождите и повторите.")
		return
	var tmp := "user://download_tmp.glb"
	_write_glb(root, tmp)
	if not FileAccess.file_exists(tmp):
		return
	var packer := ZIPPacker.new()
	if packer.open(path) != OK:
		_say("Не удалось создать файл: " + path)
		return
	packer.start_file("model.glb")
	packer.write_file(FileAccess.get_file_as_bytes(tmp))
	packer.close_file()
	packer.start_file("meta.json")
	packer.write_file(JSON.stringify(meta).to_utf8_buffer())
	packer.close_file()
	var text := "Myrza Build: объект для правки.\nmodel.glb: откройте в Blender, меняйте как хотите (положение модели в 0,0,0 не двигайте).\nmeta.json: координаты объекта на карте, не удаляйте.\nПотом в приложении: выделите объект, Объект > Заменить выбранное обновлённым.\n"
	packer.start_file("README.txt")
	packer.write_file(text.to_utf8_buffer())
	packer.close_file()
	packer.close()
	DirAccess.remove_absolute(tmp)
	if not FileAccess.file_exists(path):
		_say("ZIP не записался: нет доступа к папке или нет места. Выберите другую папку.")
		return
	var kb := int(FileAccess.get_file_as_bytes(path).size() / 1024)
	var copy_note := ""
	var copy_dir := BACKUP_DIR.get_base_dir().path_join("objects")
	if OS.get_name() == "Android" and DirAccess.make_dir_recursive_absolute(copy_dir) == OK:
		var copy_path := copy_dir.path_join(path.get_file())
		if DirAccess.copy_absolute(path, copy_path) == OK:
			copy_note = "\nКопия: " + copy_path
	_say("Объект скачан: %s (%d КБ). Измените model.glb и верните через «Заменить выбранное обновлённым».%s" % [path, kb, copy_note])


func _replace_from_file(path: String) -> void:
	var meta := {}
	var glb := ""
	DirAccess.make_dir_recursive_absolute("user://objects")
	var target := "user://objects/obj_%d.glb" % Time.get_ticks_msec()
	var kind := path.get_extension().to_lower()
	if kind.begins_with("zip"):
		for e in GameAssets.zip_entries(path):
			var inner: String = str(e[6]).replace("\\", "/")
			if inner.get_file() == "meta.json":
				var parsed = JSON.parse_string(GameAssets.zip_read(e).get_string_from_utf8())
				if parsed is Dictionary:
					meta = parsed
			elif inner.get_extension().to_lower() == "glb" and glb == "":
				if _extract(e, target):
					glb = target
	elif kind == "glb":
		if DirAccess.copy_absolute(path, target) == OK:
			glb = target
	if glb == "":
		_say("В файле нет GLB-модели")
		return
	if meta.has("trace") and picked.is_empty():
		_trace_preview(glb, meta)
		return
	_replace_with(glb, meta)


func _replace_with(glb: String, meta: Dictionary) -> void:
	# Такие же объекты на карте (все ворота, все заборы...): спрашиваем, менять ли и их.
	var twins: Array = []
	if picked.size() == 1 and meta.get("single", true):
		var base: Dictionary = objects[picked[0]]
		for j in objects.size():
			if j == picked[0] or j >= nodes.size():
				continue
			var other: Dictionary = objects[j]
			if (base.model >= 0 and other.model == base.model) or (base.model < 0 and other.model < 0 and other.get("glb", "") == base.get("glb", "") and other.get("glb", "") != ""):
				twins.append(j)
	var sims: Array = []
	if picked.size() == 1 and meta.get("single", true) and objects[picked[0]].model >= 0:
		var stem := _name_stem(_model_name(objects[picked[0]].model))
		if stem.length() >= 3:
			for j in objects.size():
				if j == picked[0] or twins.has(j) or j >= nodes.size() or objects[j].model < 0:
					continue
				if objects[j].model != objects[picked[0]].model and _name_stem(_model_name(objects[j].model)) == stem:
					sims.append(j)
	replace_glb = glb
	replace_meta = meta
	replace_twins = twins
	replace_sims = sims
	if twins.is_empty() and sims.is_empty():
		_replace_apply(0)
		return
	touches.clear()
	var text := ""
	if not twins.is_empty():
		text += "Таких же объектов (та же модель): %d.\n" % twins.size()
	if not sims.is_empty():
		var names := {}
		for j in sims:
			names[_model_name(objects[j].model)] = true
		var shown: Array = names.keys()
		text += "Похожих по названию: %d шт. (%s%s).\nОни станут точной копией нового варианта (форма тоже поменяется).\n" % [sims.size(), ", ".join(shown.slice(0, 5)), "..." if shown.size() > 5 else ""]
	replace_dialog.dialog_text = text + "Что заменить?"
	replace_dialog.get_ok_button().visible = not twins.is_empty()
	replace_sim_button.visible = not sims.is_empty()
	replace_sim_button.text = "Все + похожие по названию (%d)" % (twins.size() + sims.size())
	replace_dialog.popup_centered(Vector2i(560, 0))


var replace_glb := ""
var replace_meta := {}
var replace_twins: Array = []
var replace_dialog := ConfirmationDialog.new()
var replace_sims: Array = []
var replace_sim_button: Button


func _model_name(model: int) -> String:
	return str(assets.defs[model][0]) if assets.defs.has(model) else ""


## Название без номера на конце: забор_01, забор_02 -> забор.
func _name_stem(name: String) -> String:
	var stem := name.to_lower()
	while stem.length() > 0 and (stem[stem.length() - 1].is_valid_int() or stem[stem.length() - 1] in ["_", "-", " "]):
		stem = stem.substr(0, stem.length() - 1)
	return stem


func _build_replace_dialog() -> void:
	replace_dialog.title = "Заменить всех?"
	replace_dialog.ok_button_text = "Да, таких же"
	replace_dialog.cancel_button_text = "Нет, только этот"
	replace_dialog.confirmed.connect(func(): _replace_apply(1))
	replace_dialog.canceled.connect(func(): _replace_apply(0))
	replace_sim_button = replace_dialog.add_button("Все + похожие", false, "sims")
	replace_dialog.custom_action.connect(func(action: StringName):
		if action == "sims":
			replace_dialog.hide()
			_replace_apply(2))
	ui.add_child(replace_dialog)


func _replace_apply(mode: int) -> void:
	var glb := replace_glb
	var meta := replace_meta
	var o := {"model": -1, "glb": glb, "src": -1, "scale": 1.0, "rot": Vector3.ZERO, "pos": _to_gta(_spawn_point())}
	if not picked.is_empty():
		o.pos = _to_gta(_picked_center())
		if picked.size() == 1:
			var old: Dictionary = objects[picked[0]]
			o.pos = old.pos
			o.rot = old.rot
			o.scale = old.get("scale", 1.0)
	if picked.is_empty() and meta.has("pos"):
		# Ничего не выделено: ставим туда, откуда объект скачали.
		o.pos = Vector3(meta.pos[0], meta.pos[1], meta.pos[2])
		if meta.get("single", false):
			o.rot = Vector3(meta.rot[0], meta.rot[1], meta.rot[2])
			o.scale = float(meta.get("scale", 1.0))
	_remember()
	var made: Array = [o]
	var order: Array = picked.duplicate()
	var extra: Array = []
	if mode >= 1:
		extra.append_array(replace_twins)
	if mode >= 2:
		extra.append_array(replace_sims)
	for j in extra:
		var old: Dictionary = objects[j]
		made.append({"model": -1, "glb": glb, "src": -1, "scale": old.get("scale", 1.0), "rot": old.rot, "pos": old.pos})
		order.append(j)
	var removed := order.size()
	order.sort()
	order.reverse()
	for i in order:
		objects.remove_at(i)
		nodes[i].queue_free()
		nodes.remove_at(i)
	picked = []
	for item in made:
		objects.append(item)
		nodes.append(_make_node(item))
	selected = objects.size() - made.size()
	_refresh_outliner()
	_select(selected)
	_say("Заменено: %d. Остальное на местах. Вернуть: ↶" % removed)


# ---------- земля и дороги: выровнять вид ----------

# ---------- текстуры объекта: слить несколько (например все травы) в одну ----------

var surf_dialog := AcceptDialog.new()
var surf_list := ItemList.new()
var surf_rows: Array = []
var tex_many := false
var tex_many_names: Array = []


func _build_surf_dialog() -> void:
	surf_dialog.title = "Текстуры объекта"
	surf_dialog.ok_button_text = "Слить в одну (этот объект)"
	var column := VBoxContainer.new()
	surf_dialog.add_child(column)
	var hint := Label.new()
	hint.text = "Отметьте нужные текстуры (например все травы: смотрите по картинкам). Слить: все отмеченные станут одной, самой крупной из отмеченных. Цвет земли станет ровным."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.custom_minimum_size = Vector2(600, 0)
	column.add_child(hint)
	surf_list.select_mode = ItemList.SELECT_MULTI
	surf_list.custom_minimum_size = Vector2(600, 330)
	surf_list.fixed_icon_size = Vector2i(64, 64)
	surf_list.max_columns = 1
	column.add_child(surf_list)
	surf_dialog.confirmed.connect(func(): _surf_merge(false))
	surf_dialog.add_button("Слить во всей карте", false, "everywhere")
	surf_dialog.add_button("Заменить на текстуру из игры...", false, "game")
	surf_dialog.custom_action.connect(func(action: StringName):
		if action == "everywhere":
			surf_dialog.hide()
			_surf_merge(true)
		elif action == "game":
			_surf_game())
	ui.add_child(surf_dialog)


func _open_surfaces() -> void:
	if not _need_selection():
		return
	var count := {}
	for p in _kept_parts(nodes[selected], []):
		var key := _mat_key(p.mat)
		var verts: PackedVector3Array = p.arrays[Mesh.ARRAY_VERTEX]
		count[key] = count.get(key, 0) + verts.size()
	count.erase("")
	if count.is_empty():
		_say("У объекта нет текстур из игры")
		return
	var keys: Array = count.keys()
	keys.sort_custom(func(a, b): return count[a] > count[b])
	surf_rows = keys
	surf_list.clear()
	for key in keys:
		var found: Array = assets.find_by_code(key)
		var label := str(key).replace("|?", " · ТЕКСТУРЫ НЕТ В ФАЙЛАХ (серый цвет)").replace("|", " · ")
		surf_list.add_item("%s   (%d)" % [label, count[key]], found[0] if not found.is_empty() else null)
	touches.clear()
	surf_dialog.popup_centered(Vector2i(660, 600))


func _surf_chosen() -> Array:
	var chosen: Array = []
	for i in surf_list.get_selected_items():
		chosen.append(surf_rows[i])
	return chosen


func _surf_merge(everywhere: bool) -> void:
	var chosen := _surf_chosen()
	if chosen.size() < 2:
		_say("Отметьте минимум две текстуры, которые слить в одну")
		return
	var names: Array = []
	for code in chosen:
		names.append(str(code).split("|")[0])
	var target := ""
	for code in chosen:
		if not str(code).ends_with("|?"):
			target = code
			break
	if target == "":
		_say("Все отмеченные без картинки: выберите «Заменить на текстуру из игры...»")
		return
	if everywhere:
		_unify_everywhere(names, target)
	else:
		_surf_apply(names, target)


func _surf_game() -> void:
	var chosen := _surf_chosen()
	if chosen.is_empty():
		_say("Сначала отметьте текстуры, которые заменить")
		return
	tex_many_names = []
	for code in chosen:
		tex_many_names.append(str(code).split("|")[0])
	surf_dialog.hide()
	tex_many = true
	tex_part = false
	touches.clear()
	tex_dialog.popup_centered(Vector2i(640, 560))
	_fill_textures()


func _surf_apply(names: Array, target: String) -> void:
	_remember()
	for i in _look_targets():
		var table: Dictionary = objects[i].get("retex", {}).duplicate()
		for n in names:
			table[n] = {"g": target}
		objects[i]["retex"] = table
	_refresh_looks()
	_say("Готово: %d текстур стали «%s». Вернуть: ↶" % [names.size(), target.split("|")[0]])


var unifying := false


## Берёт текстуру выбранного куска и ставит её везде, где в карте есть текстура с таким же именем (из любых txd).
## Меняются только эти поверхности и убирается запечённый цвет: остальное в объектах не трогается.
func _unify_everywhere(names: Array = [], target := "") -> void:
	if not _need_selection() or unifying:
		return
	if target == "":
		target = _dominant_texture(selected)
	if target == "" or target.ends_with("|?"):
		_say("У выбранного нет читаемой текстуры из игры. Откройте «Текстуры объекта» и выберите вручную")
		return
	if names.is_empty():
		names = [target.split("|")[0]]
	var base: String = names[0] if names.size() == 1 else "%d текстур" % names.size()
	unifying = true
	_remember()
	var by_model := {}
	for j in mini(objects.size(), nodes.size()):
		var m: int = objects[j].model
		if not by_model.has(m):
			by_model[m] = []
		by_model[m].append(j)
	var changed: Array = []
	var shown := Time.get_ticks_msec()
	var done := 0
	for m in by_model:
		if m >= 0 and not assets.is_ready(m):
			var group: Array = []
			for j in by_model[m]:
				group.append(nodes[j])
			waiting = {m: group}
			pending = [m]
			_load_next_model()
		for j in by_model[m]:
			var has_name := false
			var other := false
			for mi in _meshes_of(nodes[j]):
				for k in mi.mesh.get_surface_count():
					var mat: Material = mi.mesh.surface_get_material(k)
					if mat != null and names.has(mat.resource_name):
						has_name = true
						if _mat_key(mat) != target:
							other = true
			if not has_name:
				continue
			var table: Dictionary = objects[j].get("retex", {}).duplicate()
			for n in names:
				table[n] = {"g": target}
			objects[j]["retex"] = table
			changed.append(j)
		done += 1
		if Time.get_ticks_msec() - shown > 200:
			_say("Ищу «%s» по карте: %d из %d моделей..." % [base, done, by_model.size()])
			await get_tree().process_frame
			shown = Time.get_ticks_msec()
	for j in changed:
		nodes[j].queue_free()
		nodes[j] = _make_node(objects[j])
	stream_dirty = true
	_refresh_selection()
	unifying = false
	_say("«%s» теперь одинаковые везде: объектов %d. Вернуть: ↶" % [base, changed.size()])


func _select_same_texture() -> void:
	if not _need_selection():
		return
	var code := _dominant_texture(selected)
	if code == "":
		_say("У этого объекта нет текстуры из игры")
		return
	for i in objects.size():
		if not picked.has(i) and nodes[i].visible and _dominant_texture(i).split("|")[0] == code.split("|")[0]:
			picked.append(i)
	_refresh_selection()
	_say("Выделено с текстурой «%s»: %d. Дальше: «выровнять выделенное»." % [code.split("|")[0], picked.size()])


func _unify_look() -> void:
	if not _need_selection():
		return
	var votes := {}
	for i in picked:
		var code := _dominant_texture(i)
		if code != "" and not code.ends_with("|?"):
			votes[code] = votes.get(code, 0) + 1
	if votes.is_empty():
		_say("У выделенного нет текстур из игры")
		return
	var best := ""
	for code in votes:
		if best == "" or votes[code] > votes[best]:
			best = code
	_remember()
	for i in picked:
		objects[i]["gtex"] = best
		objects[i]["flat"] = true
		for field in ["color", "texture", "retex"]:
			objects[i].erase(field)
	_refresh_looks()
	_say("Все %d стали одинаковыми: «%s», без запечённых пятен" % [picked.size(), best.split("|")[0]])


func _copy_look() -> void:
	if not _need_selection():
		return
	var o: Dictionary = objects[selected]
	look_clip = {"gtex": _dominant_texture(selected), "flat": o.get("flat", false) or flat_all, "color": o.get("color", "")}
	_say("Вид запомнен. Выделите другие объекты и нажмите «Вставить вид».")


func _paste_look() -> void:
	if look_clip.is_empty():
		_say("Сначала «Копировать вид объекта»")
		return
	if not _need_selection():
		return
	_remember()
	for i in picked:
		if look_clip.gtex != "":
			objects[i]["gtex"] = look_clip.gtex
			objects[i].erase("texture")
			objects[i].erase("retex")
		if look_clip.flat:
			objects[i]["flat"] = true
		if look_clip.color != "":
			objects[i]["color"] = look_clip.color
		else:
			objects[i].erase("color")
	_refresh_looks()
	_say("Вид вставлен: %d" % picked.size())


func _toggle_flat_all() -> void:
	flat_all = not flat_all
	_set_config("flat_all", flat_all)
	_rebuild(true)
	_say("Ровные цвета на всей карте: " + ("ВКЛ (без запечённых пятен)" if flat_all else "выкл (как в игре)"))


func _flat_colors() -> void:
	if not _need_selection():
		return
	_remember()
	for i in _look_targets():
		objects[i]["flat"] = true
	_refresh_looks()
	_say("Запечённые цвета убраны у выбранного")


func _open_fill() -> void:
	touches.clear()
	fill_dialog.popup_centered(Vector2i(640, 420))


func _build_fill_dialog() -> void:
	fill_dialog.title = "Заливка текстуры"
	fill_dialog.ok_button_text = "Закрыть"
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 10)
	fill_dialog.add_child(column)
	var intro := Label.new()
	intro.text = "1. Выберите, что красить.\n2. Выберите, откуда взять текстуру.\n3. Если красите часть, нажимайте на нужную поверхность объекта на экране: поменяется только она, остальное не тронется."
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	intro.custom_minimum_size = Vector2(560, 0)
	column.add_child(intro)
	fill_target.add_item("Только часть, на которую нажму")
	fill_target.add_item("Весь выбранный объект")
	column.add_child(fill_target)
	for pair in [["Текстура из игры (список с картинками)", _fill_from_game], ["Текстура из файла (PNG, JPG)", _fill_from_file], ["Пипетка: взять текстуру с поверхности на экране", _fill_eyedrop]]:
		var b := _button(column, pair[0], pair[1])
		b.custom_minimum_size = Vector2(0, 56)
	ui.add_child(fill_dialog)


func _fill_part() -> bool:
	return fill_target.selected == 0


func _fill_from_game() -> void:
	fill_dialog.hide()
	if _fill_part():
		_paint_from_game()
	else:
		_show_texture_list()


func _fill_from_file() -> void:
	fill_dialog.hide()
	if _fill_part():
		_paint_from_file()
	else:
		_ask_texture()


func _fill_eyedrop() -> void:
	fill_dialog.hide()
	if _fill_part():
		_paint_eyedrop()
	else:
		_start_eyedrop()


func _texture_chosen(tex_name: String) -> void:
	if tex_many:
		tex_many = false
		_surf_apply(tex_many_names, tex_name)
	elif tex_part:
		tex_part = false
		_start_paint({"g": tex_name})
	else:
		_set_game_texture(tex_name)


func _show_texture_list() -> void:
	tex_part = false
	if not _need_selection():
		return
	touches.clear()
	tex_dialog.popup_centered(Vector2i(640, 560))
	_fill_textures()


func _fill_textures() -> void:
	tex_list.clear()
	var query := tex_search.text.strip_edges().to_lower()
	var total := 0
	for code in assets.texture_codes():
		if query == "" or code.contains(query):
			total += 1
			if tex_list.item_count < 40:
				var found: Array = assets.find_by_code(code)
				var row := tex_list.add_item(code.replace("|", "   ·   "), found[0] if not found.is_empty() else null)
				tex_list.set_item_metadata(row, code)
	tex_hint.text = "Показано %d из %d. Чтобы найти нужную, впишите часть названия." % [tex_list.item_count, total]


func _clear_look() -> void:
	if not _need_selection():
		return
	_remember()
	for i in _look_targets():
		objects[i].erase("color")
		objects[i].erase("texture")
		objects[i].erase("gtex")
		objects[i].erase("flat")
		objects[i].erase("retex")
	_refresh_looks()


# ---------- файлы ----------

func _load_game(path: String) -> void:
	_say("Читаю файлы игры...")
	await get_tree().process_frame
	await get_tree().process_frame
	var report := assets.scan(path)
	_drop_nodes()
	if not assets.defs.is_empty():
		_set_config("game", path)
	_rebuild()
	_say(report)


func _drop_nodes() -> void:
	for n in nodes:
		n.queue_free()
	nodes = []
	pending = []
	pending_total = 0
	selected = -1
	picked = []


func _reset_document() -> void:
	history.clear()
	future.clear()
	dirty = false
	autosave_needed = not objects.is_empty()
	selected = -1
	_rebuild()


func _new_map() -> void:
	if trace_mode:
		_toggle_trace()
	_trace_clear()
	if part_mode:
		_part_end()
	if road_mode:
		_road_cancel()
	if ruler_mode:
		_toggle_ruler()
	_ruler_reset()
	road_template = []
	road_keep = []
	road_src = -1
	marker_set = false
	spawn_pin.visible = false
	marker.visible = false
	touches.clear()
	start_screen.hide()
	report_dialog.hide()
	zone_dialog.hide()
	_drop_nodes()
	map = MapIO.new()
	objects = []
	zone_cache = []
	mat_textures.clear()
	glb_cache.clear()
	glb_mesh_list.clear()
	glb_lazy.clear()
	target = Vector3.ZERO
	distance = 40.0
	_update_camera()
	_refresh_outliner()
	current_path = ""
	current_slot = ""
	_reset_document()
	_refresh_selection()
	_say("Новая карта: пустая сцена. Добавьте объект (меню «Добавить») или откройте файл")


## Добавляет файл в открытую карту. Карта не заменяется и не теряется.
func _add_from_file(path: String) -> void:
	var kind := path.get_extension().to_lower()
	if kind == "glb" or kind == "dff":
		_add_glb(path)
		_focus()
		return
	if not kind.begins_with("zip"):
		_say("Для добавления нужен ZIP, DFF или GLB")
		return
	if importing:
		return
	importing = true
	adding = true
	await _unpack(path)
	adding = false
	importing = false


func _open_file(path: String) -> void:
	var kind := path.get_extension().to_lower()
	var from_zip := ""
	if kind.begins_with("zip"):
		if await _open_project_zip(path):
			return
		from_zip = _godot_scene_in_zip(path)
		if from_zip == "":
			_import_zip(path)
			return
	if kind == "glb":
		_say("Читаю GLB...")
		await get_tree().process_frame
		if _open_glb_map(path):
			_reset_document_after_glb(path)
			return
	if kind == "glb" or kind == "dff":
		_add_glb(path)
		_focus()
		return
	if kind == "rar" or kind == "7z":
		_say("RAR и 7z не поддерживаются: перепакуйте в ZIP")
		return
	var content := from_zip if from_zip != "" else FileAccess.get_file_as_string(path)
	if content == "":
		_say("Не удалось прочитать файл (нужна кодировка UTF-8 и доступ к файлам)")
		return
	_say("Загружаю...")
	await get_tree().process_frame
	await get_tree().process_frame
	if from_zip != "" or path.get_extension().to_lower() == "json":
		content = _godot_to_scene(content, path.get_base_dir())
		if not _load_scene(content):
			_say("Это не файл сцены редактора")
			return
	else:
		map = MapIO.new()
		objects = map.load_text(content, path.get_extension().to_lower())
		assets.learn(map.names)
	current_path = path
	current_slot = ""
	_reset_document()
	var zones := _zones() if not objects.is_empty() else []
	if zones.size() > 1:
		_zone_go(_zone_start(zones))
	elif not objects.is_empty():
		target = _to_godot(objects[0].pos)
		_update_camera()
	_remember_session()
	_say("Объектов: %d%s" % [objects.size(), (", зон: %d (Вид → Зоны карты)" % zones.size()) if zones.size() > 1 else ""])
	if not start_screen.visible:
		if _model_report().missing > 0:
			_show_report()
		elif zones.size() > 1:
			_open_zones()


## Выгрузка «Для Годота» (ZIP или папка): сцена редактора лежит в scene.myrza.json,
## а в старых выгрузках есть только objects.json.
func _godot_scene_in_zip(path: String) -> String:
	var best: Array = []
	for e in GameAssets.zip_entries(path):
		var inner: String = str(e[6]).replace("\\", "/").get_file()
		if inner == "scene.myrza.json":
			best = e
			break
		if inner == "objects.json" and best.is_empty():
			best = e
	if best.is_empty():
		return ""
	return GameAssets.zip_read(best).get_string_from_utf8()


## Если это objects.json из выгрузки для Годота, превращает в сцену редактора.
func _godot_to_scene(content: String, folder: String) -> String:
	var data = JSON.parse_string(content)
	if not (data is Dictionary) or not data.has("chunk_size") or not data.has("objects"):
		return content
	var list: Array = []
	for row in data.objects:
		var c := {"model": int(row.get("model", -1)), "pos": row.pos, "rot": row.rot, "src": -1}
		if row.get("scale", 1.0) != 1.0:
			c["scale"] = row.scale
		if c.model < 0 and str(row.get("file", "")) != "":
			c["glb"] = folder.path_join(row.file)
		list.append(c)
	return JSON.stringify({"kind": "pwn", "text": "", "objects": list, "path": "", "dirty": true, "slot": ""})


## Распаковывает архив в память приложения и загружает из него карту или модели.
func _import_zip(path: String) -> void:
	if importing:
		return
	importing = true
	await _unpack(path)
	importing = false


## Основа GTA SA: файлы нужны только как справочник. Карта из них не открывается,
## ничего в сцену не ставится, а файлы самой карты главнее основы.
func _add_base() -> void:
	report_dialog.hide()
	_ask_file(false, ["*.zip"], _import_base)


func _import_base(path: String) -> void:
	if importing:
		return
	importing = true
	await _unpack(path, true)
	importing = false


const UNPACK_KEEP := ["dff", "txd", "col", "ide", "ipl", "img", "pwn", "map", "inc", "txt", "dat", "cfg", "ini", "glb", "zip", "json"]
const UNPACK_TEXT := ["txt", "dat", "cfg", "ini", "json"]


func _unpack(path: String, base := false) -> void:
	_say("Читаю оглавление " + path.get_file() + "...")
	await get_tree().process_frame
	await get_tree().process_frame
	var entries: Array = GameAssets.zip_entries(path)
	if entries.is_empty():
		_say("Не удалось открыть ZIP: он повреждён, зашифрован или нет доступа")
		return
	var folder := ("user://base/" if base else "user://imports/") + path.get_file().get_basename().validate_filename()
	var source := FileAccess.open(path, FileAccess.READ)
	var stamp := "%d %d" % [source.get_length() if source else 0, FileAccess.get_modified_time(path)]
	var cached := FileAccess.get_file_as_string(folder + "/.done") == stamp
	var maps: Array = []
	var models: Array = []
	var placed: Array = []
	var has_game := false
	var kinds := {}
	var samples := PackedStringArray()
	var skipped := 0
	var skipped_bytes := 0
	var encrypted := GameAssets.zip_encrypted
	var started := Time.get_ticks_msec()
	var shown := started
	var number := -1
	while number + 1 < entries.size():   # вложенные архивы дописываются в конец
		number += 1
		if Time.get_ticks_msec() - shown > 200:
			var left := int((Time.get_ticks_msec() - started) / 1000.0 * (entries.size() - number) / maxi(number, 1))
			_say("%s: %d из %d, осталось около %d с" % ["Открываю" if cached else "Распаковываю", number, entries.size(), left])
			await get_tree().process_frame
			shown = Time.get_ticks_msec()
		var e: Array = entries[number]
		var inner: String = e[6].replace("\\", "/")
		var extension := inner.get_extension().to_lower()
		if inner.contains("..") or inner.is_absolute_path():
			continue
		var out := folder.path_join(inner)
		kinds[extension] = kinds.get(extension, 0) + 1
		if samples.size() < 8:
			samples.append(inner.get_file())
		# Из мода берём только нужное для карты; звук, программы, интерфейс и прочее выбрасываем.
		# Текстуры мобильного клиента: нужен только DXT (остальные форматы - те же текстуры ещё раз).
		var lower := inner.to_lower()
		var texdb_part := lower.ends_with(".dxt.dat") or lower.ends_with(".dxt.toc")
		var texdb_junk := lower.ends_with(".tmb") or lower.ends_with(".unc.dat") or lower.ends_with(".unc.toc") or lower.ends_with(".pvr.dat") or lower.ends_with(".pvr.toc") or lower.ends_with(".etc.dat") or lower.ends_with(".etc.toc")
		if not texdb_part and (texdb_junk or not UNPACK_KEEP.has(extension) or (UNPACK_TEXT.has(extension) and e[4] > 30 * 1048576)):
			skipped += 1
			skipped_bytes += e[4]
			continue
		if base and extension in ["pwn", "map", "inc", "ipl", "glb"]:
			skipped += 1
			continue
		if extension == "dff" or extension == "glb":
			models.append(out)
		if not (cached and FileAccess.file_exists(out)):
			DirAccess.make_dir_recursive_absolute(out.get_base_dir())
			if not _extract(e, out):
				_say("Не удалось записать " + inner.get_file() + ". Проверьте свободное место.")
				return
		if extension == "zip":
			for nested in GameAssets.zip_entries(out):
				nested[6] = inner.get_basename().path_join(nested[6])
				entries.append(nested)
		if extension in ["pwn", "map", "inc"]:
			maps.append(out)
		elif not base and extension in ["txt", "ipl"]:
			placed.append_array(_placements(out))
		elif extension in ["img", "ide"]:
			has_game = true
	var done := FileAccess.open(folder + "/.done", FileAccess.WRITE)
	if done:
		done.store_string(stamp)
		done.close()
	if not base and not assets.zips.has(path):
		assets.zips.append(path)
		_set_config("zips", assets.zips)
	_say("Подключаю модели...")
	await get_tree().process_frame
	var worker := Thread.new()
	worker.start(assets.merge_imports)
	while worker.is_alive():
		await get_tree().create_timer(0.1).timeout
	worker.wait_to_finish()
	if base:
		mat_textures.clear()
		glb_cache.clear()
		glb_mesh_list.clear()
		if not objects.is_empty():
			_rebuild(true)
		var report := _model_report()
		_say("Основа GTA SA подключена (карта не тронута). Не хватает моделей: %d" % report.missing)
		if report.missing > 0 and not objects.is_empty():
			_show_report()
		return
	# Из нескольких файлов берём тот, где больше всего объектов.
	var best := ""
	var best_count := 0
	for candidate in maps:
		var parser := MapIO.new()
		var count: int = parser.load_text(FileAccess.get_file_as_string(candidate), candidate.get_extension().to_lower()).size()
		if count > best_count:
			best_count = count
			best = candidate
	if adding and (best != "" or not placed.is_empty()):
		var extra: Array = placed
		if best != "":
			var parser2 := MapIO.new()
			extra = parser2.load_text(FileAccess.get_file_as_string(best), best.get_extension().to_lower())
			assets.learn(parser2.names)
		# Добавленное ставим вокруг метки (или центра экрана), а не в чужих координатах:
		# так карта остаётся на виду, а новое рядом, и камера никуда не улетает.
		var mean := Vector3.ZERO
		for o in extra:
			mean += o.pos
		mean /= maxi(extra.size(), 1)
		var shift := _to_gta(_spawn_point()) - mean
		for o in extra:
			o.src = -1
			o.pos += shift
		_rebuild()
		_append_many(extra)
		if extra.size() > 20:
			_select(-1)
		else:
			_focus()
		_say("Добавлено объектов: %d. Карта осталась, новое стоит у метки." % extra.size())
		return
	if best != "":
		_drop_nodes()
		await _open_file(best)
		return
	if not placed.is_empty():
		_open_pack(placed)
		return
	_rebuild(true)
	var wanted := {}
	for o in objects:
		if assets.defs.has(o.model):
			wanted[assets.defs[o.model][0]] = true
	var fits := 0
	for file in models:
		if wanted.has(file.get_file().get_basename().to_lower()):
			fits += 1
	if fits > 0:
		_say("Подставлено моделей в открытую карту: %d" % fits)
		return
	# Считаем и модели, лежащие внутри .img.
	var found := 0
	for file_name in assets.files:
		if file_name.ends_with(".dff") and str(assets.files[file_name][0]).begins_with(folder + "/"):
			found += 1
	if found == 0 and models.is_empty():
		var parts := PackedStringArray()
		for kind in kinds:
			parts.append("%s: %d" % [kind if kind != "" else "без расширения", kinds[kind]])
		touches.clear()
		var why := ""
		if encrypted > 0:
			why = "\n\nЗашифрованных файлов (пароль на архиве, прочитать нельзя): %d" % encrypted
		report_dialog.dialog_text = "В архиве %s нет ни моделей, ни карты.\n\nФайлы по типам: %s\n\nНапример: %s%s\n\nВсего файлов в архиве: %d. Пришлите этот текст - я подстрою чтение." % [path.get_file(), ", ".join(parts), ", ".join(samples), why, GameAssets.zip_total]
		report_dialog.popup_centered(Vector2i(760, 480))
		_say("В архиве нет моделей и карты")
		return
	if has_game or models.size() > 50 or models.is_empty():
		_say("Подключено моделей: %d. Карты в архиве нет: откройте её через «Файл → Открыть».%s" % [found, ("\nЛишнее не распаковано: %d файлов, %d МБ" % [skipped, skipped_bytes / 1048576]) if skipped > 0 else ""])
		return
	# Маленький набор моделей без карты: ставим их в сцену.
	var list: Array = []
	var at := _to_gta(_spawn_point())
	for i in models.size():
		list.append({"model": -1, "glb": models[i], "pos": at + Vector3(i * 5.0, 0, 0), "rot": Vector3.ZERO, "scale": 1.0, "src": -1})
	_append_many(list)
	_focus()


## Маленькие файлы пишутся сразу, большие по частям.
func _extract(e: Array, out: String) -> bool:
	if e[4] > 8 * 1024 * 1024:
		return GameAssets.zip_extract(e, out)
	var f := FileAccess.open(out, FileAccess.WRITE)
	if f == null:
		return false
	f.store_buffer(GameAssets.zip_read(e))
	return f.get_error() == OK


## Размещения в формате IPL: id, имя, интерьер, x, y, z, qx, qy, qz, qw, lod.
func _placements(path: String) -> Array:
	var out: Array = []
	for row in GameAssets.text_rows(path, 11):
		if row[1].to_lower().begins_with("lod"):
			continue  # дальние копии тех же объектов
		# Кватернион в IPL обратный; сразу переводим оси в Godot.
		var q := Quaternion(-row[6].to_float(), -row[8].to_float(), row[7].to_float(), row[9].to_float()).normalized()
		var e := Basis(q).get_euler(EULER_ORDER_YXZ)
		out.append({
			"model": row[0].to_int(),
			"pos": Vector3(row[3].to_float(), row[4].to_float(), row[5].to_float()),
			"rot": Vector3(rad_to_deg(e.x), -rad_to_deg(e.z), rad_to_deg(e.y)),
			"src": -1,
		})
	return out


func _open_pack(placed: Array) -> void:
	assets.merge_imports()
	_drop_nodes()
	map = MapIO.new()
	objects = placed
	current_path = ""
	current_slot = ""
	_reset_document()
	dirty = true
	_select(0)
	_focus()
	_remember_session()
	var missing := 0
	for o in objects:
		if not assets.defs.has(o.model):
			missing += 1
	_say("Карта из архива: объектов %d, без модели %d. Сохраните её: Файл → Сохранить." % [objects.size(), missing])


## При запуске ничего не открывает само: на стартовом экране выбор
## «Продолжить», «Новая карта», «Открыть карту».
func _reopen_last(config: ConfigFile) -> void:
	_set_config("restoring", false)
	start_screen.popup_centered.call_deferred()


## Запоминает карту и камеру. Пустой сценой прошлую работу не затирает.
func _remember_session() -> void:
	if current_path == "" and objects.is_empty():
		return
	autosave_needed = true
	_autosave(true)
	_set_config("restoring", false)


func _restore() -> void:
	var content := FileAccess.get_file_as_string(AUTOSAVE)
	if content == "" or not _load_scene(content):
		_say("Автосохранения нет")
		return
	_apply_loaded(content)


func _apply_loaded(content: String) -> void:
	var data: Dictionary = JSON.parse_string(content)
	current_path = data.get("path", "")
	current_slot = data.get("slot", "")
	_reset_document()
	dirty = data.get("dirty", true)
	var view: Array = data.get("camera", [])
	if view.size() == 6:
		target = Vector3(view[0], view[1], view[2])
		yaw = view[3]
		pitch = view[4]
		distance = view[5]
		_update_camera()
	_say("Открыто то, на чём остановились. Объектов: %d" % objects.size())


# ---------- проект в ZIP ----------

## Всё своё (сцена, дороги, свои GLB и картинки) в одном ZIP. Модели игры остаются в приложении.
func _save_project_zip(path: String, with_game := true) -> void:
	if objects.is_empty():
		_say("Карта пуста: нечего сохранять")
		return
	if project_busy:
		return
	project_busy = true
	path = _zip_name(path, "project")
	var data: Dictionary = JSON.parse_string(_scene_json())
	var stored := {}   # исходный путь -> имя в архиве
	var packer := ZIPPacker.new()
	if packer.open(path) != OK:
		_say("Не удалось создать файл: " + path)
		return
	var count := 0
	for c in data.objects:
		for field in ["glb", "texture"]:
			if c.has(field):
				c[field] = _pack_file(packer, stored, c[field])
		if c.has("retex"):
			for key in c.retex:
				if c.retex[key].has("f"):
					c.retex[key]["f"] = _pack_file(packer, stored, c.retex[key].f)
	data["myrza_project"] = 1
	data["path"] = ""
	packer.start_file("project.json")
	packer.write_file(JSON.stringify(data).to_utf8_buffer())
	packer.close_file()
	count = stored.size()
	var game_files := 0
	if with_game:
		packer.compression_level = 1
		var list: Array = []
		var total := 0
		_list_files(GameAssets.IMPORTS, list)
		for file_path in list:
			total += _file_size(file_path)
		var done := 0
		var shown := Time.get_ticks_msec()
		for file_path in list:
			if file_path.get_file() == ".done":
				continue
			var inner: String = "game/" + file_path.trim_prefix(GameAssets.IMPORTS + "/")
			var source := FileAccess.open(file_path, FileAccess.READ)
			if source == null:
				continue
			packer.start_file(inner)
			while not source.eof_reached():
				var chunk := source.get_buffer(8 * 1024 * 1024)
				if chunk.is_empty():
					break
				packer.write_file(chunk)
				done += chunk.size()
				if Time.get_ticks_msec() - shown > 300:
					shown = Time.get_ticks_msec()
					_say("Сохраняю проект в ZIP: %d%% (%d из %d МБ)" % [int(100.0 * done / maxi(total, 1)), done / 1048576, total / 1048576])
					await get_tree().process_frame
			packer.close_file()
			game_files += 1
	packer.close()
	project_busy = false
	dirty = false
	_say("Проект сохранён: %s\nОбъектов: %d, своих файлов: %d, файлов игры: %d.\nОткройте этот ZIP через «Открыть карту», чтобы продолжить." % [path, objects.size(), count, game_files])


var project_busy := false


func _file_size(path: String) -> int:
	var f := FileAccess.open(path, FileAccess.READ)
	return f.get_length() if f else 0


func _list_files(folder: String, out: Array) -> void:
	for file_name in DirAccess.get_files_at(folder):
		out.append(folder.path_join(file_name))
	for sub in DirAccess.get_directories_at(folder):
		_list_files(folder.path_join(sub), out)


func _pack_file(packer: ZIPPacker, stored: Dictionary, source: String) -> String:
	if stored.has(source):
		return stored[source]
	if not FileAccess.file_exists(source):
		return source
	var inner := "files/%d_%s" % [stored.size(), source.get_file()]
	packer.start_file(inner)
	packer.write_file(FileAccess.get_file_as_bytes(source))
	packer.close_file()
	stored[source] = inner
	return inner


## Возвращает true, если это проект Myrza Build, и открывает его.
func _open_project_zip(path: String) -> bool:
	var entries: Array = GameAssets.zip_entries(path)
	var head := -1
	for i in entries.size():
		if str(entries[i][6]) == "project.json":
			head = i
			break
	if head < 0:
		return false
	var text := GameAssets.zip_read(entries[head]).get_string_from_utf8()
	var data = JSON.parse_string(text)
	if not (data is Dictionary) or not data.has("myrza_project"):
		return false
	var folder := "user://projects/" + path.get_file().get_basename().validate_filename()
	var restored_game := false
	var shown := Time.get_ticks_msec()
	for n in entries.size():
		var e: Array = entries[n]
		var inner: String = str(e[6]).replace("\\", "/")
		if inner.contains("..") or inner.is_absolute_path():
			continue
		var out := ""
		if inner.begins_with("files/"):
			out = folder.path_join(inner)
		elif inner.begins_with("game/"):
			out = GameAssets.IMPORTS.path_join(inner.trim_prefix("game/"))
			restored_game = true
			if FileAccess.file_exists(out) and _file_size(out) == int(e[4]):
				continue
		else:
			continue
		DirAccess.make_dir_recursive_absolute(out.get_base_dir())
		_extract(e, out)
		if Time.get_ticks_msec() - shown > 300:
			shown = Time.get_ticks_msec()
			_say("Открываю проект: %d из %d" % [n, entries.size()])
			await get_tree().process_frame
	if restored_game:
		_say("Подключаю модели игры...")
		var worker := Thread.new()
		worker.start(assets.merge_imports)
		while worker.is_alive():
			await get_tree().create_timer(0.1).timeout
		worker.wait_to_finish()
	for c in data.objects:
		for field in ["glb", "texture"]:
			if c.has(field) and str(c[field]).begins_with("files/"):
				c[field] = folder.path_join(c[field])
		if c.has("retex"):
			for key in c.retex:
				if c.retex[key].has("f") and str(c.retex[key].f).begins_with("files/"):
					c.retex[key]["f"] = folder.path_join(c.retex[key].f)
	if not _load_scene(JSON.stringify(data)):
		return false
	_apply_loaded(JSON.stringify(data))
	current_path = ""
	current_slot = ""
	dirty = false
	_remember_session()
	_say("Проект открыт: объектов %d" % objects.size())
	return true


# ---------- проверка карты ----------

var check_dialog := AcceptDialog.new()
var check_groups := {}


func _check_map() -> void:
	touches.clear()
	var missing: Array = []
	var twins: Array = []
	var odd: Array = []
	var floating: Array = []
	var buried: Array = []
	var seen := {}
	for i in objects.size():
		var o: Dictionary = objects[i]
		if o.model >= 0 and not assets.defs.has(o.model):
			missing.append(i)
		var key := "%d|%.2f|%.2f|%.2f|%.0f|%.0f|%.0f" % [o.model, o.pos.x, o.pos.y, o.pos.z, o.rot.x, o.rot.y, o.rot.z]
		if o.model < 0:
			key += "|" + str(o.get("glb", ""))
		if seen.has(key):
			twins.append(i)
		seen[key] = true
		var p: Vector3 = o.pos
		if not (is_finite(p.x) and is_finite(p.y) and is_finite(p.z)) or absf(p.x) > 20000.0 or absf(p.y) > 20000.0 or absf(p.z) > 5000.0:
			odd.append(i)
	# Воздух и земля: только у загруженных моделей рядом и не дольше пары секунд.
	var started := Time.get_ticks_msec()
	var order: Array = range(mini(objects.size(), nodes.size()))
	order.sort_custom(func(a, b): return nodes[a].position.distance_to(target) < nodes[b].position.distance_to(target))
	var tested := 0
	for i in order:
		if Time.get_ticks_msec() - started > 2500:
			break
		var node: Node3D = nodes[i]
		if objects[i].model >= 0 and not assets.is_ready(objects[i].model):
			continue
		var world: AABB = node.global_transform * _bounds(node)
		if world.size.length() > 60.0 or world.size.length() < 0.2:
			continue
		var centre := world.get_center()
		var ground := _ground_at(centre.x, centre.z, world.position.y + 3.0, {i: true})
		tested += 1
		if ground == -INF:
			continue
		var gap := world.position.y - ground
		if gap > 1.5:
			floating.append(i)
		elif gap < -1.5:
			buried.append(i)
	check_groups = {"model": missing, "twin": twins, "odd": odd, "air": floating, "ground": buried}
	var text := "Объектов: %d\n\n" % objects.size()
	text += "Без модели (нет описания): %d\n" % missing.size()
	text += "Дубли (одно и то же место): %d\n" % twins.size()
	text += "Странные координаты: %d\n" % odd.size()
	text += "Висят в воздухе (возможно): %d\n" % floating.size()
	text += "Утонули в земле (возможно): %d\n" % buried.size()
	text += "\nВоздух и землю проверил у %d ближайших загруженных объектов." % tested
	check_dialog.dialog_text = text
	check_dialog.popup_centered(Vector2i(640, 440))


func _select_group(name: String) -> void:
	var list: Array = check_groups.get(name, [])
	if list.is_empty():
		_say("Таких объектов нет")
		return
	picked = list.duplicate()
	selected = picked[0]
	_refresh_selection()
	_focus()
	check_dialog.hide()
	_say("Выделено: %d" % picked.size())


func _build_check_dialog() -> void:
	check_dialog.title = "Проверка карты"
	check_dialog.ok_button_text = "Закрыть"
	check_dialog.dialog_autowrap = true
	for pair in [["Выделить без модели", "model"], ["Выделить дубли", "twin"], ["Выделить в воздухе", "air"], ["Выделить в земле", "ground"], ["Выделить странные", "odd"]]:
		check_dialog.add_button(pair[0], false, pair[1])
	check_dialog.custom_action.connect(_select_group)
	ui.add_child(check_dialog)


# ---------- копия вне приложения ----------
# Данные приложения стираются при удалении. Копия лежит в общей памяти телефона
# и возвращается при первом запуске после новой установки.

const BACKUP_DIR := "/storage/emulated/0/MyrzaBuild/backup"
const BACKUP_PARTS := ["slots", "roads", "projects"]
const BACKUP_FILES := ["autosave.json", "names.json", "settings.cfg"]
var last_backup := 0


func _backup_enabled() -> bool:
	return OS.get_name() == "Android" or OS.has_environment("MYRZA_BACKUP_TEST")


func _backup_root() -> String:
	return OS.get_environment("MYRZA_BACKUP_TEST") if OS.has_environment("MYRZA_BACKUP_TEST") else BACKUP_DIR


static func _copy_tree(from: String, to: String) -> void:
	DirAccess.make_dir_recursive_absolute(to)
	for file_name in DirAccess.get_files_at(from):
		DirAccess.copy_absolute(from.path_join(file_name), to.path_join(file_name))
	for sub in DirAccess.get_directories_at(from):
		_copy_tree(from.path_join(sub), to.path_join(sub))


func _mirror_backup(force := false) -> void:
	if not _backup_enabled() or (not force and Time.get_ticks_msec() - last_backup < 30000):
		return
	last_backup = Time.get_ticks_msec()
	var root := _backup_root()
	DirAccess.make_dir_recursive_absolute(root)
	for part in BACKUP_PARTS:
		if DirAccess.dir_exists_absolute("user://" + part):
			_copy_tree("user://" + part, root.path_join(part))
	for file_name in BACKUP_FILES:
		if FileAccess.file_exists("user://" + file_name):
			DirAccess.copy_absolute("user://" + file_name, root.path_join(file_name))


func _restore_backup() -> void:
	if not _backup_enabled() or FileAccess.file_exists(AUTOSAVE) or DirAccess.dir_exists_absolute(SLOTS):
		return
	var root := _backup_root()
	if not DirAccess.dir_exists_absolute(root):
		return
	for part in BACKUP_PARTS:
		if DirAccess.dir_exists_absolute(root.path_join(part)):
			_copy_tree(root.path_join(part), "user://" + part)
	for file_name in BACKUP_FILES:
		if FileAccess.file_exists(root.path_join(file_name)):
			DirAccess.copy_absolute(root.path_join(file_name), "user://" + file_name)


# ---------- слоты и последние карты ----------

const SLOTS := "user://slots"
const MAX_SLOTS := 30
var current_slot := ""
var slots_dialog := ConfirmationDialog.new()
var slots_list := ItemList.new()
var slot_ids: Array = []
var last_thumb := 0


func _slot_for(path: String) -> String:
	if path != "":
		return "p%d" % absi(path.hash())
	return "n%d" % int(Time.get_unix_time_from_system())


func _slot_title() -> String:
	return current_path.get_file() if current_path != "" else "Без названия"


func _slot_index() -> Array:
	var data = JSON.parse_string(FileAccess.get_file_as_string(SLOTS + "/index.json")) if FileAccess.file_exists(SLOTS + "/index.json") else null
	return data if data is Array else []


func _write_slot_index(list: Array) -> void:
	var f := FileAccess.open(SLOTS + "/index.json", FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(list))


## Записывает снимок карты в слот: сама сцена, картинка и строка в списке.
func _save_slot(id: String, json: String, title: String, with_thumb: bool) -> void:
	if id == "" or objects.is_empty():
		return
	DirAccess.make_dir_recursive_absolute(SLOTS)
	var f := FileAccess.open("%s/%s.json" % [SLOTS, id], FileAccess.WRITE)
	if f == null:
		return
	f.store_string(json)
	f.close()
	if with_thumb and Time.get_ticks_msec() - last_thumb > 20000 or not FileAccess.file_exists("%s/%s.png" % [SLOTS, id]):
		last_thumb = Time.get_ticks_msec()
		var image := get_viewport().get_texture().get_image()
		if image and image.get_width() > 0:
			image.resize(256, int(256.0 * image.get_height() / image.get_width()), Image.INTERPOLATE_BILINEAR)
			image.save_png("%s/%s.png" % [SLOTS, id])
	var list := _slot_index().filter(func(row): return row.id != id)
	list.push_front({"id": id, "name": title, "time": Time.get_datetime_string_from_system(false, true), "count": objects.size()})
	while list.size() > MAX_SLOTS:
		var old: Dictionary = list.pop_back()
		DirAccess.remove_absolute("%s/%s.json" % [SLOTS, old.id])
		DirAccess.remove_absolute("%s/%s.png" % [SLOTS, old.id])
	_write_slot_index(list)


## Отдельная версия: не затирается автосохранением, можно вернуться к ней позже.
func _save_version() -> void:
	if objects.is_empty():
		_say("Карта пуста: нечего сохранять")
		return
	var id := "v%d" % int(Time.get_unix_time_from_system())
	var stamp := Time.get_time_string_from_system()
	var keep := current_slot
	current_slot = id
	var json := _scene_json()
	current_slot = keep
	_save_slot(id, json, "%s · версия %s" % [_slot_title(), stamp], true)
	_say("Версия сохранена: %s %s" % [_slot_title(), stamp])


func _show_slots() -> void:
	touches.clear()
	_autosave(true)
	slots_list.clear()
	slot_ids = []
	for row in _slot_index():
		var thumb := "%s/%s.png" % [SLOTS, row.id]
		var icon: Texture2D = null
		if FileAccess.file_exists(thumb):
			var image := Image.load_from_file(thumb)
			if image:
				icon = ImageTexture.create_from_image(image)
		var index := slots_list.add_item("%s   |   %d объектов   |   %s" % [row.name, int(row.count), str(row.time).replace("T", " ")], icon)
		slot_ids.append(row.id)
		slots_list.set_item_metadata(index, row.id)
	if slot_ids.is_empty():
		_say("Сохранённых карт пока нет")
		return
	slots_dialog.popup_centered(Vector2i(700, 560))


func _open_slot() -> void:
	var rows := slots_list.get_selected_items()
	if rows.is_empty():
		return
	var id: String = slots_list.get_item_metadata(rows[0])
	var content := FileAccess.get_file_as_string("%s/%s.json" % [SLOTS, id])
	if content == "" or not _load_scene(content):
		_say("Не удалось открыть сохранённую карту")
		return
	_apply_loaded(content)
	# Версию автосохранение не должно затирать.
	current_slot = id if not id.begins_with("v") else ""
	_say("Открыто: %d объектов" % objects.size())


func _delete_slot() -> void:
	var rows := slots_list.get_selected_items()
	if rows.is_empty():
		return
	var id: String = slots_list.get_item_metadata(rows[0])
	DirAccess.remove_absolute("%s/%s.json" % [SLOTS, id])
	DirAccess.remove_absolute("%s/%s.png" % [SLOTS, id])
	_write_slot_index(_slot_index().filter(func(row): return row.id != id))
	slots_list.remove_item(rows[0])
	if id == current_slot:
		current_slot = ""


func _build_slots_dialog() -> void:
	slots_dialog.title = "Последние карты и версии"
	slots_dialog.ok_button_text = "Открыть"
	slots_dialog.add_button("Удалить", true, "delete")
	slots_dialog.custom_action.connect(func(action): if action == "delete": _delete_slot())
	slots_list.max_columns = 1
	slots_list.icon_mode = ItemList.ICON_MODE_LEFT
	slots_list.fixed_icon_size = Vector2i(160, 90)
	slots_list.custom_minimum_size = Vector2(640, 440)
	slots_list.item_activated.connect(func(_i):
		_open_slot()
		slots_dialog.hide())
	slots_dialog.add_child(slots_list)
	slots_dialog.confirmed.connect(_open_slot)
	ui.add_child(slots_dialog)


func _scene_json() -> String:
	var list: Array = []
	for o in objects:
		var c: Dictionary = o.duplicate()
		c.pos = [o.pos.x, o.pos.y, o.pos.z]
		c.rot = [o.rot.x, o.rot.y, o.rot.z]
		list.append(c)
	return JSON.stringify({"kind": map.kind, "text": map.text, "objects": list,
		"path": current_path, "dirty": dirty, "slot": current_slot,
		"camera": [target.x, target.y, target.z, yaw, pitch, distance]})


func _autosave(force := false) -> void:
	if not autosave_needed:
		return
	# Пишем только когда палец не на экране: запись большой карты заметна.
	if not force and (not touches.is_empty() or flying or Time.get_ticks_msec() - last_input < 2500):
		return
	var tmp := AUTOSAVE + ".tmp"
	if force and current_slot == "":
		current_slot = _slot_for(current_path)
	var json := _scene_json()
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f:
		f.store_string(json)
		f.close()
		DirAccess.rename_absolute(tmp, AUTOSAVE)
		autosave_needed = false
		if force:
			_save_slot(current_slot, json, _slot_title(), true)
			_mirror_backup()


func _load_scene(content: String) -> bool:
	var data = JSON.parse_string(content)
	if not (data is Dictionary) or not data.has("objects"):
		return false
	map = MapIO.new()
	map.kind = data.kind
	map.text = data.text
	if map.kind == "map":
		var parser := MapIO.new()
		parser.load_text(map.text, "map")
		assets.learn(parser.names)
	objects = []
	for c in data.objects:
		c.model = int(c.model)
		c.src = int(c.src)
		c.pos = Vector3(c.pos[0], c.pos[1], c.pos[2])
		c.rot = Vector3(c.rot[0], c.rot[1], c.rot[2])
		objects.append(c)
	return true


func _write(path: String, content: String) -> bool:
	# Перед перезаписью оставляем копию прежнего файла.
	if FileAccess.file_exists(path):
		DirAccess.copy_absolute(path, path + ".bak")
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		_say("Ошибка записи: %s" % error_string(FileAccess.get_open_error()))
		return false
	f.store_string(content)
	_say("Сохранено: " + path)
	return true


func _save() -> void:
	var extension := current_path.get_extension().to_lower()
	if extension == "json":
		_save_scene(current_path)
	elif extension == "pwn" or extension == "map":
		_save_map(current_path, extension)
	else:
		_ask_file(true, ["*.pwn", "*.map", "*.json"], _save_as)


func _save_as(path: String) -> void:
	current_path = path
	if path.get_extension().to_lower() in ["pwn", "map", "json"]:
		_save()
	else:
		current_path = ""
		_say("Имя должно заканчиваться на .pwn, .map или .json")


func _save_scene(path: String) -> void:
	if _write(path, _scene_json()):
		current_path = path
		dirty = false


## Ссылки src относятся к исходному тексту, поэтому он остаётся прежним и после сохранения.
func _save_map(path: String, kind: String) -> void:
	var game: Array = objects.filter(func(o): return o.model >= 0)
	map.dynamic = dynamic
	if not _write(path, map.save_text(game, kind)):
		return
	current_path = path
	if game.size() < objects.size():
		status.text += "\nGLB-объекты в PWN/MAP не записаны: сохраните ещё и сцену."
	else:
		dirty = false


func _write_glb(root: Node3D, path: String) -> int:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	add_child(root)
	var error := doc.append_from_scene(root, state)
	if error == OK:
		if not DirAccess.dir_exists_absolute(path.get_base_dir()):
			error = ERR_FILE_BAD_PATH
		else:
			error = doc.write_to_filesystem(state, path)
	root.queue_free()
	_say("Сохранено: " + path if error == OK else "Ошибка GLB (%s): %s\nФайл: %s" % [error, error_string(error), path])
	return error


## Копирует только меши (без подписей и заглушек) в новый узел.
func _clean_copy(source: Node3D, place: Transform3D) -> Node3D:
	var out := Node3D.new()
	var inverse := source.global_transform.affine_inverse()
	for mi in _meshes_of(source):
		if mi.has_meta("placeholder"):
			continue
		var copy := MeshInstance3D.new()
		copy.mesh = mi.mesh
		copy.transform = place * inverse * mi.global_transform
		out.add_child(copy)
	return out


const COLLISION_NAMES := ["нет", "из COL игры", "из COL, иначе из самой модели"]


func _cycle_collision() -> void:
	collision_mode = (collision_mode + 1) % 3
	_set_config("collision", collision_mode)
	_say("Коллизия в GLB: " + COLLISION_NAMES[collision_mode])


## Узел с суффиксом -col Godot при импорте превращает в статичное тело с коллизией.
func _collision_node(index: int, label: String, local := false) -> MeshInstance3D:
	if collision_mode == 0:
		return null
	var triangles := PackedVector3Array()
	var o: Dictionary = objects[index]
	if o.model >= 0:
		triangles = assets.collision_triangles(o.model)
	if triangles.is_empty() and collision_mode == 2:
		for mi in _meshes_of(nodes[index]):
			if mi.has_meta("placeholder"):
				continue
			var inverse: Transform3D = nodes[index].global_transform.affine_inverse() * mi.global_transform
			for p in mi.mesh.get_faces():
				triangles.append(inverse * p)
	if triangles.is_empty():
		return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = triangles
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.name = "%s_%d-col" % [label, index]
	node.transform = Transform3D.IDENTITY if local else nodes[index].global_transform
	return node


func _export_map(path: String) -> void:
	if exporting:
		return
	exporting = true
	await _before_export("Экспорт карты в GLB: готовлю...")
	await _export_map_now(path)
	exporting = false


## Загружает одну модель в её узлы.
func _load_model_only(model: int) -> void:
	var list: Array = []
	for j in mini(objects.size(), nodes.size()):
		if objects[j].model == model:
			list.append(nodes[j])
	waiting = {model: list}
	pending = [model]
	_load_next_model()
	waiting = {}
	pending = []


## Гарантирует, что у объекта в узле лежит настоящая модель (а не заглушка из-за ленивой подгрузки).
## Возвращает true, если пришлось грузить модель заново (тогда её после записи надо освободить).
func _ensure_model_nodes(group: Array, model: int) -> bool:
	if model < 0:
		return false
	var ready := assets.is_ready(model)
	var need := not ready
	if ready:
		for i in group:
			if _parts_of(nodes[i], Transform3D.IDENTITY).is_empty():
				need = true
				break
	if need:
		_load_model_only(model)
	return not ready


## Освобождает память модели: узлы снова становятся заглушками, текстуры забываются.
func _release_model(model: int) -> void:
	for j in mini(objects.size(), nodes.size()):
		if objects[j].model != model:
			continue
		var holder: Node3D = nodes[j]
		for child in holder.get_children():
			holder.remove_child(child)
			child.queue_free()
		var box := MeshInstance3D.new()
		box.mesh = placeholder_mesh
		box.set_meta("placeholder", true)
		holder.add_child(box)
	assets.release(model)


## Части мешей узла для записи: [{mesh, xf, mats}].
func _parts_of(source: Node3D, place: Transform3D) -> Array:
	var out: Array = []
	var inverse := source.global_transform.affine_inverse()
	for mi in _meshes_of(source):
		if mi.has_meta("placeholder") or mi.mesh == null:
			continue
		var mats: Array = []
		for k in mi.mesh.get_surface_count():
			mats.append(mi.get_active_material(k))
		out.append({"mesh": mi.mesh, "xf": place * inverse * mi.global_transform, "mats": mats})
	return out


## Добавляет объект в писатель GLB; возвращает число добавленных узлов.
func _glb_add(w: GlbStream, index: int, place: Transform3D, with_collision: bool, shared_col: Dictionary, with_missing := false) -> int:
	var count := 0
	var label := _safe_name(_title(objects[index]))
	for part in _parts_of(nodes[index], place):
		for pm in part.mats:
			if pm is BaseMaterial3D:
				if pm.albedo_texture:
					export_tex_ok += 1
				else:
					var tc: String = str(pm.get_meta("code")) if pm.has_meta("code") else "(без кода)"
					if not tc.begins_with("(без текстуры)"):   # у такого материала картинки и не было
						export_no_tex[tc] = export_no_tex.get(tc, 0) + 1
		var key: String = "%d|%s" % [part.mesh.get_instance_id(), w.signature_of(part.mats)]
		var id := w.add_mesh(key, part.mesh, part.mats)
		if id >= 0:
			w.add_node(label, id, part.xf)
			count += 1
	if count == 0 and with_missing:
		# Модель не найдена: вместо пустоты оранжевый куб, чтобы объект остался на месте.
		if missing_material == null:
			missing_material = StandardMaterial3D.new()
			missing_material.albedo_color = Color(1.0, 0.55, 0.1)
		if missing_mesh == null:
			missing_mesh = ArrayMesh.new()
			missing_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, placeholder_mesh.get_mesh_arrays())
		var cube_id := w.add_mesh("missing|cube", missing_mesh, [missing_material])
		if cube_id >= 0:
			w.add_node("missing_" + label, cube_id, place)
			count += 1
	if with_collision and collision_mode != 0:
		var o: Dictionary = objects[index]
		var ckey: String = "col|m%d" % o.model if o.model >= 0 else "col|i%d" % index
		if not shared_col.has(ckey):
			var solid := _collision_node(index, "col", true)
			shared_col[ckey] = -1
			if solid:
				shared_col[ckey] = w.add_mesh(ckey, solid.mesh, [])
				solid.free()
		if shared_col[ckey] >= 0:
			w.add_node("%s_%d-col" % [label, index], shared_col[ckey], place)
	return count


## Карта пишется по моделям, по одной: память не растёт, даже если карта огромная.
## Короткий журнал шагов: если приложение вылетит, по нему видно, на чём.
func _log_step(text: String) -> void:
	for p in ["user://export_log.txt", BACKUP_DIR.get_base_dir().path_join("export_log.txt")]:
		var f := FileAccess.open(p, FileAccess.WRITE)
		if f:
			f.store_string(Time.get_datetime_string_from_system() + "\n" + text + "\n")


const FILE_LIMIT := 1500000000


func _part_path(path: String, number: int, split: bool) -> String:
	return "%s_part%d.glb" % [path.get_basename(), number] if split else path


## Карта пишется по моделям, по одной: память не растёт, даже если карта огромная.
## Если файл выходит больше ~1.5 ГБ, он делится на части (GLB не бывает больше 4 ГБ).
func _export_map_now(path: String) -> void:
	var groups := {}
	for i in nodes.size():
		var m: int = objects[i].model
		if not groups.has(m):
			groups[m] = []
		groups[m].append(i)
	var models: Array = groups.keys()
	models.sort()
	var w := GlbStream.new()
	if not w.begin():
		_say("Не могу создать временный файл экспорта")
		return
	var shared_col := {}
	var missing := 0
	var made := 0
	var done := 0
	var parts: Array = []
	var failed := ""
	for m in models:
		var was_ready: bool = m < 0 or assets.is_ready(m)
		_log_step("Модель %d (%d из %d), готово ранее: %s, файл: %d МБ, кэш текстур: %d МБ" % [m, done + 1, models.size(), was_ready, w.size_bytes() / 1048576, assets.texture_cache_bytes() / 1048576])
		var loaded_here := _ensure_model_nodes(groups[m], m)
		for i in groups[m]:
			var added := _glb_add(w, i, nodes[i].global_transform, true, shared_col, true)
			if added == 0:
				missing += 1
			made += added
		if loaded_here:
			_release_model(m)
		if assets.texture_cache_bytes() > 120000000:
			assets.release_textures()
		done += 1
		if w.size_bytes() > FILE_LIMIT and done < models.size():
			var err := w.finish(_part_path(path, parts.size() + 1, true))
			if err != OK:
				failed += "%s(%d) " % [_part_path(path, parts.size() + 1, true).get_file(), err]
			parts.append(1)
			w = GlbStream.new()
			if not w.begin():
				_say("Не могу создать временный файл экспорта")
				return
			shared_col = {}
		_say("Экспорт: модели %d из %d, записано %d МБ" % [done, models.size(), w.size_bytes() / 1048576])
		await get_tree().process_frame
	_log_step("Запись файла")
	var error := w.finish(_part_path(path, parts.size() + 1, not parts.is_empty()))
	parts.append(1)
	assets.release_textures()
	stream_dirty = true
	_log_step("Готово")
	var note := ""
	if parts.size() > 1:
		note += "\nФайл вышел очень большой, поэтому записано частей: %d (имя_part1.glb ...). В Годоте они встают на свои места вместе." % parts.size()
	if missing > 0:
		note += "\nБез модели (не попали в GLB): %d" % missing
	if failed != "":
		note += "\nОшибки: " + failed
	_say(("Сохранено: %s\nУзлов: %d%s" % [path, made, note]) if error == OK else "Ошибка записи GLB (%s): %s\nФайл: %s" % [error, error_string(error), path])


func _export_picked(path: String) -> void:
	if picked.is_empty():
		_say("Сначала выделите объекты")
		return
	await _before_export("Экспорт выделенного в GLB: готовлю...")
	_load_picked_models()
	var w := GlbStream.new()
	if not w.begin():
		_say("Не могу создать временный файл экспорта")
		return
	var shared_col := {}
	for i in picked:
		_glb_add(w, i, nodes[i].global_transform, false, shared_col, true)
	var error := w.finish(path)
	_say("Сохранено: " + path if error == OK else "Ошибка записи GLB (%s): %s\nФайл: %s" % [error, error_string(error), path])


func _view_all() -> void:
	if nodes.is_empty():
		return
	var all := AABB(nodes[0].position, Vector3.ZERO)
	for n in nodes:
		all = all.expand(n.position)
	target = all.get_center()
	distance = clampf(all.size.length() * 0.8, 40.0, 9000.0)
	_update_camera()


static func _next(list: Array, value: Variant) -> Variant:
	return list[(list.find(value) + 1) % list.size()]


func _cycle_speed() -> void:
	move_speed = _next([0.3, 1.0, 3.0], move_speed)
	_set_config("move_speed", move_speed)
	_say("Скорость перемещения: " + {0.3: "точно", 1.0: "обычно", 3.0: "быстро"}.get(move_speed, "обычно"))


func _cycle_distance() -> void:
	draw_distance = _next([500.0, 1500.0, 4000.0, 10000.0], draw_distance)
	_set_config("draw_distance", draw_distance)
	_update_camera()
	_say("Дальность прорисовки: %d м" % int(draw_distance))


func _cycle_radius() -> void:
	load_radius = _next([120.0, 250.0, 600.0, 100000.0], load_radius)
	_set_config("load_radius", load_radius)
	stream_dirty = true
	_say("Модели грузятся: вся карта (долго)" if load_radius > 10000.0 else "Модели грузятся в радиусе %d м" % int(load_radius))


func _cycle_textures() -> void:
	assets.max_texture = _next([16384, 512, 256], assets.max_texture)
	_set_config("texture_limit", assets.max_texture)
	assets.merge_imports()
	_rebuild(true)
	_say("Текстуры: как в игре" if assets.max_texture > 1024 else "Текстуры уменьшены до %d (экономия памяти)" % assets.max_texture)


func _export_model(path: String) -> void:
	if selected < 0:
		_say("Сначала выберите объект")
		return
	await _before_export("Экспорт модели в GLB: готовлю...")
	_load_picked_models()
	var size: float = objects[selected].get("scale", 1.0)
	var w := GlbStream.new()
	if not w.begin():
		_say("Не могу создать временный файл экспорта")
		return
	_glb_add(w, selected, Transform3D(Basis.from_scale(Vector3.ONE * size), Vector3.ZERO), false, {})
	var error := w.finish(path)
	_say("Сохранено: " + path if error == OK else "Ошибка записи GLB (%s): %s\nФайл: %s" % [error, error_string(error), path])


# ---------- экспорт для Годота ----------

const CHUNK := 500.0
var exporting := false


static func _safe_name(text: String) -> String:
	var out := ""
	for c in text:
		out += c if (c.unicode_at(0) < 128 and (c == "_" or c == "-" or (c >= "0" and c <= "9") or (c >= "a" and c <= "z") or (c >= "A" and c <= "Z"))) else "_"
	return out if out != "" else "obj"


## Папка для проекта Годота: models/*.glb (каждая модель один раз), chunks/*.tscn, map.tscn, objects.json.
var export_subset: Array = []   # индексы объектов для выгрузки одного района; пусто = вся карта


func _export_ids() -> Array:
	if not export_subset.is_empty():
		return export_subset
	return range(objects.size())


func _export_godot(folder: String) -> void:
	if exporting or objects.is_empty():
		export_subset = []
		return
	exporting = true
	await _before_export("Для Годота: готовлю...")
	var project := folder.get_file()
	export_no_tex = {}
	export_tex_ok = 0
	DirAccess.make_dir_recursive_absolute(folder + "/models")
	DirAccess.make_dir_recursive_absolute(folder + "/chunks")
	var files := {}        # ключ вида -> имя файла
	var used_names := {}
	var made := 0
	var no_mesh := 0
	var missing_ids := {}
	var order: Array = []
	for i in _export_ids():
		var o: Dictionary = objects[i]
		var key := _node_key(o)
		if files.has(key):
			continue
		var label := _safe_name(assets.defs[o.model][0] if (o.model >= 0 and assets.defs.has(o.model)) else (o.glb.get_file().get_basename() if o.model < 0 else "model_%d" % o.model))
		# Android не различает большие и маленькие буквы в именах файлов: Road и road это один файл.
		if used_names.has(label.to_lower()):
			used_names[label.to_lower()] += 1
			label += "_v%d" % used_names[label.to_lower()]
		else:
			used_names[label.to_lower()] = 1
		used_names[label.to_lower()] = used_names.get(label.to_lower(), 1)
		files[key] = label
		order.append(i)
	order.sort_custom(func(x, y): return objects[x].model < objects[y].model or (objects[x].model == objects[y].model and x < y))
	var current := -2
	var current_loaded_here := false
	var by_model := {}
	for j in _export_ids():
		var mm: int = objects[j].model
		if not by_model.has(mm):
			by_model[mm] = []
		by_model[mm].append(j)
	var missing_box_done := false
	var lazy_prev: Node3D = null
	for n in order.size():
		var i: int = order[n]
		var model: int = objects[i].model
		if model != current:
			if current >= 0 and current_loaded_here:
				_release_model(current)
				if assets.texture_cache_bytes() > 120000000:
					assets.release_textures()
			current = model
			current_loaded_here = _ensure_model_nodes(by_model[model], model)
		_log_step("Для Годота: объект %d, модель %d (%d из %d)" % [i, model, n + 1, order.size()])
		var w := GlbStream.new()
		var good := w.begin()
		var added := 0
		if lazy_prev != null and is_instance_valid(lazy_prev):
			_lazy_stub(lazy_prev)
			lazy_prev = null
		if nodes[i].has_meta("lazy_o"):
			lazy_prev = nodes[i]
			if _lazy_is_stub(nodes[i]):
				_lazy_fill(nodes[i])
			var used_bytes := 0
			for lzx in glb_lazy.values():
				used_bytes += lzx.cache_bytes
			if used_bytes > lazy_cap:
				for lzx in glb_lazy.values():
					lzx.clear_cache()
		var is_missing := _parts_of(nodes[i], Transform3D.IDENTITY).is_empty()
		if is_missing:
			# Данные модели не нашлись: один общий файл-заглушка (оранжевый куб) на все такие объекты.
			files[_node_key(objects[i])] = "missing_box"
			missing_ids[model] = missing_ids.get(model, 0) + 1
			if missing_box_done:
				continue
			missing_box_done = true
		if good:
			added = _glb_add(w, i, Transform3D.IDENTITY, true, {}, true)
		if not good or added == 0:
			files[_node_key(objects[i])] = ""
			no_mesh += 1
			if good:
				w.finish("user://glb_empty.tmp")
				DirAccess.remove_absolute("user://glb_empty.tmp")
			continue
		var error := w.finish("%s/models/%s.glb" % [folder, files[_node_key(objects[i])]])
		if error == OK:
			made += 1
		_say("Для Годота: модели %d из %d" % [n + 1, order.size()])
		await get_tree().process_frame
	if current >= 0 and current_loaded_here:
		_release_model(current)
	assets.release_textures()
	stream_dirty = true
	# Куски карты и список объектов.
	var chunks := {}
	var list: Array = []
	for i in _export_ids():
		var o: Dictionary = objects[i]
		var label: String = files[_node_key(o)]
		var cx := int(floor(o.pos.x / CHUNK))
		var cy := int(floor(o.pos.y / CHUNK))
		var chunk := "chunk_%d_%d" % [cx, cy]
		var name := ("missing_%d_%d" % [o.model, i]) if label == "missing_box" else ("%s_%d" % [label if label != "" else "empty", i])
		list.append({"index": i, "model": o.model, "name": name, "missing": label.begins_with("missing_"), "file": "models/%s.glb" % label if label != "" else "",
			"pos": [o.pos.x, o.pos.y, o.pos.z], "rot": [o.rot.x, o.rot.y, o.rot.z], "scale": o.get("scale", 1.0), "chunk": chunk})
		if label == "":
			continue
		if not chunks.has(chunk):
			chunks[chunk] = []
		chunks[chunk].append([name, label, var_to_str(nodes[i].global_transform)])
	for chunk in chunks:
		var labels: Array = []
		for row in chunks[chunk]:
			if not labels.has(row[1]):
				labels.append(row[1])
		var text := "[gd_scene load_steps=%d format=3]\n\n" % (labels.size() + 1)
		for k in labels.size():
			text += '[ext_resource type="PackedScene" path="res://%s/models/%s.glb" id="%d"]\n' % [project, labels[k], k + 1]
		text += '\n[node name="%s" type="Node3D"]\n' % chunk
		for row in chunks[chunk]:
			text += '\n[node name="%s" parent="." instance=ExtResource("%d")]\ntransform = %s\n' % [row[0], labels.find(row[1]) + 1, row[2]]
		_write_text("%s/chunks/%s.tscn" % [folder, chunk], text)
	var names: Array = chunks.keys()
	names.sort()
	var map_text := "[gd_scene load_steps=%d format=3]\n\n" % (names.size() + 1)
	for k in names.size():
		map_text += '[ext_resource type="PackedScene" path="res://%s/chunks/%s.tscn" id="%d"]\n' % [project, names[k], k + 1]
	map_text += '\n[node name="Map" type="Node3D"]\n'
	for k in names.size():
		map_text += '\n[node name="%s" parent="." instance=ExtResource("%d")]\n' % [names[k], k + 1]
	_write_text(folder + "/map.tscn", map_text)
	_write_text(folder + "/export_report.txt", _godot_report(names, chunks, missing_ids, made, no_mesh))
	_write_text(folder + "/zones.json", JSON.stringify(_zone_table(), "\t"))
	if export_subset.is_empty():
		_write_text(folder + "/scene.myrza.json", _scene_json())   # чтобы открыть обратно в Myrza Build
	_write_text(folder + "/objects.json", JSON.stringify({"coordinates": "GTA: x, y, z (z вверх), углы в градусах",
		"chunk_size": CHUNK, "objects": list}, "\t"))
	exporting = false
	var lost := 0
	for m in missing_ids:
		lost += missing_ids[m]
	_say("Готово. Моделей: %d, кусков карты: %d, объектов: %d.%s\nПапку %s положите в корень проекта Годота и откройте %s/map.tscn" % [made, names.size(), _export_ids().size(),
		(" Без модели (оранжевые кубы): %d видов. Список в export_report.txt" % missing_ids.size()) if lost > 0 else "", project, project])
	export_subset = []


## Что попало в выгрузку для Годота и чего не хватило (пишется рядом с картой).
func _godot_report(names: Array, chunks: Dictionary, missing_ids: Dictionary, made: int, no_mesh: int) -> String:
	var total_in_chunks := 0
	for c in chunks:
		total_in_chunks += chunks[c].size()
	var t := "Выгрузка для Годота\n"
	t += ("ТОЛЬКО ВЫБРАННЫЙ РАЙОН (не вся карта)\n" if not export_subset.is_empty() else "")
	t += "Объектов на карте: %d, попало в куски: %d, кусков (по %d м): %d\n" % [_export_ids().size(), total_in_chunks, int(CHUNK), names.size()]
	t += "Файлов моделей: %d (в том числе общий оранжевый куб missing_box.glb для объектов без модели)\n" % made
	if no_mesh > 0:
		t += "Не удалось записать моделей: %d\n" % no_mesh
	if missing_ids.is_empty():
		t += "Все модели найдены.\n"
	else:
		t += "\nМодели, данных которых не нашлось (объект стоит оранжевым кубом \"missing_<id>\"):\n"
		var ids: Array = missing_ids.keys()
		ids.sort_custom(func(a, b): return missing_ids[a] > missing_ids[b])
		for m in ids:
			var why := "файл модели не прочитан" if m < 0 else "нет описания .ide" if not assets.defs.has(m) else "нет файла .dff/.txd (описание есть: %s)" % assets.defs[m][0]
			t += "  id %d: %d шт. - %s\n" % [m, missing_ids[m], why]
		t += "\nКак исправить: в приложении «Добавить ГТА СА (основа)» (папка data с .ide и .img/texdb), потом выгрузить заново.\n"
	t += "\nТекстуры: материалов с картинкой %d, без картинки (будут белыми/серыми): %d видов\n" % [export_tex_ok, export_no_tex.size()]
	var codes: Array = export_no_tex.keys()
	codes.sort_custom(func(a, b): return export_no_tex[a] > export_no_tex[b])
	for c in codes.slice(0, 200):
		t += "  %s - %d раз\n" % [c, export_no_tex[c]]
	if not codes.is_empty():
		t += "Белыми текстуры остаются, если картинки нет в файлах (нужны .txd / texdb игры): добавь через «ГТА СА (основа)» и выгрузи заново.\n"
	return t


## Районы карты для Годота: центр и размеры каждой зоны (улицы, интерьеры на высоте).
func _zone_table() -> Array:
	var out: Array = []
	var zones := _zones()
	for k in zones.size():
		var box := _zone_box(zones[k])
		var c := box.get_center()
		out.append({"zone": k + 1, "objects": zones[k].size(), "center": [c.x, c.y, c.z], "size": [box.size.x, box.size.y, box.size.z]})
	return out


func _write_text(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f:
		f.store_string(text)


# ---------- камера ----------

func _update_camera() -> void:
	var rotation_basis := Basis.from_euler(Vector3(pitch, yaw, 0), EULER_ORDER_YXZ)
	camera.transform = Transform3D(rotation_basis, target + rotation_basis.z * distance)
	camera.size = distance * 0.9
	grid.position = Vector3(snappedf(target.x, 100.0), snappedf(target.y, 1.0), snappedf(target.z, 100.0))
	# Дальние объекты не рисуются, но при отдалении дальность растёт.
	camera.far = maxf(draw_distance, distance * 1.6 + 300.0)
	if trace_mode and trace_path.size() > 1 and absf(_trace_width() / maxf(trace_width_used, 0.001) - 1.0) > 0.12:
		_trace_rebuild_view()
	_update_gizmo()
	if marker_set:
		_place_marker_visual()


func _place_marker_visual() -> void:
	var k := maxf(1.0, camera.global_position.distance_to(spawn_pin.get_meta("at")) / 60.0)
	spawn_pin.scale = Vector3.ONE * k
	spawn_pin.position = spawn_pin.get_meta("at") + Vector3(0, 2.5 * k, 0)


func _set_marker(point: Vector3) -> void:
	spawn_pin.set_meta("at", point)
	marker_set = true
	spawn_pin.visible = true
	_place_marker_visual()
	_say("Метка поставлена. Новые объекты появятся здесь.")


func _marker_here() -> void:
	if press_has_point:
		_set_marker(press_point)


func _add_here() -> void:
	_marker_here()
	_open_browser()


func _clear_marker() -> void:
	marker_set = false
	spawn_pin.visible = false
	_say("Метка убрана: объекты появляются в центре экрана")


func _spawn_point() -> Vector3:
	return spawn_pin.get_meta("at") if marker_set else target


func _view(new_yaw: float, new_pitch: float) -> void:
	yaw = new_yaw
	pitch = new_pitch
	_update_camera()


func _toggle_ortho() -> void:
	if camera.projection == Camera3D.PROJECTION_PERSPECTIVE:
		camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	else:
		camera.projection = Camera3D.PROJECTION_PERSPECTIVE
	_update_camera()


func _focus() -> void:
	if selected < 0:
		return
	var node: Node3D = nodes[selected]
	var box := _bounds(node)
	target = node.global_transform * box.get_center()
	distance = clampf(box.size.length() * 2.0, 8.0, 500.0)
	_update_camera()


# ---------- касания ----------

func _build_fly_ui(layer: CanvasLayer) -> void:
	fly_pad.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	fly_pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fly_pad.visible = false
	fly_pad.draw.connect(func():
		var size := fly_pad.size
		var base := stick_origin if stick_index >= 0 else Vector2(size.x * 0.15, size.y * 0.72)
		fly_pad.draw_circle(base, 80, Color(1, 1, 1, 0.12))
		fly_pad.draw_arc(base, 80, 0, TAU, 40, Color(1, 1, 1, 0.5), 3.0)
		fly_pad.draw_circle(base + stick_vec * 70.0, 34, Color(1, 1, 1, 0.45)))
	layer.add_child(fly_pad)
	fly_bar.visible = false
	fly_bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	fly_bar.position.y = 56
	var row := HBoxContainer.new()
	fly_bar.add_child(row)
	var up := _button(row, "▲ Вверх", func(): pass)
	up.button_down.connect(func(): fly_up = 1.0)
	up.button_up.connect(func(): fly_up = 0.0)
	var down := _button(row, "▼ Вниз", func(): pass)
	down.button_down.connect(func(): fly_up = -1.0)
	down.button_up.connect(func(): fly_up = 0.0)
	_button(row, "Медл.", _fly_speed_change.bind(0.5))
	_button(row, "Быстр.", _fly_speed_change.bind(2.0))
	fly_edit_button = _button(row, "Правка: выкл", _toggle_fly_edit)
	_button(row, "Выйти", _toggle_fly)
	layer.add_child(fly_bar)


func _toggle_fly() -> void:
	flying = not flying
	if flying:
		fly_saved_distance = distance
		var pos := camera.global_position
		distance = 0.05
		camera.projection = Camera3D.PROJECTION_PERSPECTIVE
		_update_camera()
		target = pos - Basis.from_euler(Vector3(pitch, yaw, 0), EULER_ORDER_YXZ).z * distance
		_update_camera()
		_deselect_for_fly()
		_say("Полёт: левый палец — идти, правый — смотреть")
	else:
		var basis := Basis.from_euler(Vector3(pitch, yaw, 0), EULER_ORDER_YXZ)
		var pos := target + basis.z * distance
		distance = fly_saved_distance
		target = pos - basis.z * distance
		stick_index = -1
		look_index = -1
		stick_vec = Vector2.ZERO
		_update_camera()
		_say("Обычный режим")
	fly_bar.visible = flying
	fly_pad.visible = flying
	fly_pad.queue_redraw()
	stream_dirty = true


func _deselect_for_fly() -> void:
	touches.clear()
	press_timer.stop()


func _fly_step(delta: float) -> void:
	var basis := Basis.from_euler(Vector3(pitch, yaw, 0), EULER_ORDER_YXZ)
	var move := -basis.z * -stick_vec.y + basis.x * stick_vec.x
	move += Vector3.UP * fly_up
	if move.length() > 0.001:
		target += move * fly_speed * move_speed * delta
		_update_camera()


func _fly_speed_change(factor: float) -> void:
	fly_speed = clampf(fly_speed * factor, 2.0, 2000.0)
	_say("Скорость полёта: %d" % int(fly_speed * move_speed))


## Возвращает true, если касание ушло на управление полётом (иначе его разберёт обычная правка).
func _fly_input(event: InputEvent) -> bool:
	var size := get_viewport().get_visible_rect().size
	if event is InputEventScreenTouch:
		if event.pressed:
			if event.position.x < size.x * 0.4 and event.position.y > size.y * 0.3 and stick_index < 0:
				stick_index = event.index
				stick_origin = event.position
				stick_vec = Vector2.ZERO
				fly_pad.queue_redraw()
				return true
			if not fly_edit and look_index < 0 and event.position.x >= size.x * 0.4:
				look_index = event.index
				look_moved = 0.0
				look_started = Time.get_ticks_msec()
				return true
			return false
		if event.index == stick_index:
			stick_index = -1
			stick_vec = Vector2.ZERO
			fly_pad.queue_redraw()
			return true
		if event.index == look_index:
			look_index = -1
			# Короткое нажатие без сдвига выбирает объект, как в обычном режиме.
			if look_moved < 20.0 and Time.get_ticks_msec() - look_started < 350:
				_tap(event.position)
			return true
		return false
	if event is InputEventScreenDrag:
		if event.index == stick_index:
			stick_vec = ((event.position - stick_origin) / 90.0).limit_length(1.0)
			fly_pad.queue_redraw()
			return true
		if event.index == look_index:
			look_moved += event.relative.length()
			yaw -= event.relative.x * 0.005
			pitch = clampf(pitch - event.relative.y * 0.005, -1.55, 1.55)
			_update_camera()
			return true
	return false


func _toggle_fly_edit() -> void:
	fly_edit = not fly_edit
	fly_edit_button.text = "Правка: ВКЛ" if fly_edit else "Правка: выкл"
	look_index = -1
	_say("Правка в полёте включена: нажмите на объект, потом двигайте его пальцем справа. Взгляд — перетаскиванием по пустому месту." if fly_edit else "Правка выключена: правый палец поворачивает взгляд, короткое нажатие выбирает объект")


func _unhandled_input(event: InputEvent) -> void:
	last_input = Time.get_ticks_msec()
	if flying and (event is InputEventScreenTouch or event is InputEventScreenDrag):
		if _fly_input(event):
			return
	if event is InputEventScreenTouch:
		if event.pressed:
			if touches.is_empty():
				moved = 0.0
				fingers_max = 0
				long_fired = false
				press_timer.start()
				_begin_drag(event.position)
			touches[event.index] = event.position
			fingers_max = maxi(fingers_max, touches.size())
			if fingers_max > 1:
				press_timer.stop()
		elif touches.has(event.index):
			touches.erase(event.index)
			if touches.is_empty():
				press_timer.stop()
				if long_fired:
					return
				if fingers_max == 1 and moved < 24.0:
					_tap(event.position)
	elif event is InputEventScreenDrag and touches.has(event.index):
		moved += event.relative.length()
		if moved >= 24.0:
			press_timer.stop()
		if touches.size() == 1:
			if fingers_max > 1 or drag_kind == "camera":
				yaw -= event.relative.x * 0.006
				pitch = clampf(pitch - event.relative.y * 0.006, -1.55, 1.55)
				_update_camera()
			elif moved >= 24.0:
				_drag(event.position)
		elif touches.size() == 2 and not flying:
			var other := Vector2.ZERO
			for k in touches:
				if k != event.index:
					other = touches[k]
			var before: float = touches[event.index].distance_to(other)
			var after: float = event.position.distance_to(other)
			if after > 1.0:
				distance = clampf(distance * before / after, 2.0, 9000.0)
			# поворот двумя пальцами
			var old_angle: float = (touches[event.index] - other).angle()
			var new_angle: float = (event.position - other).angle()
			yaw += wrapf(new_angle - old_angle, -PI, PI)
			var shift: Vector2 = event.relative * 0.5 * distance * 0.0015
			target += -camera.global_transform.basis.x * shift.x + camera.global_transform.basis.y * shift.y
			_update_camera()
		touches[event.index] = event.position


## Решает, что будет двигать палец. В режимах правки выделенное двигается из любого места экрана.
func _begin_drag(screen: Vector2) -> void:
	drag_kind = "camera"
	drag_saved = false
	drag_origin = screen
	if selected < 0 or tool_mode == Tool.SELECT:
		return
	var center: Vector3 = nodes[selected].position
	drag_axis = _handle_at(screen)
	if drag_axis >= 0:
		drag_kind = "axis"
		drag_screen = camera.unproject_position(center + AXES[drag_axis]) - camera.unproject_position(center)
	else:
		drag_kind = "free"
		drag_axis = 2
	drag_start = objects[selected].duplicate(true)
	drag_starts = _snapshot()


func _handle_at(screen: Vector2) -> int:
	var center := gizmo.position
	if camera.is_position_behind(center):
		return -1
	var a := camera.unproject_position(center)
	var best := -1
	var best_distance := 36.0
	for axis in 3:
		var b := camera.unproject_position(center + AXES[axis] * gizmo.scale.x)
		var d := Geometry2D.get_closest_point_to_segment(screen, a.lerp(b, 0.35), b).distance_to(screen)
		if d < best_distance:
			best_distance = d
			best = axis
	return best


func _drag(screen: Vector2) -> void:
	if selected < 0 or (tool_mode == Tool.SCALE and objects[selected].model >= 0):
		return
	var total := screen - drag_origin
	var pos: Vector3 = drag_start.pos
	var rot: Vector3 = drag_start.rot
	var size: float = drag_start.get("scale", 1.0)
	if drag_kind == "free" and tool_mode == Tool.MOVE:
		var right := camera.global_transform.basis.x
		right.y = 0.0
		right = right.normalized()
		var forward := Vector3.UP.cross(right)
		var delta := _to_gta((right * total.x - forward * total.y) * distance * 0.0016 * move_speed)
		if snap:
			delta = delta.snapped(Vector3.ONE * step)
		pos += delta
	elif tool_mode == Tool.MOVE:
		if drag_screen.length_squared() < 4.0:
			return
		var amount := total.dot(drag_screen) / drag_screen.length_squared()
		pos[drag_axis] += snappedf(amount, step) if snap else amount
	elif tool_mode == Tool.ROTATE:
		var degrees := total.x * 0.5
		if snap:
			degrees = snappedf(degrees, {0.1: 1.0, 1.0: 15.0, 10.0: 90.0}[step])
		rot[drag_axis] = wrapf(rot[drag_axis] + degrees, -180.0, 180.0)
	else:
		size = maxf(0.01, size * (1.0 + total.x * 0.005))
	if not drag_saved:
		_remember()
		drag_saved = true
	if tool_mode == Tool.SCALE:
		var factor := size / float(drag_start.get("scale", 1.0))
		for i in drag_starts:
			if objects[i].model < 0:
				objects[i]["scale"] = float(drag_starts[i].get("scale", 1.0)) * factor
	else:
		var turn := wrapf(rot[drag_axis] - drag_start.rot[drag_axis], -180.0, 180.0) if tool_mode == Tool.ROTATE else 0.0
		var axis := drag_axis if tool_mode == Tool.ROTATE else -1
		_transform_picked(drag_starts, pos - drag_start.pos, axis, turn)
	_moved_picked()


## Расстояние до объекта под пальцем или -1.
func _hit(index: int, screen: Vector2) -> float:
	var origin := camera.project_ray_origin(screen)
	var direction := camera.project_ray_normal(screen)
	var node: Node3D = nodes[index]
	if not node.visible:
		return -1.0
	var inverse := node.global_transform.affine_inverse()
	var hit = _bounds(node).grow(0.05).intersects_ray(inverse * origin, inverse.basis * direction)
	if hit == null:
		return -1.0
	# Коробка только отсеивает: касание должно попасть в саму модель.
	var best := -1.0
	for mi in _meshes_of(node):
		var tri = mi.mesh.get_meta("tri") if mi.mesh.has_meta("tri") else null
		if tri == null:
			tri = mi.mesh.generate_triangle_mesh()
			mi.mesh.set_meta("tri", tri)
		if tri == null:
			continue
		var local: Transform3D = mi.global_transform.affine_inverse()
		var found: Dictionary = tri.intersect_ray(local * origin, (local.basis * direction).normalized())
		if found.is_empty():
			continue
		var world: Vector3 = mi.global_transform * found.position
		var d := origin.distance_to(world)
		if best < 0.0 or d < best:
			best = d
	return best


func _object_at(screen: Vector2) -> int:
	var best := -1
	var best_distance := INF
	for i in nodes.size():
		var d := _hit(i, screen)
		if d >= 0.0 and d < best_distance:
			best_distance = d
			best = i
	if best >= 0:
		return best
	# Палец не попал точно: берём ближайший небольшой объект в радиусе ~40 px.
	var near := 40.0
	for i in nodes.size():
		var node: Node3D = nodes[i]
		if not node.visible or _bounds(node).size.length() > 60.0:
			continue
		var centre := node.global_transform * _bounds(node).get_center()
		if camera.is_position_behind(centre):
			continue
		var d := camera.unproject_position(centre).distance_to(screen)
		if d < near:
			near = d
			best = i
	return best


func _tap(screen: Vector2) -> void:
	var now := Time.get_ticks_msec()
	var double := now - last_tap < 350 and screen.distance_to(last_tap_pos) < 30.0
	last_tap = now
	last_tap_pos = screen
	if trace_mode:
		_trace_tap(screen)
		return
	if ruler_mode:
		_ruler_add(screen)
		return
	if road_mode:
		_road_add(screen)
		return
	if part_mode:
		_part_tap(screen)
		return
	var index := _object_at(screen)
	if eyedrop:
		eyedrop = false
		if index < 0:
			_say("Пипетка: мимо объекта, отменено")
			return
		var found: String = _surface_pick(index, screen)[1]
		if found == "":
			found = _dominant_texture(index)
		if found == "":
			_say("У этого объекта нет текстуры из игры")
			return
		if found.ends_with("|?"):
			_say("Эта текстура не читается из файлов игры (серый цвет). Возьмите другую или выберите из списка.")
			return
		if eyedrop_part:
			eyedrop_part = false
			_start_paint({"g": found})
		else:
			_set_game_texture(found)
		return
	if paint_mode:
		_paint_at(index, screen)
		return
	if multi:
		_toggle(index)
		return
	if part_pick and index >= 0 and not double:
		_part_quick(index, screen)
		return
	_select(index)
	if double:
		_focus()


## Долгое нажатие: по объекту - добавить в выделение, по пустому месту - меню.
func _on_long_press() -> void:
	if touches.size() != 1 or fingers_max != 1 or moved >= 24.0:
		return
	long_fired = true
	drag_kind = "camera"
	var screen: Vector2 = touches.values()[0]
	Input.vibrate_handheld(40)
	var index := _object_at(screen)
	if index >= 0:
		_toggle(index)
		return
	touches.clear()
	press_has_point = false
	var origin := camera.project_ray_origin(screen)
	var direction := camera.project_ray_normal(screen)
	var point = Plane(Vector3.UP, target.y).intersects_ray(origin, direction)
	if point == null:
		point = Plane(Vector3.UP, 0.0).intersects_ray(origin, direction)
	if point != null and origin.distance_to(point) < maxf(distance * 6.0, 3000.0):
		press_point = point
		press_has_point = true
	context.popup(Rect2i(Vector2i(screen), Vector2i.ZERO))


# ---------- дороги ----------

var road_mode := false
var road: Dictionary = {}
var road_src := -1
var road_preview := MeshInstance3D.new()
var road_bar := PanelContainer.new()


func _build_road_ui(layer: CanvasLayer) -> void:
	road_bar.visible = false
	road_bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	road_bar.position.y = 56
	var row := HBoxContainer.new()
	road_bar.add_child(row)
	_button(row, "Построить", _road_build)
	_button(row, "Назад", _road_undo_point)
	_button(row, "Отмена", _road_cancel)
	road_tex_button = _button(row, "Текстура: от начала", _road_toggle_tex)
	layer.add_child(road_bar)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(1.0, 0.45, 0.0)
	m.no_depth_test = true
	road_preview.material_override = m
	road_preview.mesh = ImmediateMesh.new()
	add_child(road_preview)


var road_template: Array = []
var road_tex_button: Button


func _road_toggle_tex() -> void:
	if not road.has("tend"):
		_say("Текстуру можно взять от конца, если последней точкой нажать на конец другой дороги")
		return
	road["tex_end"] = not road.get("tex_end", false)
	road_tex_button.text = "Текстура: от конца" if road.tex_end else "Текстура: от начала"
	_say("Текстура и профиль дороги будут взяты " + ("от дороги, к которой стыкуемся" if road.tex_end else "от дороги, с которой начали"))


## Обрезает части модели до полосы lo..hi вдоль оси axis (вершины переводятся в координаты объекта).
static func _clip_parts(parts: Array, axis: int, lo: float, hi: float) -> Array:
	var out: Array = []
	for part in parts:
		var arrays: Array = part.arrays
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var uvs = arrays[Mesh.ARRAY_TEX_UV]
		var cols = arrays[Mesh.ARRAY_COLOR]
		var idx = arrays[Mesh.ARRAY_INDEX]
		var has_uv: bool = uvs is PackedVector2Array and uvs.size() == verts.size()
		var has_col: bool = cols is PackedColorArray and cols.size() == verts.size()
		var indexed: bool = idx is PackedInt32Array and idx.size() > 0
		var count: int = idx.size() if indexed else verts.size()
		var xf: Transform3D = part.xf
		var vs := PackedVector3Array()
		var us := PackedVector2Array()
		var cs := PackedColorArray()
		var t := 0
		while t + 2 < count:
			var poly: Array = []
			var low: float = INF
			var high: float = -INF
			for k in 3:
				var vi: int = idx[t + k] if indexed else t + k
				var p: Vector3 = xf * verts[vi]
				low = minf(low, p[axis])
				high = maxf(high, p[axis])
				poly.append([p, uvs[vi] if has_uv else Vector2.ZERO, cols[vi] if has_col else Color.WHITE])
			t += 3
			if high < lo or low > hi:
				continue
			if low < lo:
				poly = _clip_poly(poly, axis, lo, true)
			if high > hi:
				poly = _clip_poly(poly, axis, hi, false)
			for k in range(1, poly.size() - 1):
				for q in [poly[0], poly[k], poly[k + 1]]:
					vs.append(q[0])
					us.append(q[1])
					cs.append(q[2])
		if vs.is_empty():
			continue
		var a := []
		a.resize(Mesh.ARRAY_MAX)
		a[Mesh.ARRAY_VERTEX] = vs
		a[Mesh.ARRAY_TEX_UV] = us
		a[Mesh.ARRAY_COLOR] = cs
		out.append({"arrays": a, "mat": part.mat, "xf": Transform3D.IDENTITY})
	return out


static func _clip_poly(poly: Array, axis: int, value: float, keep_above: bool) -> Array:
	var out: Array = []
	var sign := 1.0 if keep_above else -1.0
	for i in poly.size():
		var a: Array = poly[i]
		var b: Array = poly[(i + 1) % poly.size()]
		var da: float = (a[0][axis] - value) * sign
		var db: float = (b[0][axis] - value) * sign
		if da >= 0.0:
			out.append(a)
		if (da >= 0.0) != (db >= 0.0):
			var f := da / (da - db)
			out.append([a[0].lerp(b[0], f), a[1].lerp(b[1], f), a[2].lerp(b[2], f)])
	return out


static func _mat_key(m: Material) -> String:
	if m == null:
		return ""
	if m.has_meta("code"):
		return m.get_meta("code")
	return m.resource_name


## Части модели, у которых текстура из списка keep (пустой список: все части).
func _kept_parts(node: Node, keep: Array) -> Array:
	var all: Array = []
	for c in node.get_children():
		_template_collect(c, Transform3D.IDENTITY, all)
	if keep.is_empty():
		return all
	return all.filter(func(p): return keep.has(_mat_key(p.mat)))


## Точки, на которые реально ссылаются треугольники части (вершины могут быть общими для всей модели).
static func _used_points(part: Dictionary) -> PackedVector3Array:
	var verts: PackedVector3Array = part.arrays[Mesh.ARRAY_VERTEX]
	var idx = part.arrays[Mesh.ARRAY_INDEX]
	var out := PackedVector3Array()
	if idx is PackedInt32Array and idx.size() > 0:
		var seen := {}
		for i in idx:
			if not seen.has(i):
				seen[i] = true
				out.append(part.xf * verts[i])
	else:
		for v in verts:
			out.append(part.xf * v)
	return out


static func _parts_bounds(parts: Array) -> AABB:
	var box := AABB()
	var first := true
	for p in parts:
		for w in _used_points(p):
			if first:
				box = AABB(w, Vector3.ZERO)
				first = false
			else:
				box = box.expand(w)
	return box


var road_keep: Array = []
var road_pick_dialog := ConfirmationDialog.new()
var road_pick_list := ItemList.new()
var road_pick_codes: Array = []


func _build_road_pick() -> void:
	road_pick_dialog.title = "Что взять для дороги"
	road_pick_dialog.ok_button_text = "Дальше"
	var column := VBoxContainer.new()
	road_pick_dialog.add_child(column)
	var hint := Label.new()
	hint.text = "В этом объекте несколько текстур (дорога, земля, бордюр). Отметьте только то, что нужно тянуть. Земля не отмечается."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.custom_minimum_size = Vector2(560, 0)
	column.add_child(hint)
	road_pick_list.select_mode = ItemList.SELECT_MULTI
	road_pick_list.custom_minimum_size = Vector2(560, 320)
	road_pick_list.fixed_icon_size = Vector2i(64, 64)
	road_pick_list.max_columns = 1
	column.add_child(road_pick_list)
	road_pick_dialog.confirmed.connect(_road_pick_done)
	ui.add_child(road_pick_dialog)


func _road_pick_done() -> void:
	road_keep = []
	for i in road_pick_list.get_selected_items():
		road_keep.append(road_pick_codes[i])
	if road_keep.is_empty():
		_say("Ничего не отмечено, дорога отменена")
		return
	_road_begin_go()


func _road_begin() -> void:
	if trace_mode:
		_toggle_trace()
	if selected < 0:
		_say("Выберите кусок дороги, от которого продолжать")
		return
	road_keep = []
	var o: Dictionary = objects[selected]
	if not o.has("road"):
		var count := {}
		for p in _kept_parts(nodes[selected], []):
			var key := _mat_key(p.mat)
			var verts: PackedVector3Array = p.arrays[Mesh.ARRAY_VERTEX]
			count[key] = count.get(key, 0) + verts.size()
		if count.size() > 1:
			var keys: Array = count.keys()
			keys.sort_custom(func(a, b): return count[a] > count[b])
			road_pick_codes = keys
			road_pick_list.clear()
			for key in keys:
				var found: Array = assets.find_by_code(key)
				var row := road_pick_list.add_item("%s   (%d вершин)" % [key.replace("|", " · "), count[key]], found[0] if not found.is_empty() else null)
				var low: String = str(key).to_lower()
				for word in ["road", "asf", "asph", "polos", "higway", "highway", "doroga", "дорог"]:
					if low.contains(word):
						road_pick_list.select(row, false)
						break
			if road_pick_list.get_selected_items().is_empty():
				road_pick_list.select(0, false)
			touches.clear()
			road_pick_dialog.popup_centered(Vector2i(640, 520))
			return
	_road_begin_go()


func _road_begin_go() -> void:
	var o: Dictionary = objects[selected]
	road_src = selected
	if o.has("road"):
		if not o.road.has("tpl") or o.road.tpl == "":
			_say("Эта дорога построена старым способом. Продолжите от куска дороги из игры.")
			return
		road = o.road.duplicate(true)
	else:
		road = {"pending": true, "pts": [], "t0": [1.0, 0.0, 0.0], "w": 8.0, "tpl": ""}
	road_mode = true
	road_sampler = {}
	if road_tex_button:
		road_tex_button.text = "Текстура: от начала"
	road_bar.visible = true
	_road_preview()
	if road.get("pending", false):
		_say("Дорога: 1) нажмите на дорогу там, где она кончается; 2) нажмите на землю в сторону, куда продолжать (дальше можно ещё точки); 3) «Построить»")
	else:
		_say("Дорога: нажимайте на землю там, куда она должна идти, потом «Построить»")


func _road_cancel() -> void:
	road_mode = false
	road_bar.visible = false
	road_preview.mesh.clear_surfaces()
	_say("Дорога отменена")


func _road_undo_point() -> void:
	if road.get("pending", false):
		if not road.pts.is_empty():
			road.pts.pop_back()
			road.erase("tend")
			road.erase("wb")
			_road_preview()
	elif road.pts.size() > 1 and not (objects[road_src].has("road") and road.pts.size() <= objects[road_src].road.pts.size()):
		road.pts.pop_back()
		_road_preview()


func _surface_point(screen: Vector2) -> Variant:
	var origin := camera.project_ray_origin(screen)
	var direction := camera.project_ray_normal(screen)
	var best := -1.0
	for i in nodes.size():
		var d := _hit(i, screen)
		if d >= 0.0 and (best < 0.0 or d < best):
			best = d
	if best >= 0.0:
		return origin + direction * best
	var level: float = road.pts.back()[1] if not road.pts.is_empty() else 0.0
	return Plane(Vector3.UP, level).intersects_ray(origin, direction)


func _road_add(screen: Vector2) -> void:
	var point = _surface_point(screen)
	if point == null:
		_say("Мимо земли")
		return
	_road_add_point(point, _object_at(screen))


func _road_add_point(point: Vector3, hit_index := -1) -> void:
	# Конец пути на конце другой дороги: стыкуемся с ней по направлению, ширине и высоте.
	if road.get("pending", false) and road.pts.size() >= 2 and hit_index >= 0 and hit_index != road_src and not objects[hit_index].has("road"):
		var tdet := _road_detect(hit_index, point)
		if not tdet.is_empty() and tdet.sure and Vector2(tdet.a.x - point.x, tdet.a.z - point.z).length() < 25.0:
			road.pts.append([tdet.a.x, tdet.a.y, tdet.a.z])
			road["tend"] = [-tdet.f.x, 0.0, -tdet.f.z]
			road["wb"] = tdet.width
			road["tgt"] = hit_index
			road["tgt_mat"] = tdet.mat
			_say("Конец соединён с дорогой: направление, ширина и высота совпадут. Нажмите «Построить».")
			_road_preview()
			return
	road.pts.append([point.x, point.y, point.z])
	if road.get("pending", false) and road.pts.size() == 1:
		# Направление и конец дороги берём у самой дороги, а не гадаем по второму нажатию.
		road.erase("det_axis")
		road.erase("det_sure")
		var det := _road_detect(road_src, point)
		if not det.is_empty():
			road.pts[0] = [det.a.x, det.a.y, det.a.z]
			road.t0 = [det.f.x, 0.0, det.f.z]
			road["det_axis"] = [det.f.x, det.f.z]
			road["det_sure"] = det.sure
			road["wa"] = det.width
			road["tap_mat"] = det.mat
			_say("Дорога: направление и конец взяты у самой дороги. Теперь нажимайте на землю, куда вести (можно несколько точек), потом «Построить»." if det.sure else "Дорога: направление найдено. Нажмите на землю в сторону продолжения.")
	elif road.get("pending", false) and road.pts.size() == 2:
		var dir: Vector3 = Vector3(point.x - road.pts[0][0], 0.0, point.z - road.pts[0][2])
		if dir.length() < 0.5:
			road.pts.pop_back()
			_say("Вторая точка слишком близко к первой")
			return
		dir = dir.normalized()
		if road.has("det_axis"):
			var ax := Vector3(road.det_axis[0], 0.0, road.det_axis[1])
			if not road.get("det_sure", false):
				dir = ax if ax.dot(dir) >= 0.0 else -ax
			else:
				dir = ax
		road.t0 = [dir.x, 0.0, dir.z]
	_road_preview()


## По куску дороги возле нажатия находит направление, конец и «правильную» точку A.
## sure = конец дороги найден и направление известно однозначно.
func _road_detect(index: int, tap: Vector3) -> Dictionary:
	if index < 0 or index >= nodes.size() or objects[index].has("road"):
		return {}
	var node: Node3D = nodes[index]
	var pts := PackedVector3Array()
	var tap_mat := _road_material_at(index, tap)
	var kept := _road_parts_of(node, tap_mat)
	var found := false
	for attempt in 2:
		for p in kept:
			var xf: Transform3D = node.global_transform * p.xf
			for w in _used_points({"arrays": p.arrays, "xf": xf}):
				if Vector2(w.x - tap.x, w.z - tap.z).length() < 30.0:
					pts.append(w)
		if pts.size() >= 8:
			found = true
			break
		# Материал под нажатием дал слишком мало точек: берём все отмеченные материалы.
		kept = _road_parts_of(node)
		tap_mat = ""
		pts = PackedVector3Array()
	if not found:
		return {}
	var stride := maxi(1, pts.size() / 4000)
	var c := Vector2.ZERO
	var n := 0
	for k in range(0, pts.size(), stride):
		c += Vector2(pts[k].x, pts[k].z)
		n += 1
	c /= n
	var sxx := 0.0
	var sxy := 0.0
	var syy := 0.0
	for k in range(0, pts.size(), stride):
		var d := Vector2(pts[k].x, pts[k].z) - c
		sxx += d.x * d.x
		sxy += d.x * d.y
		syy += d.y * d.y
	var ang := 0.5 * atan2(2.0 * sxy, sxx - syy)
	var axis := Vector2(cos(ang), sin(ang))
	var tap2 := Vector2(tap.x, tap.z)
	var toward := (tap2 - c).dot(axis)
	var sure := absf(toward) > 2.0
	if toward < 0.0:
		axis = -axis
	# Уточнение для кривой: центр дороги по участкам позади нажатия.
	var side := Vector2(-axis.y, axis.x)
	var bins := {}
	for k in range(0, pts.size(), stride):
		var d := Vector2(pts[k].x, pts[k].z) - tap2
		var sa := d.dot(axis)
		if sa < -20.0 or sa > 6.0:
			continue
		var b := floori(sa / 3.0)
		if not bins.has(b):
			bins[b] = [0, 0.0, 0.0]
		bins[b][0] += 1
		bins[b][1] += sa
		bins[b][2] += d.dot(side)
	var sx := 0.0
	var sy := 0.0
	var sxx2 := 0.0
	var sxy2 := 0.0
	var m := 0
	for b in bins:
		var row: Array = bins[b]
		if row[0] < 3:
			continue
		var x: float = row[1] / row[0]
		var y: float = row[2] / row[0]
		sx += x
		sy += y
		sxx2 += x * x
		sxy2 += x * y
		m += 1
	var offset := 0.0
	if m >= 3:
		var den := m * sxx2 - sx * sx
		if absf(den) > 0.001:
			var slope := (m * sxy2 - sx * sy) / den
			offset = (sy - slope * sx) / m
			slope = clampf(slope, -1.0, 1.0)
			axis = (axis + side * slope).normalized()
			side = Vector2(-axis.y, axis.x)
	# Конец дороги: самая дальняя точка вперёд вдоль оси в полосе вокруг центра.
	var a := tap
	if sure:
		var end_s := 0.0
		for k in range(0, pts.size(), stride):
			var d := Vector2(pts[k].x, pts[k].z) - tap2
			if absf(d.dot(side) - offset) < 6.0:
				end_s = maxf(end_s, d.dot(axis))
		if end_s > 0.3 and end_s < 30.0:
			a = Vector3(tap.x + axis.x * end_s, tap.y, tap.z + axis.y * end_s)
	# Ширина по участкам в метр длиной, от самого конца назад. У заплаток конец заострён:
	# стыкуемся там, где дорога уже полной ширины (чуть назад от кончика), и берём полную ширину.
	var end_here := (a.x - tap.x) * axis.x + (a.z - tap.z) * axis.y if sure else 0.0
	var wins: Array = []
	for sb in range(0, 17):
		var w_lo := INF
		var w_hi := -INF
		for k in range(0, pts.size(), stride):
			var d := Vector2(pts[k].x, pts[k].z) - tap2
			var sa := d.dot(axis)
			if sa <= end_here - sb + 0.001 and sa > end_here - sb - 1.5 and absf(d.dot(side) - offset) < 9.0:
				w_lo = minf(w_lo, d.dot(side))
				w_hi = maxf(w_hi, d.dot(side))
		wins.append((w_hi - w_lo) if w_hi > w_lo else 0.0)
	var far: Array = []
	for sb in range(4, 17):
		if wins[sb] > 1.0:
			far.append(wins[sb])
	far.sort()
	var width := 0.0
	var back := 0.0
	if far.size() >= 3:
		width = far[far.size() / 2]
		if sure:
			for sb in range(0, 17):
				if wins[sb] >= 0.9 * width:
					back = float(sb)
					break
	elif wins[0] > 0.0:
		width = wins[0]
	if back > 0.5:
		a = Vector3(a.x - axis.x * back, a.y, a.z - axis.y * back)
	var gy := _ground_at(a.x, a.z, tap.y + 3.0, {})
	if gy > -INF:
		a.y = gy
	return {"f": Vector3(axis.x, 0.0, axis.y), "a": a, "sure": sure, "width": width, "mat": tap_mat}


static func _road_points(r: Dictionary) -> Array:
	var out: Array = []
	for p in r.pts:
		out.append(Vector3(p[0], p[1], p[2]))
	return out


## Плавная линия через точки: [[положение, направление], ...] с шагом около 2 м.
static func _road_samples(r: Dictionary) -> Array:
	var pts := _road_points(r)
	if pts.size() < 2:
		return []
	var curve := Curve3D.new()
	var start := Vector3(r.t0[0], r.t0[1], r.t0[2]).normalized()
	for i in pts.size():
		var tangent := start
		if i == pts.size() - 1:
			tangent = (pts[i] - pts[i - 1]).normalized()
			if r.has("tend"):
				tangent = Vector3(r.tend[0], r.tend[1], r.tend[2]).normalized()
		elif i > 0:
			tangent = (pts[i + 1] - pts[i - 1]).normalized()
		var length_in: float = pts[i].distance_to(pts[i - 1]) / 3.0 if i > 0 else 0.0
		var length_out: float = pts[i].distance_to(pts[i + 1]) / 3.0 if i < pts.size() - 1 else 0.0
		curve.add_point(pts[i], -tangent * length_in, tangent * length_out)
	var line := curve.tessellate_even_length(6, 1.0)
	var out: Array = []
	for k in line.size():
		var a := line[maxi(k - 1, 0)]
		var b := line[mini(k + 1, line.size() - 1)]
		var t := b - a
		t.y = 0.0
		if t.length() < 0.0001:
			t = start
		out.append([line[k], t.normalized()])
	return out


var road_filled_note := false
var road_report_head := ""
var road_miss := 0
var road_loaded := 0
var road_last_report := "Дорог ещё не строили"
var road_report_dialog := AcceptDialog.new()
var road_sampler: Dictionary = {}
var road_sampler_box := Rect2()


## Линия дороги, посаженная на землю: высота каждые ~2 м берётся из рельефа, а не из нескольких нажатых точек.
func _road_samples_ground() -> Array:
	var samples := _road_samples(road)
	if samples.size() < 2:
		return samples
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for sm in samples:
		lo = Vector2(minf(lo.x, sm[0].x), minf(lo.y, sm[0].z))
		hi = Vector2(maxf(hi.x, sm[0].x), maxf(hi.y, sm[0].z))
	lo -= Vector2(6, 6)
	hi += Vector2(6, 6)
	var skip := road_src if (road_src >= 0 and road_src < objects.size() and objects[road_src].has("road")) else -1
	var want := Rect2(lo, hi - lo)
	if road_sampler.is_empty() or not road_sampler_box.encloses(want):
		var pad := Vector2(40, 40)
		road_loaded = _ensure_models_in_rect(lo - pad, hi + pad)
		road_sampler_box = Rect2(lo - pad, hi - lo + pad * 2.0)
		road_sampler = _trace_sampler2(road_sampler_box.position, road_sampler_box.end, skip, 0.0)
	var ys: Array = []
	road_miss = 0
	var prev: float = samples[0][0].y
	var prev2 := prev
	for k in samples.size():
		var p: Vector3 = samples[k][0]
		if k == 0:
			ys.append(prev)
			continue
		# На подъёме земля впереди выше: ищем от предсказанной высоты (по тренду), а не от предыдущей.
		var pred: float = prev + clampf(prev - prev2, -3.0, 3.0)
		var h: float = _trace_h2(road_sampler, p.x, p.z, pred + 2.5, 0, true)
		if is_nan(h):
			h = _trace_h2(road_sampler, p.x, p.z, pred + 9.0, 0, true)
		if is_nan(h):
			h = prev
			road_miss += 1
		ys.append(h)
		prev2 = prev
		prev = h
	if road.has("tend"):
		ys[ys.size() - 1] = (road.pts[road.pts.size() - 1][1] as float)
	# Выбросы (столб, дерево, крыша рядом) убираем медианой по 5 точкам, потом сглаживаем.
	var med := ys.duplicate()
	for k in range(1, ys.size() - 1):
		var win: Array = []
		for j in range(maxi(0, k - 2), mini(ys.size(), k + 3)):
			win.append(ys[j])
		win.sort()
		med[k] = win[win.size() / 2]
	ys = med
	for pass_index in 2:
		var copy := ys.duplicate()
		for k in range(1, ys.size() - 1):
			ys[k] = (copy[k - 1] + copy[k] * 2.0 + copy[k + 1]) * 0.25
	if road.has("tend"):
		# Высота конца = высота дороги, к которой стыкуемся; поправка плавно уходит за ~14 м.
		var target_y: float = road.pts[road.pts.size() - 1][1]
		var delta: float = target_y - ys[ys.size() - 1]
		var run := 0.0
		for k in range(ys.size() - 1, -1, -1):
			if k < ys.size() - 1:
				run += (samples[k][0] as Vector3).distance_to(samples[k + 1][0])
			var wgt := 1.0 - clampf(run / 14.0, 0.0, 1.0)
			ys[k] += delta * wgt * wgt * (3.0 - 2.0 * wgt)
	for k in samples.size():
		samples[k][0].y = ys[k]
	# Поперечный наклон: дорога ложится на землю не только вдоль, но и поперёк (виражи, склон).
	var half := maxf(float(road.get("w", 8.0)) * 0.5 - 0.4, 1.0)
	var bank: Array = []
	for k in samples.size():
		var p: Vector3 = samples[k][0]
		var right: Vector3 = (samples[k][1] as Vector3).cross(Vector3.UP).normalized()
		var hl: float = _trace_h2(road_sampler, p.x - right.x * half, p.z - right.z * half, p.y + 1.2, 0, true)
		var hr: float = _trace_h2(road_sampler, p.x + right.x * half, p.z + right.z * half, p.y + 1.2, 0, true)
		if is_nan(hl) or is_nan(hr) or absf(hl - p.y) > 1.5 or absf(hr - p.y) > 1.5:
			bank.append(NAN)
		else:
			bank.append((hr - hl) / (2.0 * half))
	for k in bank.size():
		if is_nan(bank[k]):
			bank[k] = bank[k - 1] if k > 0 and not is_nan(bank[k - 1]) else 0.0
	for pass_index in 4:
		var copy := bank.duplicate()
		for k in range(1, bank.size() - 1):
			bank[k] = (copy[k - 1] + copy[k] * 2.0 + copy[k + 1]) * 0.25
	for k in samples.size():
		samples[k].append(clampf(bank[k], -0.2, 0.2))
	return samples


func _road_preview() -> void:
	var im: ImmediateMesh = road_preview.mesh
	im.clear_surfaces()
	var samples := _road_samples_ground()
	var pts := _road_points(road)
	if pts.is_empty():
		return
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	var lift := Vector3(0, 0.3, 0)
	for k in range(1, samples.size()):
		im.surface_add_vertex(samples[k - 1][0] + lift)
		im.surface_add_vertex(samples[k][0] + lift)
	for p in pts:
		im.surface_add_vertex(p + lift)
		im.surface_add_vertex(p + lift + Vector3(0, 6, 0))
	if samples.is_empty() and pts.size() > 0:
		im.surface_add_vertex(pts[0])
		im.surface_add_vertex(pts[0] + Vector3(0, 6, 0))
	im.surface_end()


## Части модели дороги: [{arrays, mat, xf}]. Корень считается неподвижным.
static func _template_collect(node: Node, xf: Transform3D, out: Array) -> void:
	if node is MeshInstance3D and node.mesh and not node.has_meta("placeholder"):
		var t: Transform3D = xf * node.transform
		for s in node.mesh.get_surface_count():
			out.append({"arrays": node.mesh.surface_get_arrays(s), "mat": node.mesh.surface_get_material(s), "xf": t})
	var next: Transform3D = xf * node.transform if node is Node3D else xf
	for c in node.get_children():
		_template_collect(c, next, out)


## Режет треугольники так, чтобы ни одно ребро не было длиннее max_edge: иначе поворот получится ломаным.
static func _split_surface(part: Dictionary, max_edge: float) -> Array:
	var arrays: Array = part.arrays
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uvs = arrays[Mesh.ARRAY_TEX_UV]
	var cols = arrays[Mesh.ARRAY_COLOR]
	var idx = arrays[Mesh.ARRAY_INDEX]
	var has_uv: bool = uvs is PackedVector2Array and uvs.size() == verts.size()
	var has_col: bool = cols is PackedColorArray and cols.size() == verts.size()
	var indexed: bool = idx is PackedInt32Array and idx.size() > 0
	var count: int = idx.size() if indexed else verts.size()
	var xf: Transform3D = part.xf
	var out: Array = []
	var t := 0
	while t + 2 < count:
		var tri: Array = []
		for k in 3:
			var vi: int = idx[t + k] if indexed else t + k
			tri.append([xf * verts[vi], uvs[vi] if has_uv else Vector2.ZERO, cols[vi] if has_col else Color.WHITE])
		t += 3
		var stack: Array = [tri]
		while not stack.is_empty():
			var cur: Array = stack.pop_back()
			var longest := 0.0
			var edge := 0
			for e in 3:
				var el: float = cur[e][0].distance_to(cur[(e + 1) % 3][0])
				if el > longest:
					longest = el
					edge = e
			if longest <= max_edge or out.size() > 60000:
				out.append(cur)
				continue
			var a: Array = cur[edge]
			var b: Array = cur[(edge + 1) % 3]
			var o: Array = cur[(edge + 2) % 3]
			var m := [a[0].lerp(b[0], 0.5), a[1].lerp(b[1], 0.5), a[2].lerp(b[2], 0.5)]
			stack.append([a, m, o])
			stack.append([m, b, o])
	return out


static func _road_at(samples: Array, cum: PackedFloat64Array, d: float) -> Array:
	var k := clampi(cum.bsearch(d), 1, samples.size() - 1)
	var span: float = cum[k] - cum[k - 1]
	var f := 0.0 if span < 0.000001 else clampf((d - cum[k - 1]) / span, 0.0, 1.0)
	var p: Vector3 = samples[k - 1][0].lerp(samples[k][0], f)
	var t: Vector3 = samples[k - 1][1].lerp(samples[k][1], f)
	if t.length() < 0.0001:
		t = samples[k][1]
	var bank := 0.0
	if samples[k].size() > 2:
		bank = lerpf(samples[k - 1][2], samples[k][2], f)
	return [p, t.normalized(), bank]


## Ширина плавно переходит от ширины старой дороги в начале к ширине нашей (или к ширине дороги, с которой стыкуемся в конце).
static func _road_width_scale(r: Dictionary, d: float, along: float) -> float:
	var ra: float = r.get("ra", 1.0)
	var rb: float = r.get("rb", 1.0)
	var span := along if r.has("tend") else minf(25.0, along)
	var k := clampf(d / maxf(span, 0.1), 0.0, 1.0)
	k = k * k * (3.0 - 2.0 * k)
	return lerpf(ra, rb, k)


## Настоящая дорога: копии самого куска (с разметкой) друг за другом, каждая изгибается по кривой.
static func _road_mesh_bent(r: Dictionary, samples: Array, template: Array, centre: Vector3) -> ArrayMesh:
	var cum := PackedFloat64Array()
	var along := 0.0
	for k in samples.size():
		if k > 0:
			along += samples[k][0].distance_to(samples[k - 1][0])
		cum.append(along)
	var axis := int(r.axis)
	var cross := 2 - axis
	var flip: bool = r.flip
	var rev: bool = r.get("rev", false)   # шаблон взят у дороги на конце: кладём копии от конца к началу
	var sc: float = r.sc
	var piece: float = (r.a1 - r.a0) * sc
	var mesh := ArrayMesh.new()
	if piece < 0.5 or along < 0.5:
		return mesh
	# Куски идут встык без растяжения: разметка и текстура сохраняют свой шаг. Последний обрезается по концу линии.
	var count := maxi(1, ceili(along / piece - 0.0001))
	var stretch := 1.0
	for part in template:
		var tris := _split_surface(part, 1.5)
		if tris.is_empty():
			continue
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		if part.mat:
			st.set_material(part.mat)
		for i in count:
			for tri in tris:
				var first_d := INF
				for v in tri:
					var pp: Vector3 = v[0]
					var ss: float = ((r.a1 - pp[axis]) if (flip or rev) else (pp[axis] - r.a0)) * sc
					first_d = minf(first_d, i * piece + ss)
				if first_d > along - 0.001 and i > 0:
					continue
				for v in tri:
					var p: Vector3 = v[0]
					var s: float = ((r.a1 - p[axis]) if (flip or rev) else (p[axis] - r.a0)) * sc
					var dist := minf((i * piece + s) * stretch, along)
					if rev:
						dist = along - dist
					var at := _road_at(samples, cum, dist)
					var right: Vector3 = at[1].cross(Vector3.UP).normalized()
					var ws := _road_width_scale(r, dist, along)
					var lateral: float = (p[cross] - r.cc) * sc * r["as"] * ws * (-1.0 if rev else 1.0)
					var world: Vector3 = at[0] + right * lateral + Vector3(0, at[2] * lateral, 0) + Vector3(0, (p.y - (r.yref + r.get("slope", 0.0) * (p[axis] - r.get("aref", 0.0)))) * sc + 0.06, 0)
					st.set_color(v[2])
					st.set_uv(v[1])
					st.add_vertex(world - centre)
		st.generate_normals()
		st.commit(mesh)
	return mesh


## Берёт у выбранного объекта участок дороги ПЕРЕД точкой A (длиной length метров вдоль направления f)
## и переводит его в систему дороги: x вдоль, y высота от A, z поперёк. Ширину находит сам.
## Части объекта, отмеченные как дорога; если у этого объекта такие материалы не отмечены, берём всё похожее на асфальт.
## only_mat: оставить только материал, на который нажали (обочина отдельно от большой дороги).
func _road_parts_of(node: Node, only_mat := "") -> Array:
	var kept := _kept_parts(node, road_keep)
	if kept.is_empty():
		kept = _kept_parts(node, []).filter(func(p): return _trace_is_road_key(_mat_key(p.mat)))
	if only_mat != "":
		# Материал, на который нажали, берём даже если он не был отмечен в списке (обочина часто называется иначе).
		var same := _kept_parts(node, []).filter(func(p): return _mat_key(p.mat) == only_mat)
		if not same.is_empty():
			return same
	return kept


## Материал поверхности под точкой нажатия: по нему отличаем обочину от большой дороги.
func _road_material_at(index: int, tap: Vector3) -> String:
	if index < 0 or index >= nodes.size():
		return ""
	var node: Node3D = nodes[index]
	var best := ""
	var best_score := INF
	for p in _kept_parts(node, []):
		var xf: Transform3D = node.global_transform * p.xf
		var verts: PackedVector3Array = p.arrays[Mesh.ARRAY_VERTEX]
		var idx = p.arrays[Mesh.ARRAY_INDEX]
		var indexed: bool = idx is PackedInt32Array and idx.size() > 0
		var count: int = idx.size() if indexed else verts.size()
		var t := 0
		while t + 2 < count:
			var tri: Array = []
			for k in 3:
				tri.append(xf * verts[idx[t + k] if indexed else t + k])
			t += 3
			var a2 := Vector2(tri[0].x, tri[0].z)
			var b2 := Vector2(tri[1].x, tri[1].z)
			var c2 := Vector2(tri[2].x, tri[2].z)
			var q := Vector2(tap.x, tap.z)
			var d1: float = (q - b2).cross(a2 - b2)
			var d2: float = (q - c2).cross(b2 - c2)
			var d3: float = (q - a2).cross(c2 - a2)
			var inside: bool = not ((d1 < 0.0 or d2 < 0.0 or d3 < 0.0) and (d1 > 0.0 or d2 > 0.0 or d3 > 0.0))
			var centroid := (a2 + b2 + c2) / 3.0
			var score: float = 0.0 if inside else q.distance_to(centroid) + 5.0
			score += absf((tri[0].y + tri[1].y + tri[2].y) / 3.0 - tap.y) * 0.5
			if score < best_score:
				best_score = score
				best = _mat_key(p.mat)
	return best if best_score < 2.0 else ""


func _road_make_template(index: int, a_point: Vector3, f: Vector3, length: float, only_mat := "") -> Dictionary:
	var node: Node3D = nodes[index]
	var r := f.cross(Vector3.UP).normalized()
	var bas := Basis(f, Vector3.UP, r).transposed()
	var m := Transform3D(bas, -(bas * a_point))
	var parts: Array = []
	for p in _road_parts_of(node, only_mat):
		parts.append({"arrays": p.arrays, "mat": p.mat, "xf": m * node.global_transform * p.xf})
	# Берём запас в 50 м, выпрямляем дорогу по её же осевой линии (повороты, дуги), потом режем по шагу текстуры.
	var wide := _clip_parts(parts, 0, -50.0, 0.5)
	if wide.is_empty():
		return {}
	var c0 := _road_straighten(wide)
	var spread := _road_normalize_width(wide)
	length = _road_tile_length(wide, length)
	parts = _clip_parts(wide, 0, -length, 0.0)
	if parts.is_empty():
		return {}
	# Ширина: от точки A в стороны, пока под ногами есть выбранная дорога.
	var bins := {}
	for p in parts:
		var vs: PackedVector3Array = p.arrays[Mesh.ARRAY_VERTEX]
		var k := 0
		while k + 2 < vs.size():
			var lo := minf(vs[k].z, minf(vs[k + 1].z, vs[k + 2].z))
			var hi := maxf(vs[k].z, maxf(vs[k + 1].z, vs[k + 2].z))
			for b in range(floori(lo / 0.5), ceili(hi / 0.5) + 1):
				bins[b] = true
			k += 3
	var start := 0
	if not bins.has(0):
		var best := 100000
		for b in bins:
			if absi(b) < absi(best):
				best = b
		if absi(best) > 40:
			return {}
		start = best
	var left := start
	var right_bin := start
	var gap := 0
	var bi := start
	while gap <= 2 and bi > start - 80:
		bi -= 1
		if bins.has(bi):
			left = bi
			gap = 0
		else:
			gap += 1
	gap = 0
	bi = start
	while gap <= 2 and bi < start + 80:
		bi += 1
		if bins.has(bi):
			right_bin = bi
			gap = 0
		else:
			gap += 1
	var c_lo := left * 0.5
	var c_hi := (right_bin + 1) * 0.5
	# Ячейки по 0.5 м округляют края наружу: берём настоящие края дороги, чтобы ширина не росла.
	var z_min := INF
	var z_max := -INF
	for p in parts:
		for q in _used_points(p):
			if q.z >= c_lo - 0.001 and q.z <= c_hi + 0.001:
				z_min = minf(z_min, q.z)
				z_max = maxf(z_max, q.z)
	if z_min < z_max:
		c_lo = maxf(c_lo, z_min - 0.01)
		c_hi = minf(c_hi, z_max + 0.01)
	parts = _clip_parts(parts, 2, c_lo, c_hi)
	if parts.is_empty():
		return {}
	# Кусок из «заплаток» с дырами копировать нельзя: дыры повторятся. Тогда строим сплошную полосу той же ширины и с той же текстурой.
	var coverage := _road_coverage(parts, length, c_lo, c_hi)
	var filled := false
	# Рваные края (заплатки, заострённые концы) или дыры копировать нельзя: тогда строим ровную сплошную полосу.
	if coverage < 0.97 or spread > 0.10:
		var solid := _road_solid_strip(parts, length, c_lo, c_hi)
		if not solid.is_empty():
			parts = solid
			filled = true
	# Продольный профиль и поперечный наклон старой дороги убираем из шаблона («запекаем»):
	# остаются только форма поперечника (выпуклость, бордюры) и разметка. Высота продолжения берётся с земли.
	var cc := (c_lo + c_hi) * 0.5
	var nb := int(ceil(length / 0.5)) + 1
	var all_pts: Array = []
	for p in parts:
		for q in _used_points(p):
			all_pts.append(q)
	var prof := PackedFloat64Array()
	prof.resize(nb)
	var cross_slope := 0.0
	for round_index in 3:
		var sums := PackedFloat64Array()
		var cnts := PackedInt32Array()
		sums.resize(nb)
		cnts.resize(nb)
		for q in all_pts:
			var bi2 := clampi(int(round(-q.x / 0.5)), 0, nb - 1)
			sums[bi2] += q.y - cross_slope * (q.z - cc)
			cnts[bi2] += 1
		var known: Array = []
		for k in nb:
			if cnts[k] > 0:
				known.append(k)
		if known.is_empty():
			break
		for k in nb:
			if cnts[k] > 0:
				prof[k] = sums[k] / cnts[k]
			else:
				var lo_k := -1
				var hi_k := -1
				for kk in known:
					if kk < k:
						lo_k = kk
					elif kk > k and hi_k < 0:
						hi_k = kk
				if lo_k < 0:
					prof[k] = sums[hi_k] / cnts[hi_k]
				elif hi_k < 0:
					prof[k] = sums[lo_k] / cnts[lo_k]
				else:
					var fr := float(k - lo_k) / float(hi_k - lo_k)
					prof[k] = lerpf(sums[lo_k] / cnts[lo_k], sums[hi_k] / cnts[hi_k], fr)
		var cov := 0.0
		var var_z := 0.0
		for q in all_pts:
			var rel: float = q.y - prof[clampi(int(round(-q.x / 0.5)), 0, nb - 1)]
			cov += (q.z - cc) * rel
			var_z += (q.z - cc) * (q.z - cc)
		cross_slope = clampf(cov / var_z, -0.25, 0.25) if var_z > 0.01 else 0.0
	for p in parts:
		var vs: PackedVector3Array = p.arrays[Mesh.ARRAY_VERTEX]
		var xf: Transform3D = p.xf
		var out_v := PackedVector3Array()
		out_v.resize(vs.size())
		for k in vs.size():
			var w: Vector3 = xf * vs[k]
			w.y -= prof[clampi(int(round(-w.x / 0.5)), 0, nb - 1)] + cross_slope * (w.z - cc)
			out_v[k] = w
		p.arrays[Mesh.ARRAY_VERTEX] = out_v
		p.xf = Transform3D.IDENTITY
		p.erase("normals_fixed")
	return {"parts": parts, "len": length, "w": c_hi - c_lo, "cc": cc, "shift": c0 + cc, "coverage": coverage, "filled": filled, "yref": 0.0, "aref": 0.0, "slope": 0.0}


## Выпрямляет участок дороги позади точки A (x от 0 назад) вдоль её осевой линии: z становится поперёк оси,
## x растёт по длине дуги. Возвращает смещение оси относительно точки A (боковое).
static func _road_straighten(parts: Array) -> float:
	var nb := 51
	var lo := PackedFloat64Array()
	var hi := PackedFloat64Array()
	lo.resize(nb)
	hi.resize(nb)
	for k in nb:
		lo[k] = INF
		hi[k] = -INF
	var pts: Array = []
	for part in parts:
		for q in _used_points(part):
			pts.append(q)
	if pts.is_empty():
		return 0.0
	var cur := 0.0
	var near_z: Array = []
	for q in pts:
		if q.x > -3.0:
			near_z.append(q.z)
	if not near_z.is_empty():
		var zmin := 1e9
		var zmax := -1e9
		for z in near_z:
			if absf(z) < 14.0:
				zmin = minf(zmin, z)
				zmax = maxf(zmax, z)
		if zmax > zmin - 1e8 and zmin < 1e8:
			cur = (zmin + zmax) * 0.5
	var by_bin: Array = []
	for k in nb:
		by_bin.append([])
	for q in pts:
		var kk := clampi(int(floor(-q.x)), 0, nb - 1)
		by_bin[kk].append(q.z)
	var cs := PackedFloat64Array()
	cs.resize(nb)
	var have := PackedByteArray()
	have.resize(nb)
	for k in nb:
		var zl := INF
		var zh := -INF
		# Окно ±3 м: в узкой полосе могла оказаться только одна кромка дороги, и середина уезжала бы в сторону.
		for kw in range(maxi(0, k - 3), mini(nb, k + 4)):
			for z in by_bin[kw]:
				if absf(z - cur) < 14.0:
					zl = minf(zl, z)
					zh = maxf(zh, z)
		if zl < INF:
			cs[k] = (zl + zh) * 0.5
			have[k] = 1
			cur = cs[k]
		else:
			cs[k] = cur
	var last := -1
	for k in nb:
		if have[k] == 1:
			if last >= 0 and k - last > 1:
				for j in range(last + 1, k):
					cs[j] = lerpf(cs[last], cs[k], float(j - last) / float(k - last))
			elif last < 0:
				for j in k:
					cs[j] = cs[k]
			last = k
	if last >= 0:
		for j in range(last + 1, nb):
			cs[j] = cs[last]
	for pass_index in 2:
		var copy := cs.duplicate()
		for k in range(1, nb - 1):
			cs[k] = (copy[k - 1] + copy[k] * 2.0 + copy[k + 1]) * 0.25
	var cum := PackedFloat64Array()
	cum.resize(nb + 1)
	for k in nb:
		var dc: float = cs[mini(k + 1, nb - 1)] - cs[k]
		cum[k + 1] = cum[k] + sqrt(1.0 + dc * dc)
	for part in parts:
		var vs: PackedVector3Array = part.arrays[Mesh.ARRAY_VERTEX]
		var xf: Transform3D = part.xf
		var out_v := PackedVector3Array()
		out_v.resize(vs.size())
		for i in vs.size():
			var w: Vector3 = xf * vs[i]
			var best_d := INF
			var best_arc := 0.0
			var best_lat := 0.0
			for k in nb - 1:
				var ax := -float(k)
				var bx := -float(k + 1)
				var abx := bx - ax
				var abz: float = cs[k + 1] - cs[k]
				var ab2 := abx * abx + abz * abz
				var tt := ((w.x - ax) * abx + (w.z - cs[k]) * abz) / ab2
				if k > 0:
					tt = maxf(tt, 0.0)
				if k < nb - 2:
					tt = minf(tt, 1.0)
				var px := ax + abx * tt
				var pz: float = cs[k] + abz * tt
				var dd := (w.x - px) * (w.x - px) + (w.z - pz) * (w.z - pz)
				if dd < best_d:
					best_d = dd
					var seg := sqrt(ab2)
					var fx := -abx / seg
					var fz := -abz / seg
					best_arc = cum[k] + tt * seg
					best_lat = (w.x - px) * (-fz) + (w.z - pz) * fx
			out_v[i] = Vector3(-best_arc, w.y, best_lat)
		part.arrays[Mesh.ARRAY_VERTEX] = out_v
		part.xf = Transform3D.IDENTITY
	return cs[0]


## Края куска дороги бывают рваными (заплатки, разная ширина): приводим ширину к одной (медианной) и ставим ось по центру.
static func _road_normalize_width(parts: Array) -> float:
	var nb := 51
	var rows: Array = []
	for k in nb:
		rows.append([INF, -INF])
	var pts: Array = []
	for part in parts:
		for q in _used_points(part):
			if absf(q.z) < 14.0:
				pts.append(q)
	for q in pts:
		var kk := clampi(int(floor(-q.x)), 0, nb - 1)
		for kw in range(maxi(0, kk - 2), mini(nb, kk + 3)):
			rows[kw][0] = minf(rows[kw][0], q.z)
			rows[kw][1] = maxf(rows[kw][1], q.z)
	var mid := PackedFloat64Array()
	var wid := PackedFloat64Array()
	mid.resize(nb)
	wid.resize(nb)
	var valid: Array = []
	var good: Array = []
	for k in nb:
		var w: float = rows[k][1] - rows[k][0]
		if rows[k][0] < INF and w > 1.5:
			mid[k] = (rows[k][0] + rows[k][1]) * 0.5
			wid[k] = w
			valid.append(w)
			good.append(k)
	if valid.size() < 5:
		return 0.0
	valid.sort()
	var target: float = valid[valid.size() / 2]
	var spread: float = (valid[mini(valid.size() - 1, int(valid.size() * 0.9))] - valid[int(valid.size() * 0.1)]) / maxf(target, 0.1)
	var last := -1
	for k in nb:
		if good.has(k):
			if last >= 0 and k - last > 1:
				for j in range(last + 1, k):
					var f := float(j - last) / float(k - last)
					mid[j] = lerpf(mid[last], mid[k], f)
					wid[j] = lerpf(wid[last], wid[k], f)
			elif last < 0:
				for j in k:
					mid[j] = mid[k]
					wid[j] = wid[k]
			last = k
	for j in range(last + 1, nb):
		mid[j] = mid[last]
		wid[j] = wid[last]
	for part in parts:
		var vs: PackedVector3Array = part.arrays[Mesh.ARRAY_VERTEX]
		var out_v := PackedVector3Array()
		out_v.resize(vs.size())
		for i in vs.size():
			var w: Vector3 = part.xf * vs[i]
			var u := clampf(-w.x, 0.0, nb - 1.001)
			var ik := int(floor(u))
			var fr := u - ik
			var m_here: float = lerpf(mid[ik], mid[ik + 1], fr)
			var w_here: float = maxf(lerpf(wid[ik], wid[ik + 1], fr), 1.0)
			out_v[i] = Vector3(w.x, w.y, (w.z - m_here) * (target / w_here))
		part.arrays[Mesh.ARRAY_VERTEX] = out_v
		part.xf = Transform3D.IDENTITY
	return spread


## Какая доля площади полосы (x от -length до 0, z от lo до hi) закрыта треугольниками шаблона.
static func _road_coverage(parts: Array, length: float, lo: float, hi: float) -> float:
	var nx := maxi(int(ceil(length)), 1)
	var nz := maxi(int(ceil(hi - lo)), 1)
	var hit := PackedByteArray()
	hit.resize(nx * nz)
	for part in parts:
		var verts: PackedVector3Array = part.arrays[Mesh.ARRAY_VERTEX]
		var idx = part.arrays[Mesh.ARRAY_INDEX]
		var indexed: bool = idx is PackedInt32Array and idx.size() > 0
		var count: int = idx.size() if indexed else verts.size()
		var xf: Transform3D = part.xf
		var t := 0
		while t + 2 < count:
			var tri: Array = []
			for k in 3:
				var vi: int = idx[t + k] if indexed else t + k
				var w: Vector3 = xf * verts[vi]
				tri.append(Vector2(w.x, w.z))
			t += 3
			var minx := minf(tri[0].x, minf(tri[1].x, tri[2].x))
			var maxx := maxf(tri[0].x, maxf(tri[1].x, tri[2].x))
			var minz := minf(tri[0].y, minf(tri[1].y, tri[2].y))
			var maxz := maxf(tri[0].y, maxf(tri[1].y, tri[2].y))
			var ix0 := clampi(int(floor(-maxx / (length / nx) - 0.0)), 0, nx - 1)
			var ix1 := clampi(int(floor(-minx / (length / nx))), 0, nx - 1)
			var iz0 := clampi(int(floor((minz - lo) / ((hi - lo) / nz))), 0, nz - 1)
			var iz1 := clampi(int(floor((maxz - lo) / ((hi - lo) / nz))), 0, nz - 1)
			for ix in range(ix0, ix1 + 1):
				for iz in range(iz0, iz1 + 1):
					if hit[ix * nz + iz] == 1:
						continue
					var pt := Vector2(-(ix + 0.5) * (length / nx), lo + (iz + 0.5) * ((hi - lo) / nz))
					var d1: float = (pt - tri[1]).cross(tri[0] - tri[1])
					var d2: float = (pt - tri[2]).cross(tri[1] - tri[2])
					var d3: float = (pt - tri[0]).cross(tri[2] - tri[0])
					var neg: bool = d1 < 0.0 or d2 < 0.0 or d3 < 0.0
					var pos: bool = d1 > 0.0 or d2 > 0.0 or d3 > 0.0
					if not (neg and pos):
						hit[ix * nz + iz] = 1
	var n := 0
	for v in hit:
		n += v
	return float(n) / float(nx * nz)


## Сплошная полоса: материал берётся от самой большой части шаблона, UV подбираются по её же вершинам (линейно).
static func _road_solid_strip(parts: Array, length: float, lo: float, hi: float) -> Array:
	var best: Dictionary = {}
	var best_n := 0
	for part in parts:
		var n: int = (part.arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
		if n > best_n and part.arrays[Mesh.ARRAY_TEX_UV] is PackedVector2Array:
			best_n = n
			best = part
	if best.is_empty() or best_n < 3:
		return []
	var verts: PackedVector3Array = best.arrays[Mesh.ARRAY_VERTEX]
	var uvs: PackedVector2Array = best.arrays[Mesh.ARRAY_TEX_UV]
	if uvs.size() != verts.size():
		return []
	# u, v = c0 + c1 * x + c2 * z (метод наименьших квадратов)
	var m := [[0.0, 0.0, 0.0], [0.0, 0.0, 0.0], [0.0, 0.0, 0.0]]
	var ru := [0.0, 0.0, 0.0]
	var rv := [0.0, 0.0, 0.0]
	for i in verts.size():
		var w: Vector3 = best.xf * verts[i]
		var row := [1.0, w.x, w.z]
		for a in 3:
			for b in 3:
				m[a][b] += row[a] * row[b]
			ru[a] += row[a] * uvs[i].x
			rv[a] += row[a] * uvs[i].y
	var inv := Basis(Vector3(m[0][0], m[1][0], m[2][0]), Vector3(m[0][1], m[1][1], m[2][1]), Vector3(m[0][2], m[1][2], m[2][2]))
	if absf(inv.determinant()) < 0.000001:
		return []
	inv = inv.inverse()
	var cu: Vector3 = inv * Vector3(ru[0], ru[1], ru[2])
	var cv: Vector3 = inv * Vector3(rv[0], rv[1], rv[2])
	var nsx := maxi(int(ceil(length / 2.0)), 1)
	var nsz := maxi(int(ceil((hi - lo) / 1.5)), 1)
	var out_v := PackedVector3Array()
	var out_uv := PackedVector2Array()
	var out_i := PackedInt32Array()
	for ix in nsx + 1:
		var x := -length + length * float(ix) / nsx
		for iz in nsz + 1:
			var z := lo + (hi - lo) * float(iz) / nsz
			out_v.append(Vector3(x, 0.0, z))
			out_uv.append(Vector2(cu.x + cu.y * x + cu.z * z, cv.x + cv.y * x + cv.z * z))
	for ix in nsx:
		for iz in nsz:
			var a := ix * (nsz + 1) + iz
			var b := a + 1
			var c := a + (nsz + 1)
			var d := c + 1
			# Лицом вверх: нормаль первого треугольника должна смотреть в +Y.
			var n1 := (out_v[c] - out_v[a]).cross(out_v[b] - out_v[a])
			if n1.y > 0.0:
				out_i.append_array(PackedInt32Array([a, c, b, b, c, d]))
			else:
				out_i.append_array(PackedInt32Array([a, b, c, b, d, c]))
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = out_v
	arrays[Mesh.ARRAY_TEX_UV] = out_uv
	arrays[Mesh.ARRAY_INDEX] = out_i
	var normals := PackedVector3Array()
	normals.resize(out_v.size())
	normals.fill(Vector3.UP)
	arrays[Mesh.ARRAY_NORMAL] = normals
	return [{"arrays": arrays, "mat": best.mat, "xf": Transform3D.IDENTITY}]


## Длина шаблона, кратная шагу текстуры вдоль дороги: тогда разметка на стыке копий и со старой дорогой совпадает по фазе.
static func _road_tile_length(parts: Array, default_len: float) -> float:
	var best: Array = []
	for part in parts:
		var arrays: Array = part.arrays
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var uvs = arrays[Mesh.ARRAY_TEX_UV]
		if not (uvs is PackedVector2Array) or uvs.size() != verts.size():
			continue
		var xf: Transform3D = part.xf
		var rows: Array = []
		for i in verts.size():
			var w: Vector3 = xf * verts[i]
			if w.x < -45.0 or w.x > 0.5 or absf(w.z) > 14.0:
				continue
			rows.append([w.x, uvs[i].x, uvs[i].y])
		if rows.size() > best.size():
			best = rows
	if best.size() < 12:
		return default_len
	var n := float(best.size())
	var mx := 0.0
	for r in best:
		mx += r[0]
	mx /= n
	var var_x := 0.0
	for r in best:
		var_x += (r[0] - mx) * (r[0] - mx)
	if var_x < 1.0:
		return default_len
	var pick := -1.0
	var pick_k := 0.0
	for c in [1, 2]:
		var mc := 0.0
		for r in best:
			mc += r[c]
		mc /= n
		var cov := 0.0
		var var_c := 0.0
		for r in best:
			cov += (r[0] - mx) * (r[c] - mc)
			var_c += (r[c] - mc) * (r[c] - mc)
		if var_c < 0.0001:
			continue
		var k := cov / var_x
		var r2 := cov * cov / (var_x * var_c)
		if r2 > 0.9 and absf(k) > 0.01 and absf(k) > absf(pick_k):
			pick = r2
			pick_k = k
	if pick < 0.0:
		return default_len
	var ak := absf(pick_k)
	var tiles := maxi(1, roundi(ak * default_len))
	var tile_len := tiles / ak
	if tile_len < 8.0:
		tile_len = ceilf(8.0 * ak) / ak
	if tile_len > 45.0 or tile_len < 4.0:
		return default_len
	return tile_len


func _road_build() -> void:
	if road.get("pending", false):
		if road.pts.size() < 2:
			_say("Нажмите на дорогу там, где она кончается, потом на землю в сторону продолжения")
			return
		_say("Беру кусок дороги...")
	var template: Array = []
	if road.get("pending", false):
		var f := Vector3(road.t0[0], 0.0, road.t0[2]).normalized()
		var a_point := Vector3(road.pts[0][0], road.pts[0][1], road.pts[0][2])
		var made := _road_make_template(road_src, a_point, f, 20.0, str(road.get("tap_mat", "")))
		if made.is_empty():
			_say("Перед первой точкой нет отмеченной дороги. Нажмите точнее на дорогу, у самого её конца")
			return
		var right := f.cross(Vector3.UP).normalized()
		road.pts[0] = [a_point.x + right.x * made.shift, a_point.y, a_point.z + right.z * made.shift]
		var tm := made
		road.erase("rev")
		if road.has("tend") and road.get("tex_end", false) and road.has("tgt") and int(road.tgt) < nodes.size():
			var bpt := Vector3(road.pts.back()[0], road.pts.back()[1], road.pts.back()[2])
			var fo := Vector3(-road.tend[0], 0.0, -road.tend[2]).normalized()
			var made2 := _road_make_template(int(road.tgt), bpt, fo, 20.0, str(road.get("tgt_mat", "")))
			if made2.is_empty():
				_say("У дороги на конце не нашёл кусок для текстуры, беру от начала")
			else:
				tm = made2
				road["rev"] = true
				var rb_vec := fo.cross(Vector3.UP).normalized()
				road.pts[road.pts.size() - 1] = [bpt.x + rb_vec.x * made2.shift, bpt.y, bpt.z + rb_vec.z * made2.shift]
		template = tm.parts
		road_filled_note = tm.get("filled", false)
		road.axis = 0
		road.flip = false
		road.a0 = -float(tm.get("len", 20.0))
		road.a1 = 0.0
		road.cc = tm.cc
		road.yref = tm.yref
		road.aref = tm.aref
		road.slope = tm.slope
		road.sc = 1.0
		road["as"] = 1.0
		road.w = tm.w
		road["ra"] = clampf(float(road.get("wa", 0.0)) / maxf(float(tm.w), 0.1), 0.5, 2.0) if float(road.get("wa", 0.0)) > 1.0 else 1.0
		road["rb"] = clampf(float(road.get("wb", 0.0)) / maxf(float(tm.w), 0.1), 0.5, 2.0) if road.has("tend") and float(road.get("wb", 0.0)) > 1.0 else 1.0
		var mats := {}
		for mp in _kept_parts(nodes[road_src], []):
			var mk := str(_mat_key(mp.mat))
			mats[mk] = mats.get(mk, 0) + (mp.arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
		var mat_lines := ""
		for mk in mats:
			mat_lines += "   %s%s (%d вершин)\n" % ["-> " if mk == str(road.get("tap_mat", "")) else "", mk, mats[mk]]
		var az := rad_to_deg(atan2(f.x, -f.z))
		road_report_head = "ДОРОГА (отчёт для разработчика)\nМатериалы объекта (-> нажатый):\n%s\nОтмечено в списке: %s\nНажатый материал: %s\nШирина у конца (замер): %.2f м\nШирина шаблона: %.2f м, длина шаблона: %.2f м\nСдвиг оси от точки нажатия: %.2f м (вправо по ходу)\nПокрытие шаблона: %.0f%%, сплошная полоса: %s\nНаправление: азимут %.1f°\nТочка A (игра): %s\nТекстура от конца: %s\n" % [mat_lines, str(road_keep), str(road.get("tap_mat", "")), float(road.get("wa", 0.0)), float(tm.w), float(tm.get("len", 20.0)), float(made.shift), float(tm.get("coverage", 1.0)) * 100.0, "да" if tm.get("filled", false) else "нет", az, str(_to_gta(a_point)), "да" if road.get("rev", false) else "нет"]
		DirAccess.make_dir_recursive_absolute("user://roads")
		var tpl_path := "user://roads/piece_%d.glb" % Time.get_ticks_msec()
		var holder := Node3D.new()
		for part in template:
			var piece := ArrayMesh.new()
			piece.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, part.arrays)
			piece.surface_set_material(0, part.mat)
			var mesh_node := MeshInstance3D.new()
			mesh_node.mesh = piece
			holder.add_child(mesh_node)
		_write_glb(holder, tpl_path)
		road.tpl = tpl_path
		road.erase("pending")
	elif road.get("tpl", "") != "" and FileAccess.file_exists(road.tpl):
		var scene := _load_glb(road.tpl)
		if scene:
			_template_collect(scene, Transform3D.IDENTITY, template)
			scene.free()
	var samples := _road_samples_ground()
	if samples.size() < 2:
		_say("Поставьте хотя бы одну точку, куда пойдёт дорога")
		return
	if road_report_head != "":
		road_last_report = road_report_head + "Точек линии: %d, без найденной земли: %d, подгружено моделей рельефа: %d\nСтык в конце: %s\n" % [samples.size(), road_miss, road_loaded, "да" if road.has("tend") else "нет"]
		road_report_head = ""
	else:
		road_last_report += "\n(повторная правка дороги: точек %d, без земли %d)\n" % [samples.size(), road_miss]
	# Слишком крутой поворот даёт складки: предупреждаем.
	var tight := false
	for k in range(1, samples.size()):
		var angle: float = samples[k - 1][1].angle_to(samples[k][1])
		if angle > 0.001 and samples[k][0].distance_to(samples[k - 1][0]) / angle < road.w * 0.5:
			tight = true
			break
	if template.is_empty():
		_say("Не удалось взять модель куска дороги")
		return
	var centre := Vector3.ZERO
	for s in samples:
		centre += s[0]
	centre /= samples.size()
	var mesh := _road_mesh_bent(road, samples, template, centre)
	if mesh.get_surface_count() == 0:
		_say("Дорога получилась пустой: поставьте точку подальше")
		return
	var holder := Node3D.new()
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	holder.add_child(mi)
	DirAccess.make_dir_recursive_absolute("user://roads")
	var path := "user://roads/road_%d.glb" % Time.get_ticks_msec()
	_write_glb(holder, path)
	var entry := {"model": -1, "glb": path, "pos": _to_gta(centre), "rot": Vector3.ZERO,
		"scale": 1.0, "src": -1, "road": road.duplicate(true)}
	entry.road.erase("replace")
	road_mode = false
	road_bar.visible = false
	road_preview.mesh.clear_surfaces()
	if objects[road_src].has("road"):
		_remember()
		objects[road_src] = entry
		nodes[road_src].queue_free()
		nodes[road_src] = _make_node(entry)
		_select(road_src)
		_refresh_outliner()
	else:
		_append(entry)
	_say("Дорога построена (подробности: Вид → Отчёт по дороге)" + (". Крутой поворот: могут быть складки, поставьте точки шире" if tight else "") + (". Исходный кусок был с дырами (заплатки): сделана сплошная полоса той же ширины и текстуры" if road_filled_note else ""))
	road_filled_note = false


# ---------- выбор части объекта ----------

var part_mode := false
var part_index := -1
var part_sel := {}          # "m:s" -> {номер треугольника: true}
var part_data := {}         # "m:s" -> {mi, m, verts, idx, tri, count}
var part_islands := {}      # "m:s" -> PackedInt32Array: номер связной части у каждого треугольника
var part_radius := 0.0      # 0 = связная часть, иначе кисть в метрах
var part_minus := false
var part_overlay := Node3D.new()
var part_bar := PanelContainer.new()
var part_label := Label.new()
var part_radius_button: Button
var part_minus_button: Button
const PART_RADII := [0.0, -1.0, 2.0, 5.0, 10.0, 25.0]


func _build_part_ui(layer: CanvasLayer) -> void:
	part_bar.visible = false
	part_bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	part_bar.position.y = 56
	var column := VBoxContainer.new()
	part_bar.add_child(column)
	column.add_child(part_label)
	var row1 := HBoxContainer.new()
	column.add_child(row1)
	part_radius_button = _button(row1, "Захват: связная часть", _part_cycle_radius)
	part_minus_button = _button(row1, "Режим: добавлять", _part_toggle_minus)
	_button(row1, "Сбросить", _part_reset)
	var row2 := HBoxContainer.new()
	column.add_child(row2)
	_button(row2, "Оставить только это", _part_commit.bind("keep"))
	_button(row2, "Убрать это", _part_commit.bind("remove"))
	_button(row2, "Вынести отдельно", _part_commit.bind("split"))
	_button(row2, "Готово", _part_end)
	layer.add_child(part_bar)
	add_child(part_overlay)


func _part_begin() -> void:
	if selected < 0:
		_say("Сначала выберите объект, из которого нужна часть")
		return
	var node: Node3D = nodes[selected]
	part_data = {}
	var m := 0
	for mi in _meshes_of(node):
		if mi.has_meta("placeholder"):
			continue
		for s in mi.mesh.get_surface_count():
			if mi.mesh.surface_get_primitive_type(s) != Mesh.PRIMITIVE_TRIANGLES:
				continue
			var arrays: Array = mi.mesh.surface_get_arrays(s)
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var idx = arrays[Mesh.ARRAY_INDEX]
			if idx == null or idx.is_empty():
				idx = PackedInt32Array(range(verts.size()))
			var probe := ArrayMesh.new()
			probe.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			part_data["%d:%d" % [m, s]] = {"mi": mi, "m": m, "s": s, "verts": verts, "idx": idx, "tri": probe.generate_triangle_mesh(), "count": idx.size() / 3, "arrays": arrays}
		m += 1
	if part_data.is_empty():
		_say("Модель ещё не загрузилась или у неё нет граней. Подождите и повторите.")
		return
	part_index = selected
	part_sel = {}
	part_islands = {}
	part_mode = true
	part_bar.visible = true
	_part_refresh()
	_say("Выбор части: нажимайте на нужный кусок объекта. «Захват» меняет размер: связная часть или кисть в метрах.")


var part_pick := false


func _toggle_part_pick() -> void:
	part_pick = not part_pick
	_say("Выбор ТОЛЬКО ЧАСТИ: ВКЛ. Нажатие по объекту отделяет и выбирает тот кусок, на который нажали (двойное нажатие: объект целиком)." if part_pick else "Выбор: целый объект")


func _cycle_part_grab() -> void:
	_part_cycle_radius()
	_say(part_radius_button.text)


## Нажатие в режиме «только часть»: отделяет кусок под пальцем в свой объект и выбирает его.
func _part_quick(index: int, screen: Vector2) -> void:
	_select(index)
	_part_begin()
	if not part_mode:
		return
	_part_tap(screen)
	var total := 0
	for key in part_data:
		total += part_data[key].count
	var chosen := _part_count()
	if chosen == 0:
		_part_end()
		return
	if chosen >= total:
		_part_end()
		_say("Объект цельный, выбран целиком. Попробуйте «Захват: вся текстура» или кисть.")
		return
	_part_commit("split")


func _part_end() -> void:
	part_mode = false
	part_bar.visible = false
	for c in part_overlay.get_children():
		c.queue_free()
	part_data = {}
	part_islands = {}
	part_sel = {}


func _part_cycle_radius() -> void:
	var at := PART_RADII.find(part_radius)
	part_radius = PART_RADII[(at + 1) % PART_RADII.size()]
	part_radius_button.text = "Захват: связная часть" if part_radius == 0.0 else ("Захват: вся эта текстура" if part_radius < 0.0 else "Захват: кисть %d м" % int(part_radius))


func _part_toggle_minus() -> void:
	part_minus = not part_minus
	part_minus_button.text = "Режим: убирать из выбора" if part_minus else "Режим: добавлять"


func _part_reset() -> void:
	part_sel = {}
	_part_refresh()


## Связные части: треугольники, которые касаются друг друга вершинами, считаются одним куском.
func _part_build_islands(m: int) -> void:
	var weld := {}
	var parent: Array = []
	var ids := {}
	for key in part_data:
		var d: Dictionary = part_data[key]
		if d.m != m:
			continue
		var ids_of: Array = []
		for v in d.verts:
			var k := Vector3i(roundi(v.x * 400.0), roundi(v.y * 400.0), roundi(v.z * 400.0))
			if not weld.has(k):
				weld[k] = parent.size()
				parent.append(parent.size())
			ids_of.append(weld[k])
		ids[key] = ids_of
	var find := func(x: int) -> int:
		while parent[x] != x:
			parent[x] = parent[parent[x]]
			x = parent[x]
		return x
	for key in ids:
		var d: Dictionary = part_data[key]
		var w: Array = ids[key]
		for t in d.count:
			var a: int = find.call(w[d.idx[t * 3]])
			var b: int = find.call(w[d.idx[t * 3 + 1]])
			var c: int = find.call(w[d.idx[t * 3 + 2]])
			parent[b] = a
			parent[find.call(c)] = find.call(a)
	for key in ids:
		var d: Dictionary = part_data[key]
		var w: Array = ids[key]
		var out := PackedInt32Array()
		out.resize(d.count)
		for t in d.count:
			out[t] = find.call(w[d.idx[t * 3]])
		part_islands[key] = out


func _part_tap(screen: Vector2) -> void:
	var origin := camera.project_ray_origin(screen)
	var direction := camera.project_ray_normal(screen)
	var best := INF
	var hit_key := ""
	var hit_face := -1
	var hit_world := Vector3.ZERO
	for key in part_data:
		var d: Dictionary = part_data[key]
		var mi: MeshInstance3D = d.mi
		var local: Transform3D = mi.global_transform.affine_inverse()
		var found: Dictionary = d.tri.intersect_ray(local * origin, (local.basis * direction).normalized())
		if found.is_empty():
			continue
		var world: Vector3 = mi.global_transform * found.position
		var dist := origin.distance_to(world)
		if dist < best:
			best = dist
			hit_key = key
			hit_face = int(found.face_index)
			hit_world = world
	if hit_key == "":
		_say("Мимо объекта")
		return
	var picked_tris: Array = []   # [ключ, номер]
	if part_radius < 0.0:
		var want := _mat_key(part_data[hit_key].mi.mesh.surface_get_material(part_data[hit_key].s))
		for key in part_data:
			var d: Dictionary = part_data[key]
			if _mat_key(d.mi.mesh.surface_get_material(d.s)) == want:
				for t in d.count:
					picked_tris.append([key, t])
	elif part_radius == 0.0:
		var m: int = part_data[hit_key].m
		if not part_islands.has(hit_key):
			_part_build_islands(m)
		var island: int = part_islands[hit_key][hit_face]
		for key in part_data:
			if part_data[key].m != m:
				continue
			var table: PackedInt32Array = part_islands[key]
			for t in table.size():
				if table[t] == island:
					picked_tris.append([key, t])
	else:
		for key in part_data:
			var d: Dictionary = part_data[key]
			var to_world: Transform3D = d.mi.global_transform
			for t in d.count:
				var centre: Vector3 = (d.verts[d.idx[t * 3]] + d.verts[d.idx[t * 3 + 1]] + d.verts[d.idx[t * 3 + 2]]) / 3.0
				if (to_world * centre).distance_to(hit_world) <= part_radius:
					picked_tris.append([key, t])
	for pair in picked_tris:
		if not part_sel.has(pair[0]):
			part_sel[pair[0]] = {}
		if part_minus:
			part_sel[pair[0]].erase(pair[1])
		else:
			part_sel[pair[0]][pair[1]] = true
	_part_refresh()


func _part_count() -> int:
	var n := 0
	for key in part_sel:
		n += part_sel[key].size()
	return n


func _part_refresh() -> void:
	for c in part_overlay.get_children():
		c.queue_free()
	var total := 0
	for key in part_data:
		total += part_data[key].count
	for key in part_sel:
		if part_sel[key].is_empty():
			continue
		var d: Dictionary = part_data[key]
		var verts := PackedVector3Array()
		for t in part_sel[key]:
			for k in 3:
				verts.append(d.verts[d.idx[t * 3 + k]])
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var shown := MeshInstance3D.new()
		shown.mesh = mesh
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.albedo_color = Color(1.0, 0.45, 0.0, 0.6)
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
		material.no_depth_test = true
		shown.material_override = material
		part_overlay.add_child(shown)
		shown.global_transform = d.mi.global_transform
	part_label.text = " Выбрано граней: %d из %d " % [_part_count(), total]


## Новая модель из выбранных (или невыбранных) граней, в системе координат объекта.
func _part_holder(want_selected: bool) -> Node3D:
	var holder := Node3D.new()
	var inverse: Transform3D = nodes[part_index].global_transform.affine_inverse()
	var by_mesh := {}
	for key in part_data:
		var d: Dictionary = part_data[key]
		if not by_mesh.has(d.m):
			by_mesh[d.m] = {"mi": d.mi, "mesh": ArrayMesh.new()}
		var chosen: Dictionary = part_sel.get(key, {})
		var remap := {}
		var verts := PackedVector3Array()
		var normals := PackedVector3Array()
		var uvs := PackedVector2Array()
		var colors := PackedColorArray()
		var indices := PackedInt32Array()
		var arrays: Array = d.arrays
		var src_normals = arrays[Mesh.ARRAY_NORMAL]
		var src_uvs = arrays[Mesh.ARRAY_TEX_UV]
		var src_colors = arrays[Mesh.ARRAY_COLOR]
		for t in d.count:
			if chosen.has(t) != want_selected:
				continue
			for k in 3:
				var old: int = d.idx[t * 3 + k]
				if not remap.has(old):
					remap[old] = verts.size()
					verts.append(d.verts[old])
					if src_normals is PackedVector3Array and src_normals.size() > old:
						normals.append(src_normals[old])
					if src_uvs is PackedVector2Array and src_uvs.size() > old:
						uvs.append(src_uvs[old])
					if src_colors is PackedColorArray and src_colors.size() > old:
						colors.append(src_colors[old])
				indices.append(remap[old])
		if indices.is_empty():
			continue
		var out := []
		out.resize(Mesh.ARRAY_MAX)
		out[Mesh.ARRAY_VERTEX] = verts
		if normals.size() == verts.size():
			out[Mesh.ARRAY_NORMAL] = normals
		if uvs.size() == verts.size():
			out[Mesh.ARRAY_TEX_UV] = uvs
		if colors.size() == verts.size():
			out[Mesh.ARRAY_COLOR] = colors
		out[Mesh.ARRAY_INDEX] = indices
		var target_mesh: ArrayMesh = by_mesh[d.m].mesh
		target_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, out)
		target_mesh.surface_set_material(target_mesh.get_surface_count() - 1, d.mi.mesh.surface_get_material(d.s))
	for m in by_mesh:
		var entry: Dictionary = by_mesh[m]
		if entry.mesh.get_surface_count() == 0:
			continue
		var copy := MeshInstance3D.new()
		copy.mesh = entry.mesh
		copy.transform = inverse * entry.mi.global_transform
		holder.add_child(copy)
	return holder


func _part_object(holder: Node3D, base: Dictionary, n: int) -> Dictionary:
	DirAccess.make_dir_recursive_absolute("user://parts")
	var path := "user://parts/part_%d_%d.glb" % [Time.get_ticks_msec(), n]
	_write_glb(holder, path)
	var entry := base.duplicate(true)
	entry.model = -1
	entry.glb = path
	return entry


func _part_commit(mode: String) -> void:
	if _part_count() == 0:
		_say("Сначала нажмите на нужную часть объекта")
		return
	var inside := _part_holder(true)
	var outside := _part_holder(false)
	var has_rest := outside.get_child_count() > 0
	if mode != "keep" and not has_rest:
		inside.free()
		outside.free()
		_say("Выбрана вся модель целиком: отделять нечего. Для удаления используйте «Удалить».")
		return
	_remember()
	var index := part_index
	var base: Dictionary = objects[index].duplicate(true)
	for key in ["color", "texture", "gtex", "flat", "retex", "road", "glb", "mats"]:
		base.erase(key)
	base.src = -1
	var first: Dictionary
	var second: Dictionary = {}
	if mode == "keep":
		first = _part_object(inside, base, 0)
		outside.free()
	elif mode == "remove":
		first = _part_object(outside, base, 0)
		inside.free()
	else:
		first = _part_object(outside, base, 0)
		second = _part_object(inside, base, 1)
	objects[index] = first
	nodes[index].queue_free()
	nodes[index] = _make_node(first)
	var show := index
	if not second.is_empty():
		objects.append(second)
		nodes.append(_make_node(second))
		show = objects.size() - 1
	_part_end()
	_refresh_outliner()
	_select(show)
	_changed()
	_say("Готово. Эта модель теперь отдельный GLB-объект (в PWN и MAP такие не записываются, сохраняйте сцену, проект ZIP или экспорт).")


# ---------- соседние объекты и копия подряд ----------

var neighbor_r := 2.0


func _world_aabb(i: int) -> AABB:
	var node: Node3D = nodes[i]
	var b := _bounds(node)
	var xf := node.global_transform
	var out := AABB()
	var first := true
	for k in 8:
		var p: Vector3 = xf * b.get_endpoint(k)
		if first:
			out = AABB(p, Vector3.ZERO)
			first = false
		else:
			out = out.expand(p)
	return out


func _picked_box() -> AABB:
	var out := AABB()
	var first := true
	for i in picked:
		if i < 0 or i >= nodes.size():
			continue
		var b := _world_aabb(i)
		out = b if first else out.merge(b)
		first = false
	return out


func _size_text(box: AABB) -> String:
	return "%.1f × %.1f × выс %.1f м" % [box.size.x, box.size.z, box.size.y]


func _say_size() -> void:
	var box := _picked_box()
	if box.size == Vector3.ZERO:
		_say("Сначала выберите объект")
		return
	_say("Размер: ширина X %.2f, длина Y %.2f, высота %.2f м" % [box.size.x, box.size.z, box.size.y])


func _cycle_neighbor_r() -> void:
	var list := [1.0, 2.0, 4.0, 8.0]
	var k := list.find(neighbor_r)
	neighbor_r = list[(k + 1) % list.size()]
	_say("Радиус соседних: %.0f м" % neighbor_r)


func _select_neighbours() -> void:
	if picked.is_empty():
		_say("Сначала выберите кусок дороги")
		return
	var core := _picked_box()
	var side: float = maxf(core.size.x, core.size.z)
	var limit: float = minf(maxf(side * 3.0, 30.0), 120.0)
	var zone := AABB(core.position - Vector3(neighbor_r, 1000.0, neighbor_r), core.size + Vector3(neighbor_r * 2.0, 2000.0, neighbor_r * 2.0))
	var added := 0
	for j in nodes.size():
		if picked.has(j) or not nodes[j].visible:
			continue
		var b := _world_aabb(j)
		if maxf(b.size.x, b.size.z) > limit:
			continue
		if zone.intersects(b):
			picked.append(j)
			added += 1
	_refresh_selection()
	_say("Добавлено соседних: %d (радиус %.0f м). Лишнее уберите кнопкой «Несколько»" % [added, neighbor_r])


## Копия выбранной группы вплотную по длинной оси; копии становятся выбором.
func _copy_chain(dir: float) -> void:
	if picked.is_empty():
		return
	var box := _picked_box()
	var along_x: bool = box.size.x >= box.size.z
	var shift: float = (box.size.x if along_x else box.size.z) * dir
	var copies: Array = []
	for i in picked:
		var o: Dictionary = objects[i].duplicate(true)
		if along_x:
			o.pos.x += shift
		else:
			o.pos.y -= shift
		o.src = -1
		copies.append(o)
	_append_many(copies)
	_say("Копия %s (%.1f м). Нажмите ещё раз - продолжит дальше" % ["вперёд" if dir > 0.0 else "назад", absf(shift)])


# ---------- линейка ----------

var ruler_mode := false
var ruler_pts: Array = []
var ruler_bar := PanelContainer.new()
var ruler_info := Label.new()
var ruler_mesh := MeshInstance3D.new()
var ruler_root := Node3D.new()


func _build_ruler_ui(layer: CanvasLayer) -> void:
	ruler_bar.visible = false
	ruler_bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	ruler_bar.position.y = 56
	var col := VBoxContainer.new()
	ruler_bar.add_child(col)
	ruler_info.text = "Линейка: нажмите первую точку"
	ruler_info.add_theme_font_size_override("font_size", 16)
	col.add_child(ruler_info)
	var row := HBoxContainer.new()
	col.add_child(row)
	_button(row, "Назад", _ruler_undo)
	_button(row, "Сброс", _ruler_reset)
	_button(row, "Выход", _toggle_ruler)
	layer.add_child(ruler_bar)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(0.1, 0.9, 1.0)
	m.no_depth_test = true
	ruler_mesh.material_override = m
	ruler_mesh.mesh = ImmediateMesh.new()
	add_child(ruler_mesh)
	add_child(ruler_root)


func _toggle_ruler() -> void:
	ruler_mode = not ruler_mode
	ruler_bar.visible = ruler_mode
	if ruler_mode and trace_mode:
		_toggle_trace()
	if ruler_mode:
		road_mode = false
		road_bar.visible = false
		_ruler_reset()
		_say("Линейка: нажимайте точки (липнет к углам)")
	else:
		_ruler_clear_view()


func _ruler_reset() -> void:
	ruler_pts = []
	_ruler_update()


func _ruler_undo() -> void:
	if not ruler_pts.is_empty():
		ruler_pts.pop_back()
	_ruler_update()


func _ruler_clear_view() -> void:
	(ruler_mesh.mesh as ImmediateMesh).clear_surfaces()
	for c in ruler_root.get_children():
		c.queue_free()


## Точка на поверхности; притягивается к ближайшей вершине (до 0.8 м).
func _ruler_point(screen: Vector2) -> Variant:
	var origin := camera.project_ray_origin(screen)
	var direction := camera.project_ray_normal(screen)
	var best := -1.0
	var best_i := -1
	for i in nodes.size():
		var d := _hit(i, screen)
		if d >= 0.0 and (best < 0.0 or d < best):
			best = d
			best_i = i
	if best < 0.0:
		return Plane(Vector3.UP, 0.0).intersects_ray(origin, direction)
	var point: Vector3 = origin + direction * best
	var snap_to := 0.8
	var near: Vector3 = point
	var near_d := snap_to
	for mi in _meshes_of(nodes[best_i]):
		if not mi.mesh.has_meta("tri"):
			continue
		var tri = mi.mesh.get_meta("tri")
		var xf: Transform3D = mi.global_transform
		var local: Vector3 = xf.affine_inverse() * point
		var faces: PackedVector3Array = tri.get_faces()
		if faces.size() > 600000:
			continue
		var reach: float = snap_to / maxf(xf.basis.get_scale().x, 0.01)
		for v in faces:
			if absf(v.x - local.x) > reach or absf(v.z - local.z) > reach:
				continue
			var w: Vector3 = xf * v
			var dd := w.distance_to(point)
			if dd < near_d:
				near_d = dd
				near = w
	return near


func _ruler_add(screen: Vector2) -> void:
	var p = _ruler_point(screen)
	if p == null:
		_say("Мимо земли")
		return
	ruler_pts.append(p)
	_ruler_update()


func _seg_text(a: Vector3, b: Vector3) -> String:
	var d := b - a
	var flat := Vector2(d.x, d.z).length()
	return "%.2f м (ширина X %.2f, длина Y %.2f, высота %.2f, по земле %.2f)" % [d.length(), absf(d.x), absf(d.z), absf(d.y), flat]


func _ruler_update() -> void:
	var im: ImmediateMesh = ruler_mesh.mesh
	im.clear_surfaces()
	for c in ruler_root.get_children():
		c.queue_free()
	if ruler_pts.is_empty():
		ruler_info.text = "Линейка: нажмите первую точку"
		return
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	var total := 0.0
	for k in ruler_pts.size():
		var p: Vector3 = ruler_pts[k]
		im.surface_add_vertex(p)
		im.surface_add_vertex(p + Vector3(0, 2.0, 0))
		if k > 0:
			var q: Vector3 = ruler_pts[k - 1]
			im.surface_add_vertex(q)
			im.surface_add_vertex(p)
			var c1 := Vector3(p.x, q.y, q.z)
			var c2 := Vector3(p.x, q.y, p.z)
			im.surface_add_vertex(q)
			im.surface_add_vertex(c1)
			im.surface_add_vertex(c1)
			im.surface_add_vertex(c2)
			im.surface_add_vertex(c2)
			im.surface_add_vertex(p)
			total += q.distance_to(p)
			var lab := Label3D.new()
			lab.text = "%.2f м" % q.distance_to(p)
			lab.billboard = BaseMaterial3D.BILLBOARD_ENABLED
			lab.fixed_size = true
			lab.pixel_size = 0.0012
			lab.no_depth_test = true
			lab.modulate = Color(1, 1, 0.3)
			lab.outline_size = 8
			lab.position = (q + p) * 0.5 + Vector3(0, 0.5, 0)
			ruler_root.add_child(lab)
	im.surface_end()
	if ruler_pts.size() == 1:
		ruler_info.text = "Точка 1 есть. Нажмите вторую"
	else:
		var last: Vector3 = ruler_pts.back()
		var prev: Vector3 = ruler_pts[ruler_pts.size() - 2]
		ruler_info.text = "Последний: " + _seg_text(prev, last)
		if ruler_pts.size() > 2:
			ruler_info.text += "\nВсего: %.2f м" % total


# ---------- трассировка дороги ----------
## Инструмент измерения и отметки маршрута. Геометрию карты не меняет: рисует только линию поверх.

const TraceMath := preload("res://trace_math.gd")

var trace_mode := false
var trace_pts: Array = []          # отметки А, Б, 3...: точки на поверхности (оси Godot)
var trace_legs: Array = []         # по участку между соседними отметками: {"mode", "pts", "warn"}
var trace_models := {}             # номера моделей дорог, на которые ставили отметки
var trace_mats := {}               # текстуры дороги: узнаём по нажатиям и по названиям (road, asphalt...)
const TRACE_WORDS := ["road", "asf", "asph", "polos", "higway", "highway", "doroga", "дорог", "hiway", "tarmac"]
var trace_edit := "end"            # end - в конец, insert - вставить, move - сдвинуть, delete - удалить
var trace_pick := -1               # отметка, выбранная для сдвига
var trace_auto := true             # искать путь по кускам дороги, а не по прямой
var trace_pretty := false
var trace_report: Dictionary = {}
var trace_path: Array = []
var trace_anchor_at: Array = []
var trace_width_used := 0.0
var trace_bar := PanelContainer.new()
var trace_info := Label.new()
var trace_buttons := {}
var trace_line := MeshInstance3D.new()
var trace_edge := MeshInstance3D.new()
var trace_root := Node3D.new()
var trace_report_dialog := AcceptDialog.new()
var trace_card := PanelContainer.new()
var trace_card_label := Label.new()
var trace_profile := Control.new()
var trace_pretty_bar := HBoxContainer.new()
var trace_hidden: Array = []
var trace_layer: CanvasLayer


func _build_trace_ui(layer: CanvasLayer) -> void:
	trace_layer = layer
	trace_bar.visible = false
	trace_bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	trace_bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	trace_bar.position.y = 56
	var col := VBoxContainer.new()
	trace_bar.add_child(col)
	trace_info.text = "Трассировка: нажмите начальную точку А на дороге"
	trace_info.add_theme_font_size_override("font_size", 16)
	trace_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	trace_info.custom_minimum_size = Vector2(380, 0)
	col.add_child(trace_info)
	var row1 := HBoxContainer.new()
	col.add_child(row1)
	for item in [["end", "В конец"], ["insert", "Вставить"], ["move", "Сдвинуть"], ["delete", "Удалить"]]:
		var b := _button(row1, item[1], _trace_set_edit.bind(item[0]))
		b.toggle_mode = true
		trace_buttons[item[0]] = b
	var row2 := HBoxContainer.new()
	col.add_child(row2)
	var auto_b := _button(row2, "По дороге", _trace_toggle_auto)
	trace_buttons["auto"] = auto_b
	_button(row2, "Назад", _trace_undo)
	_button(row2, "Вся трасса", _trace_frame)
	_button(row2, "Завершить", _trace_finish)
	var row3 := HBoxContainer.new()
	col.add_child(row3)
	_button(row3, "Красиво", _trace_pretty_on)
	_button(row3, "Сохранить", _trace_save)
	_button(row3, "Открыть", _trace_open)
	_button(row3, "Выход", _toggle_trace)
	var row4 := HBoxContainer.new()
	col.add_child(row4)
	_button(row4, "Выгрузка ZIP", _trace_export_open)
	_button(row4, "Снимок сверху", _trace_shot_top)
	_button(row4, "Профиль", _trace_shot_profile)
	layer.add_child(trace_bar)
	_build_trace_export_ui(layer)
	_trace_set_edit("end")

	trace_report_dialog.title = "Отчёт по трассе"
	trace_report_dialog.dialog_autowrap = true
	trace_report_dialog.ok_button_text = "Продолжить трассу"
	trace_report_dialog.add_button("Сохранить", false, "save")
	trace_report_dialog.custom_action.connect(func(action: StringName):
		if action == &"save":
			_trace_save())
	ui.add_child(trace_report_dialog)

	# Режим для скриншотов: карточка с итогами и профилем высот.
	trace_card.visible = false
	trace_card.position = Vector2(16, 16)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.05, 0.07, 0.12, 0.82)
	style.set_corner_radius_all(14)
	style.content_margin_left = 16
	style.content_margin_right = 16
	style.content_margin_top = 12
	style.content_margin_bottom = 12
	trace_card.add_theme_stylebox_override("panel", style)
	var card_col := VBoxContainer.new()
	trace_card.add_child(card_col)
	trace_card_label.add_theme_font_size_override("font_size", 20)
	card_col.add_child(trace_card_label)
	trace_profile.custom_minimum_size = Vector2(380, 110)
	trace_profile.draw.connect(_trace_draw_profile)
	card_col.add_child(trace_profile)
	layer.add_child(trace_card)
	trace_pretty_bar.visible = false
	trace_pretty_bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	trace_pretty_bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	trace_pretty_bar.position.y -= 80
	_button(trace_pretty_bar, "Скриншот", _trace_shot)
	_button(trace_pretty_bar, "Карточка", func(): trace_card.visible = not trace_card.visible)
	_button(trace_pretty_bar, "Вся трасса", _trace_frame)
	_button(trace_pretty_bar, "Назад", _trace_pretty_off)
	layer.add_child(trace_pretty_bar)

	var line_mat := StandardMaterial3D.new()
	line_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	line_mat.vertex_color_use_as_albedo = true
	line_mat.no_depth_test = true
	line_mat.render_priority = 20
	line_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	trace_line.material_override = line_mat
	var edge_mat := line_mat.duplicate()
	edge_mat.render_priority = 10
	trace_edge.material_override = edge_mat
	add_child(trace_edge)
	add_child(trace_line)
	add_child(trace_root)
	trace_line.visible = false
	trace_edge.visible = false


func _trace_set_edit(mode: String) -> void:
	trace_edit = mode
	trace_pick = -1
	for key in ["end", "insert", "move", "delete"]:
		if trace_buttons.has(key):
			trace_buttons[key].button_pressed = key == mode
	var hint := {"end": "Нажимайте точки вдоль дороги: трасса продолжится от последней отметки",
		"insert": "Нажмите на дорогу рядом с линией: новая отметка встанет внутрь трассы",
		"move": "Нажмите отметку, затем новое место для неё",
		"delete": "Нажмите отметку, чтобы убрать её"}
	if trace_info and trace_mode:
		_trace_info_update(hint[mode])


func _trace_toggle_auto() -> void:
	trace_auto = not trace_auto
	trace_buttons["auto"].text = "По дороге" if trace_auto else "Прямо"
	_say("Новые участки: " + ("ищу путь по кускам дороги, повторяю изгибы" if trace_auto else "по прямой между отметками, высота по земле"))


func _toggle_trace() -> void:
	trace_mode = not trace_mode
	trace_bar.visible = trace_mode
	if trace_mode:
		if ruler_mode:
			_toggle_ruler()
		if road_mode:
			_road_cancel()
		if part_mode:
			_part_end()
		trace_line.visible = not trace_path.is_empty()
		trace_edge.visible = trace_line.visible
		trace_root.visible = true
		_trace_info_update("Трассировка: нажмите начальную точку А на дороге")
	else:
		trace_pick = -1
		if trace_pretty:
			_trace_pretty_off()
		trace_line.visible = false
		trace_edge.visible = false
		trace_root.visible = false


func _trace_clear() -> void:
	trace_pts = []
	trace_legs = []
	trace_models = {}
	trace_mats = {}
	trace_pick = -1
	trace_path = []
	trace_report = {}
	_trace_rebuild_view()


func _trace_info_update(extra := "") -> void:
	var t := ""
	if trace_pts.size() >= 2:
		t = "Трасса: %s, отметок %d, поворотов %d" % [TraceMath.meters(trace_report.get("length", 0.0)), trace_pts.size(), trace_report.get("turns", []).size()]
	elif trace_pts.size() == 1:
		t = "Отметка А есть. Нажмите следующую точку по ходу дороги"
	else:
		t = "Трассировка: нажмите начальную точку А на дороге"
	trace_info.text = t + ("\n" + extra if extra != "" else "")


## Точка на поверхности под пальцем и номер объекта.
func _trace_surface(screen: Vector2) -> Dictionary:
	var origin := camera.project_ray_origin(screen)
	var direction := camera.project_ray_normal(screen)
	var best := -1.0
	var best_i := -1
	for i in nodes.size():
		var d := _hit(i, screen)
		if d >= 0.0 and (best < 0.0 or d < best):
			best = d
			best_i = i
	if best_i < 0:
		return {}
	return {"p": origin + direction * best, "i": best_i}


func _trace_anchor_near(screen: Vector2, radius := 40.0) -> int:
	var best := -1
	var best_d := radius
	for k in trace_pts.size():
		var p: Vector3 = trace_pts[k]
		if camera.is_position_behind(p):
			continue
		var d := camera.unproject_position(p).distance_to(screen)
		if d < best_d:
			best_d = d
			best = k
	return best


## Номер участка, к линии которого ближе всего палец (в пикселях), или -1.
func _trace_leg_near(screen: Vector2, radius := 28.0) -> int:
	var best := -1
	var best_d := radius
	for k in trace_legs.size():
		var pts: Array = trace_legs[k].pts
		var step := maxi(1, pts.size() / 200)
		var prev := Vector2.ZERO
		var have := false
		for j in range(0, pts.size(), step):
			var p: Vector3 = pts[j]
			if camera.is_position_behind(p):
				have = false
				continue
			var s := camera.unproject_position(p)
			if have:
				var d := _dist_to_segment(screen, prev, s)
				if d < best_d:
					best_d = d
					best = k
			prev = s
			have = true
	return best


static func _dist_to_segment(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var len2 := ab.length_squared()
	if len2 < 0.0001:
		return p.distance_to(a)
	return p.distance_to(a + ab * clampf((p - a).dot(ab) / len2, 0.0, 1.0))


func _trace_tap(screen: Vector2) -> void:
	if trace_pretty:
		return
	match trace_edit:
		"delete":
			var k := _trace_anchor_near(screen)
			if k < 0:
				_say("Нажмите прямо на отметку")
				return
			_trace_remove(k)
			return
		"move":
			if trace_pick < 0:
				trace_pick = _trace_anchor_near(screen)
				if trace_pick < 0:
					_say("Сначала нажмите отметку, которую двигаем")
				else:
					_say("Отметка %s выбрана: нажмите новое место" % TraceMath.label(trace_pick))
				_trace_rebuild_view()
				return
	var hit := _trace_surface(screen)
	if hit.is_empty():
		_say("Мимо: здесь нет поверхности (возможно, модели ещё не загрузились)")
		return
	var point: Vector3 = hit.p
	if hit.i >= 0 and objects[hit.i].model >= 0:
		trace_models[objects[hit.i].model] = true
	if trace_edit != "move" or trace_pick >= 0:
		_trace_learn_surface(hit.i, screen)
	match trace_edit:
		"move":
			_trace_move(trace_pick, point)
			trace_pick = -1
		"insert":
			var leg := _trace_leg_near(screen)
			if leg < 0:
				_say("Нажмите рядом с линией трассы, чтобы вставить отметку в неё")
				return
			_trace_insert(leg + 1, point)
		_:
			_trace_append(point)


func _trace_append(point: Vector3) -> void:
	trace_pts.append(point)
	if trace_pts.size() > 1:
		trace_legs.append(_trace_leg(trace_pts[trace_pts.size() - 2], point))
	_trace_changed()


func _trace_insert(at: int, point: Vector3) -> void:
	trace_pts.insert(at, point)
	trace_legs[at - 1] = _trace_leg(trace_pts[at - 1], point)
	trace_legs.insert(at, _trace_leg(point, trace_pts[at + 1]))
	_trace_changed()


func _trace_move(k: int, point: Vector3) -> void:
	trace_pts[k] = point
	if k > 0:
		trace_legs[k - 1] = _trace_leg(trace_pts[k - 1], point)
	if k < trace_legs.size():
		trace_legs[k] = _trace_leg(point, trace_pts[k + 1])
	_trace_changed()


func _trace_remove(k: int) -> void:
	if trace_pts.size() == 1:
		_trace_clear()
		_trace_info_update()
		return
	if k == 0:
		trace_legs.remove_at(0)
	elif k == trace_pts.size() - 1:
		trace_legs.remove_at(k - 1)
	else:
		trace_legs[k - 1] = _trace_leg(trace_pts[k - 1], trace_pts[k + 1])
		trace_legs.remove_at(k)
	trace_pts.remove_at(k)
	_trace_changed()


func _trace_undo() -> void:
	if trace_pts.is_empty():
		return
	_trace_remove(trace_pts.size() - 1)


## Склеивает участки, считает отчёт и перерисовывает линию.
func _trace_changed() -> void:
	trace_path = []
	trace_anchor_at = []
	var modes: Array = []
	for k in trace_legs.size():
		var pts: Array = trace_legs[k].pts
		if k == 0:
			trace_anchor_at.append(0)
			trace_path.append_array(pts)
		else:
			trace_path.append_array(pts.slice(1))
		trace_anchor_at.append(trace_path.size() - 1)
		var text: String = trace_legs[k].mode
		if trace_legs[k].warn > 0:
			text += ", нет поверхности в %d точках" % trace_legs[k].warn
		modes.append(text)
	trace_report = TraceMath.report(trace_path, trace_anchor_at, modes) if trace_path.size() > 1 else {}
	_trace_rebuild_view()
	var problems := 0
	for leg in trace_legs:
		problems += leg.warn
	var extra := ""
	if not trace_legs.is_empty() and trace_legs.back().mode == "по прямой" and trace_auto:
		extra = "Путь по дороге между этими отметками не найден: линия по прямой. Добавьте точки ближе."
	elif problems > 0:
		extra = "Местами нет земли под линией: модели не загружены или дыра в карте"
	_trace_info_update(extra)
	_remember_trace()


func _remember_trace() -> void:
	autosave_needed = autosave_needed or not objects.is_empty()


# ---------- прокладка участка по дороге и рельефу ----------

## Участок между отметками: путь по кускам дороги (изгибы), потом высота по земле через каждый метр.
func _trace_leg(a: Vector3, b: Vector3) -> Dictionary:
	var span := TraceMath.flat_dist(a, b)
	var margin := maxf(40.0, span * 0.3)
	var lo := Vector2(minf(a.x, b.x) - margin, minf(a.z, b.z) - margin)
	var hi := Vector2(maxf(a.x, b.x) + margin, maxf(a.z, b.z) + margin)
	# Кандидаты: объекты, попадающие в коридор вокруг участка.
	var around: Array = []
	var boxes := {}
	for i in nodes.size():
		var node: Node3D = nodes[i]
		if not node.visible:
			continue
		var wb: AABB = node.global_transform * _bounds(node)
		if wb.end.x < lo.x or wb.position.x > hi.x or wb.end.z < lo.y or wb.position.z > hi.y:
			continue
		around.append(i)
		boxes[i] = wb
	var mode := "по прямой"
	var line: Array = [a, b]
	var from_surface := false
	if trace_auto and span > 1.0:
		# 1) по самой поверхности дороги (одна большая модель или много кусков)
		var rastered: Variant = _trace_raster_route(a, b, around, lo, hi)
		if rastered != null:
			line = rastered
			mode = "по дороге"
			from_surface = true
		else:
			# 2) по соединённым кускам дороги
			var found: Variant = _trace_route(around, boxes, a, b, false)
			mode = "по дороге (куски)"
			if found == null:
				found = _trace_route(around, boxes, a, b, true)
				mode = "по дороге (широкий поиск)"
			if found != null:
				line = TraceMath.centerline(a, found, b)
			else:
				mode = "по прямой"
	var shaped: Array = TraceMath.smooth(line, 2 if not from_surface else 4) if line.size() > 2 else line
	var step := maxf(1.0, TraceMath.length_flat(shaped) / 4000.0)
	var samples := TraceMath.resample(shaped, step)
	var sampler := _trace_sampler(around, boxes)
	var warn := 0
	var y := a.y
	for k in samples.size():
		var p: Vector3 = samples[k]
		var h := _trace_height(sampler, p.x, p.z, y + 2.5, true)
		if h == -INF:
			h = _trace_height(sampler, p.x, p.z, y + 2.5, false)
		if h == -INF:
			warn += 1
			h = y
		y = h
		samples[k] = Vector3(p.x, h, p.z)
	return {"mode": mode, "pts": samples, "warn": warn}


func _trace_is_road_key(key: String) -> bool:
	if key == "":
		return false
	if trace_mats.has(key):
		return true
	var low := key.to_lower()
	for word in TRACE_WORDS:
		if low.contains(word):
			return true
	return false


## По каждой поверхности модели отдельное треугольное дерево: так узнаём, какая текстура под пальцем.
func _trace_surface_tris(mesh: Mesh) -> Array:
	if mesh.has_meta("trace_tris"):
		return mesh.get_meta("trace_tris")
	var list: Array = []
	for si in mesh.get_surface_count():
		var one := ArrayMesh.new()
		one.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, mesh.surface_get_arrays(si))
		list.append(one.generate_triangle_mesh())
	mesh.set_meta("trace_tris", list)
	return list


## Запоминает текстуру поверхности под нажатием как «дорога».
func _trace_learn_surface(index: int, screen: Vector2) -> void:
	if index < 0:
		return
	var origin := camera.project_ray_origin(screen)
	var direction := camera.project_ray_normal(screen)
	var best := INF
	var key := ""
	for mi in _meshes_of(nodes[index]):
		if mi.has_meta("placeholder") or mi.mesh == null:
			continue
		var local: Transform3D = mi.global_transform.affine_inverse()
		var tris := _trace_surface_tris(mi.mesh)
		for si in tris.size():
			if tris[si] == null:
				continue
			var found: Dictionary = (tris[si] as TriangleMesh).intersect_ray(local * origin, (local.basis * direction).normalized())
			if found.is_empty():
				continue
			var d := origin.distance_to(mi.global_transform * (found.position as Vector3))
			if d < best:
				best = d
				key = _mat_key(mi.mesh.surface_get_material(si))
	if key != "":
		trace_mats[key] = true


## Дорожные треугольники рядом, растром на сетке; на нём ищем путь по середине дороги.
func _trace_raster_route(a: Vector3, b: Vector3, around: Array, lo: Vector2, hi: Vector2) -> Variant:
	var cell := clampf(maxf(hi.x - lo.x, hi.y - lo.y) / 380.0, 1.0, 4.0)
	var w := int(ceil((hi.x - lo.x) / cell))
	var h := int(ceil((hi.y - lo.y) / cell))
	while w * h > 160000:
		cell *= 1.25
		w = int(ceil((hi.x - lo.x) / cell))
		h = int(ceil((hi.y - lo.y) / cell))
	var mask := PackedByteArray()
	mask.resize(w * h)
	var level := PackedFloat32Array()
	level.resize(w * h)
	var covered := 0
	for i in around:
		for mi in _meshes_of(nodes[i]):
			if mi.has_meta("placeholder") or mi.mesh == null:
				continue
			var mesh: Mesh = mi.mesh
			for si in mesh.get_surface_count():
				if not _trace_is_road_key(_mat_key(mesh.surface_get_material(si))):
					continue
				var data := _trace_surface_data(mesh, si)
				if data.is_empty():
					continue
				var world: PackedVector3Array = mi.global_transform * (data[0] as PackedVector3Array)
				covered += _trace_rasterize(world, data[1], lo, cell, w, h, mask, level)
	if covered == 0:
		return null
	var from := TraceMath.snap_cell(mask, w, h, int((a.x - lo.x) / cell), int((a.z - lo.y) / cell), int(6.0 / cell) + 1)
	var to := TraceMath.snap_cell(mask, w, h, int((b.x - lo.x) / cell), int((b.z - lo.y) / cell), int(6.0 / cell) + 1)
	if from < 0 or to < 0:
		return null
	var edge := TraceMath.edge_distance(mask, w, h)
	var cells := TraceMath.astar(mask, level, w, h, cell, from, to, edge)
	if cells.is_empty():
		return null
	var poly: Array = []
	for ci in cells:
		poly.append(Vector3(lo.x + (ci % w + 0.5) * cell, level[ci], lo.y + (ci / w + 0.5) * cell))
	poly = TraceMath.simplify(poly, cell * 0.9)
	# Начало и конец точно в отметках: ближайшие к ним клетки отбрасываем.
	var out: Array = [a]
	for pt in poly:
		if out.size() == 1 and TraceMath.flat_dist(pt, a) < cell * 1.5:
			continue
		out.append(pt)
	while out.size() > 1 and TraceMath.flat_dist(out.back(), b) < cell * 1.5:
		out.pop_back()
	out.append(b)
	if out.size() < 2:
		return null
	return out


func _trace_surface_data(mesh: Mesh, si: int) -> Array:
	var key := "trace_s%d" % si
	if mesh.has_meta(key):
		return mesh.get_meta(key)
	var arrays := mesh.surface_get_arrays(si)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var idx = arrays[Mesh.ARRAY_INDEX]
	var indices := PackedInt32Array()
	if idx is PackedInt32Array and idx.size() > 0:
		indices = idx
	else:
		indices.resize(verts.size())
		for k in verts.size():
			indices[k] = k
	var data: Array = [verts, indices]
	mesh.set_meta(key, data)
	return data


## Закрашивает клетки под горизонтальными треугольниками; возвращает число закрашенных.
func _trace_rasterize(world: PackedVector3Array, indices: PackedInt32Array, lo: Vector2, cell: float, w: int, h: int, mask: PackedByteArray, level: PackedFloat32Array) -> int:
	var hi_x := lo.x + w * cell
	var hi_z := lo.y + h * cell
	var count := 0
	for t in range(0, indices.size() - 2, 3):
		var p0 := world[indices[t]]
		var p1 := world[indices[t + 1]]
		var p2 := world[indices[t + 2]]
		var min_x := minf(p0.x, minf(p1.x, p2.x))
		var max_x := maxf(p0.x, maxf(p1.x, p2.x))
		var min_z := minf(p0.z, minf(p1.z, p2.z))
		var max_z := maxf(p0.z, maxf(p1.z, p2.z))
		if max_x < lo.x or min_x > hi_x or max_z < lo.y or min_z > hi_z:
			continue
		var normal := (p1 - p0).cross(p2 - p0)
		var nl := normal.length()
		if nl < 0.000001 or absf(normal.y) < 0.35 * nl:
			continue   # стенки и бордюры не дорога
		var inv := 1.0 / ((p1.z - p2.z) * (p0.x - p2.x) + (p2.x - p1.x) * (p0.z - p2.z))
		var ix0 := clampi(int(floor((min_x - lo.x) / cell)), 0, w - 1)
		var ix1 := clampi(int(floor((max_x - lo.x) / cell)), 0, w - 1)
		var iz0 := clampi(int(floor((min_z - lo.y) / cell)), 0, h - 1)
		var iz1 := clampi(int(floor((max_z - lo.y) / cell)), 0, h - 1)
		for iz in range(iz0, iz1 + 1):
			var pz := lo.y + (iz + 0.5) * cell
			for ix in range(ix0, ix1 + 1):
				var px := lo.x + (ix + 0.5) * cell
				var l0 := ((p1.z - p2.z) * (px - p2.x) + (p2.x - p1.x) * (pz - p2.z)) * inv
				var l1 := ((p2.z - p0.z) * (px - p2.x) + (p0.x - p2.x) * (pz - p2.z)) * inv
				var l2 := 1.0 - l0 - l1
				if l0 < -0.001 or l1 < -0.001 or l2 < -0.001:
					continue
				var y := l0 * p0.y + l1 * p1.y + l2 * p2.y
				var at := iz * w + ix
				if mask[at] == 0:
					mask[at] = 1
					level[at] = y
					count += 1
				elif y > level[at]:
					level[at] = y
	return count


func _trace_is_road(i: int) -> bool:
	var o: Dictionary = objects[i]
	return o.has("road") or trace_models.has(o.model)


## Куски дороги рядом: сначала модели отмеченных точек, при неудаче любые плоские объекты.
func _trace_route(around: Array, boxes: Dictionary, a: Vector3, b: Vector3, wide: bool) -> Variant:
	var list: Array = []
	for i in around:
		var wb: AABB = boxes[i]
		var longest := maxf(wb.size.x, wb.size.z)
		if longest < 2.0 or wb.size.y > (3.0 if wide else 10.0) or _trace_placeholder(nodes[i]):
			continue
		if not wide and not _trace_is_road(i):
			continue
		list.append(wb)
	if list.size() > 2500:
		return null
	return TraceMath.route(list, a, b, 1.0)


func _trace_placeholder(node: Node3D) -> bool:
	for mi in _meshes_of(node):
		if not mi.has_meta("placeholder"):
			return false
	return true


## Быстрый поиск высоты: сетка по плану, меши и их треугольники запоминаются на время участка.
func _trace_sampler(around: Array, boxes: Dictionary) -> Dictionary:
	var cell := 16.0
	var all := {}
	var road := {}
	var meshes := {}
	for i in around:
		var parts: Array = []
		for mi in _meshes_of(nodes[i]):
			if mi.has_meta("placeholder"):
				continue
			var tri = mi.mesh.get_meta("tri") if mi.mesh.has_meta("tri") else null
			if tri == null:
				tri = mi.mesh.generate_triangle_mesh()
				mi.mesh.set_meta("tri", tri)
			if tri != null:
				parts.append([mi.global_transform.affine_inverse(), mi.global_transform, tri])
		if parts.is_empty():
			continue
		meshes[i] = parts
		var wb: AABB = boxes[i]
		var is_road := _trace_is_road(i)
		for cx in range(int(floor(wb.position.x / cell)), int(floor(wb.end.x / cell)) + 1):
			for cz in range(int(floor(wb.position.z / cell)), int(floor(wb.end.z / cell)) + 1):
				var key := Vector2i(cx, cz)
				if not all.has(key):
					all[key] = []
				all[key].append(i)
				if is_road:
					if not road.has(key):
						road[key] = []
					road[key].append(i)
	return {"cell": cell, "all": all, "road": road, "meshes": meshes, "boxes": boxes}


## Верхняя поверхность ниже from_y под точкой (x, z); -INF, если нет.
func _trace_height(sampler: Dictionary, x: float, z: float, from_y: float, only_road: bool) -> float:
	var key := Vector2i(int(floor(x / sampler.cell)), int(floor(z / sampler.cell)))
	var grid: Dictionary = sampler.road if only_road else sampler.all
	if not grid.has(key):
		return -INF
	var best := -INF
	var origin := Vector3(x, from_y, z)
	for i in grid[key]:
		var wb: AABB = sampler.boxes[i]
		if x < wb.position.x or x > wb.end.x or z < wb.position.z or z > wb.end.z or wb.position.y > from_y:
			continue
		for part in sampler.meshes[i]:
			var inverse: Transform3D = part[0]
			var found: Dictionary = (part[2] as TriangleMesh).intersect_ray(inverse * origin, (inverse.basis * Vector3.DOWN).normalized())
			if not found.is_empty():
				var world: Transform3D = part[1]
				var yy: float = (world * (found.position as Vector3)).y
				if yy <= from_y + 0.001:
					best = maxf(best, yy)
	return best


# ---------- отрисовка линии и отметок ----------

func _trace_width() -> float:
	return clampf(distance * 0.012, 0.5, 10.0) * (1.8 if trace_pretty else 1.0)


func _trace_rebuild_view() -> void:
	for c in trace_root.get_children():
		c.queue_free()
	trace_width_used = _trace_width()
	if trace_path.size() < 2:
		trace_line.mesh = null
		trace_edge.mesh = null
	else:
		var w := trace_width_used
		var colors := TraceMath.gradient(trace_path.size()) if trace_pretty else PackedColorArray()
		if colors.is_empty():
			colors.resize(trace_path.size())
			colors.fill(Color(1.0, 0.2, 0.55))
		var main_arrays: Array = TraceMath.ribbon(trace_path, w, 0.2, colors)
		var edge_colors := PackedColorArray()
		edge_colors.resize(trace_path.size())
		edge_colors.fill(Color(1, 1, 1))
		var edge_arrays: Array = TraceMath.ribbon(trace_path, w * 1.6, 0.15, edge_colors)
		trace_line.mesh = _trace_mesh(main_arrays)
		trace_edge.mesh = _trace_mesh(edge_arrays)
		trace_line.visible = trace_mode
		trace_edge.visible = trace_mode
	var w2 := _trace_width()
	for k in trace_pts.size():
		var p: Vector3 = trace_pts[k]
		var sphere := MeshInstance3D.new()
		var mesh := SphereMesh.new()
		mesh.radius = w2 * 1.3
		mesh.height = w2 * 2.6
		sphere.mesh = mesh
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.no_depth_test = true
		m.render_priority = 30
		var first := k == 0
		var last := k == trace_pts.size() - 1 and k > 0
		m.albedo_color = Color(0.2, 0.95, 0.35) if first else (Color(1.0, 0.2, 0.2) if last else Color(1.0, 0.9, 0.2))
		if k == trace_pick:
			m.albedo_color = Color(1, 1, 1)
		sphere.material_override = m
		sphere.position = p + Vector3(0, 0.3, 0)
		trace_root.add_child(sphere)
		var label := Label3D.new()
		label.text = TraceMath.label(k)
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.fixed_size = true
		label.no_depth_test = true
		label.pixel_size = 0.0016 if trace_pretty else 0.0013
		label.modulate = Color(1, 1, 1)
		label.outline_size = 12
		label.outline_modulate = Color(0, 0, 0)
		label.render_priority = 40
		label.position = p + Vector3(0, w2 * 3.2 + 1.0, 0)
		trace_root.add_child(label)
	if trace_pretty and trace_path.size() > 1:
		_trace_milestones()


func _trace_mesh(arrays: Array) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var data: Array = []
	data.resize(Mesh.ARRAY_MAX)
	data[Mesh.ARRAY_VERTEX] = arrays[0]
	data[Mesh.ARRAY_NORMAL] = arrays[1]
	data[Mesh.ARRAY_COLOR] = arrays[2]
	data[Mesh.ARRAY_INDEX] = arrays[3]
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data)
	return mesh


## Подписи расстояния вдоль трассы для красивого вида.
func _trace_milestones() -> void:
	var total: float = trace_report.get("length", 0.0)
	var every := 100.0 if total <= 2000.0 else (500.0 if total <= 10000.0 else 1000.0)
	var cum := TraceMath.cumulative(trace_path)
	var next := every
	for i in trace_path.size():
		if cum[i] >= next and next < total - every * 0.3:
			var label := Label3D.new()
			label.text = ("%d м" % next) if next < 1000.0 else ("%.1f км" % (next / 1000.0))
			label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
			label.fixed_size = true
			label.no_depth_test = true
			label.pixel_size = 0.0012
			label.modulate = Color(1, 1, 0.6)
			label.outline_size = 10
			label.outline_modulate = Color(0, 0, 0)
			label.render_priority = 40
			label.position = (trace_path[i] as Vector3) + Vector3(0, _trace_width() * 1.6 + 0.8, 0)
			trace_root.add_child(label)
			next += every


func _trace_frame() -> void:
	if trace_path.size() < 2:
		_say("Трасса ещё не проложена")
		return
	var box := AABB(trace_path[0], Vector3.ZERO)
	for p in trace_path:
		box = box.expand(p)
	target = box.get_center()
	distance = clampf(maxf(box.size.x, box.size.z) * 1.1 + 20.0, 30.0, 9000.0)
	_view(yaw, -PI / 2.0)
	_update_camera()


# ---------- отчёт ----------

func _trace_names() -> Array:
	var out: Array = []
	for k in trace_pts.size():
		out.append(TraceMath.label(k))
	return out


func _trace_text() -> String:
	if trace_report.is_empty():
		return "Трасса не проложена: поставьте хотя бы две отметки."
	var text := TraceMath.report_text(trace_report, _trace_names())
	text += "\nЛиния только измеряет и отмечает: геометрия дороги и земли не менялась."
	return text


func _trace_finish() -> void:
	if trace_report.is_empty():
		_say("Поставьте хотя бы две отметки")
		return
	touches.clear()
	trace_report_dialog.dialog_text = _trace_text()
	trace_report_dialog.popup_centered(Vector2i(760, 620))


# ---------- сохранение и открытие ----------

func _trace_save() -> void:
	if trace_report.is_empty():
		_say("Нечего сохранять: поставьте хотя бы две отметки")
		return
	_ask_file(true, ["json"], _trace_save_to, "trace.json")


func _trace_save_to(path: String) -> void:
	var json := TraceMath.to_json(trace_pts, trace_legs.map(func(leg): return leg.mode), trace_path, trace_report, _trace_names())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		_say("Не удалось записать " + path)
		return
	f.store_string(json)
	f.close()
	var report_path := path.get_basename() + "_report.txt"
	var t := FileAccess.open(report_path, FileAccess.WRITE)
	if t:
		t.store_string(_trace_text())
		t.close()
	_say("Трасса сохранена: %s и отчёт %s" % [path.get_file(), report_path.get_file()])


func _trace_open() -> void:
	_ask_file(false, ["*.json"], _trace_open_from)


func _trace_open_from(path: String) -> void:
	var data = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (data is Dictionary) or not data.has("myrza_trace"):
		_say("Это не файл трассы")
		return
	_trace_clear()
	for a in data.anchors:
		var p := Vector3(a[0], a[1], a[2])
		_trace_append(p)
	_trace_frame()
	_say("Трасса открыта: можно продолжать с последней отметки")


# ---------- красивый вид и скриншот ----------

func _trace_pretty_on() -> void:
	if trace_path.size() < 2:
		_say("Сначала проложите трассу: нужны две отметки")
		return
	trace_pretty = true
	_update_gizmo()
	trace_hidden = []
	for c in ui.get_children():
		if c is Control and c.visible:
			c.visible = false
			trace_hidden.append(c)
	for c in trace_layer.get_children():
		if c is Control and c != ui and c.visible and c != trace_card and c != trace_pretty_bar:
			c.visible = false
			trace_hidden.append(c)
	grid.visible = false
	trace_card.visible = true
	trace_pretty_bar.visible = true
	_trace_fill_card()
	_trace_frame()
	_trace_rebuild_view()


func _trace_pretty_off() -> void:
	trace_pretty = false
	_update_gizmo()
	for c in trace_hidden:
		if is_instance_valid(c):
			c.visible = true
	trace_hidden = []
	grid.visible = true
	trace_card.visible = false
	trace_pretty_bar.visible = false
	trace_bar.visible = trace_mode
	_trace_rebuild_view()


func _trace_fill_card() -> void:
	var r := trace_report
	var names := _trace_names()
	var text := "Трасса %s → %s\n" % [names[0], names.back()]
	text += "Длина: %s\n" % TraceMath.meters(r.length)
	text += "Поворотов: %d\n" % r.turns.size()
	text += "Высота: от %.0f до %.0f м, перепад %.0f м\n" % [r.min, r.max, r.max - r.min]
	text += "Подъём %.0f м, спуск %.0f м, макс. уклон %.0f%%" % [r.up, r.down, r.max_slope]
	trace_card_label.text = text
	trace_profile.queue_redraw()


## Профиль высот: по горизонтали расстояние, по вертикали высота; отметки и повороты.
func _trace_draw_profile() -> void:
	if trace_path.size() < 2 or trace_report.is_empty():
		return
	var size := trace_profile.size
	var cum := TraceMath.cumulative(trace_path)
	var heights := TraceMath.smooth_heights(trace_path)
	var total := cum[cum.size() - 1]
	var lo: float = trace_report.min
	var span := maxf(trace_report.max - lo, 1.0)
	var pad := 6.0
	var pts := PackedVector2Array()
	for i in trace_path.size():
		pts.append(Vector2(pad + (size.x - pad * 2.0) * cum[i] / maxf(total, 0.01), size.y - pad - (size.y - pad * 2.0) * (heights[i] - lo) / span))
	var fill := PackedVector2Array(pts)
	fill.append(Vector2(pts[pts.size() - 1].x, size.y - pad))
	fill.append(Vector2(pts[0].x, size.y - pad))
	trace_profile.draw_colored_polygon(fill, Color(1.0, 0.3, 0.55, 0.25))
	trace_profile.draw_polyline(pts, Color(1.0, 0.45, 0.65), 2.5, true)
	for k in trace_anchor_at.size():
		var x: float = pts[trace_anchor_at[k]].x
		trace_profile.draw_line(Vector2(x, pad), Vector2(x, size.y - pad), Color(1, 1, 1, 0.5), 1.0)
		trace_profile.draw_string(ThemeDB.fallback_font, Vector2(x + 3, pad + 12), TraceMath.label(k), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(1, 1, 1))


func _trace_shot() -> void:
	trace_pretty_bar.visible = false
	await get_tree().process_frame
	await get_tree().process_frame
	var image := get_viewport().get_texture().get_image()
	trace_pretty_bar.visible = trace_pretty
	if image == null or image.get_width() == 0:
		_say("Не удалось снять экран")
		return
	_ask_file(true, ["png"], func(path: String):
		var error := image.save_png(path)
		_say(("Скриншот сохранён: " + path) if error == OK else "Не удалось сохранить скриншот"), "trace.png")


# ---------- выгрузка трассы: таблицы, полоса рельефа, meta.json, снимки ----------

var trace_export_dialog := ConfirmationDialog.new()
var trace_export_step := OptionButton.new()
var trace_export_width := SpinBox.new()
var trace_export_files: Dictionary = {}
var trace_overlay := Control.new()
var trace_overlay_text := ""
var trace_busy := false


func _build_trace_export_ui(layer: CanvasLayer) -> void:
	trace_export_dialog.title = "Выгрузка трассы (ZIP)"
	trace_export_dialog.ok_button_text = "Выгрузить"
	var col := VBoxContainer.new()
	var l1 := Label.new()
	l1.text = "Шаг точек в таблице:"
	col.add_child(l1)
	trace_export_step.add_item("каждый 1 м")
	trace_export_step.add_item("каждые 2 м")
	col.add_child(trace_export_step)
	var l2 := Label.new()
	l2.text = "Ширина полосы рельефа вдоль трассы, м:"
	col.add_child(l2)
	trace_export_width.min_value = 10
	trace_export_width.max_value = 100
	trace_export_width.step = 2
	trace_export_width.value = 40
	col.add_child(trace_export_width)
	var l3 := Label.new()
	l3.text = "В ZIP: таблица точек (CSV, JSON), А и Б с азимутом, meta.json, полоса рельефа (GLB, CSV), отчёт, README с осями, снимок сверху и профиль высот."
	l3.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l3.custom_minimum_size = Vector2(420, 0)
	col.add_child(l3)
	trace_export_dialog.add_child(col)
	trace_export_dialog.confirmed.connect(_trace_export_run)
	ui.add_child(trace_export_dialog)
	trace_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	trace_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	trace_overlay.visible = false
	trace_overlay.draw.connect(_trace_draw_overlay)
	layer.add_child(trace_overlay)
	_build_trace_preview_ui()


func _trace_export_open() -> void:
	if trace_report.is_empty():
		_say("Сначала проложите трассу: нужны две отметки")
		return
	touches.clear()
	trace_export_dialog.popup_centered()


## А и Б: координаты игры, азимут, rot.z для замены.
func _trace_ab() -> Dictionary:
	var a: Vector3 = trace_path[0]
	var b: Vector3 = trace_path.back()
	var cum := TraceMath.cumulative(trace_path)
	var ahead: Vector3 = trace_path[mini(trace_path.size() - 1, _trace_index_at(cum, 20.0))]
	var behind: Vector3 = trace_path[maxi(0, _trace_index_at(cum, cum[cum.size() - 1] - 20.0))]
	var ga := TraceMath.gta(a)
	var gb := TraceMath.gta(b)
	return {"a": [ga.x, ga.y, ga.z], "b": [gb.x, gb.y, gb.z],
		"azimuth_a_to_b_deg": TraceMath.azimuth(a, b), "start_heading_deg": TraceMath.azimuth(a, ahead),
		"end_heading_deg": TraceMath.azimuth(behind, b), "rot_z_deg": TraceMath.rot_z(a, b),
		"chord_m": TraceMath.flat_dist(a, b), "dz_m": b.y - a.y, "gta_axes": "x восток, y север, z вверх; азимут 0=север по часовой"}


func _trace_index_at(cum: PackedFloat32Array, dist: float) -> int:
	for i in cum.size():
		if cum[i] >= dist:
			return i
	return cum.size() - 1


## Дороги и земля под путём отдельно: быстрый поиск высоты по поверхностям.
func _trace_sampler2(lo: Vector2, hi: Vector2, skip_index := -1, min_extent := 0.0) -> Dictionary:
	var cell := 16.0
	var grid := {}
	var meshes := {}
	var boxes := {}
	for i in nodes.size():
		if i == skip_index:
			continue
		var node: Node3D = nodes[i]
		if not node.visible:
			continue
		var wb: AABB = node.global_transform * _bounds(node)
		if wb.end.x < lo.x or wb.position.x > hi.x or wb.end.z < lo.y or wb.position.z > hi.y:
			continue
		if min_extent > 0.0 and maxf(wb.size.x, wb.size.z) < min_extent:
			continue
		var whole_road: bool = i < objects.size() and objects[i].model >= 0 and trace_models.has(objects[i].model)
		var parts: Array = []
		for mi in _meshes_of(node):
			if mi.has_meta("placeholder") or mi.mesh == null:
				continue
			var tris := _trace_surface_tris(mi.mesh)
			var inverse: Transform3D = mi.global_transform.affine_inverse()
			for si in tris.size():
				if tris[si] == null:
					continue
				var road := whole_road or _trace_is_road_key(_mat_key(mi.mesh.surface_get_material(si)))
				parts.append([inverse, mi.global_transform, tris[si], road])
		if parts.is_empty():
			continue
		meshes[i] = parts
		boxes[i] = wb
		for cx in range(int(floor(wb.position.x / cell)), int(floor(wb.end.x / cell)) + 1):
			for cz in range(int(floor(wb.position.z / cell)), int(floor(wb.end.z / cell)) + 1):
				var key := Vector2i(cx, cz)
				if not grid.has(key):
					grid[key] = []
				grid[key].append(i)
	return {"cell": cell, "grid": grid, "meshes": meshes, "boxes": boxes}


## kind: 0 любая поверхность, 1 только земля (без дороги), 2 только дорога. NAN, если нет.
func _trace_h2(s: Dictionary, x: float, z: float, from_y: float, kind: int, flat_only := false) -> float:
	var key := Vector2i(int(floor(x / s.cell)), int(floor(z / s.cell)))
	if not s.grid.has(key):
		return NAN
	var best := -INF
	var origin := Vector3(x, from_y, z)
	for i in s.grid[key]:
		var wb: AABB = s.boxes[i]
		if x < wb.position.x or x > wb.end.x or z < wb.position.z or z > wb.end.z or wb.position.y > from_y:
			continue
		for part in s.meshes[i]:
			if kind == 1 and part[3]:
				continue
			if kind == 2 and not part[3]:
				continue
			var inverse: Transform3D = part[0]
			var world: Transform3D = part[1]
			var ray_from := origin
			for attempt in (4 if flat_only else 1):
				var found: Dictionary = (part[2] as TriangleMesh).intersect_ray(inverse * ray_from, (inverse.basis * Vector3.DOWN).normalized())
				if found.is_empty():
					break
				var hit_world: Vector3 = world * (found.position as Vector3)
				var yy: float = hit_world.y
				if flat_only:
					# Стены, столбы, борта: вертикальные грани не считаем землёй, ищем ниже.
					var nrm: Vector3 = (world.basis * (found.normal as Vector3)).normalized()
					if absf(nrm.y) < 0.35:
						ray_from = Vector3(x, yy - 0.03, z)
						continue
				if yy <= from_y + 0.001:
					best = maxf(best, yy)
				break
	return best if best > -INF else NAN


func _trace_bounds2() -> Array:
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for p in trace_path:
		lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.z))
		hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.z))
	return [lo, hi]


func _trace_export_run() -> void:
	if trace_busy:
		return
	trace_busy = true
	_say("Готовлю выгрузку трассы...")
	await get_tree().process_frame
	await get_tree().process_frame
	var step := 1.0 if trace_export_step.selected == 0 else 2.0
	var files := await _trace_export_build(step, trace_export_width.value, true)
	trace_busy = false
	if files.is_empty():
		return
	trace_export_files = files
	_ask_file(true, ["zip"], _trace_export_write, "trace_export.zip")


## Собирает все файлы выгрузки: имя -> байты. images=false пропускает снимки (для проверок без экрана).
func _trace_export_build(step: float, width: float, images: bool) -> Dictionary:
	if trace_path.size() < 2:
		return {}
	var box := _trace_bounds2()
	var pad := width * 0.5 + 24.0
	var sampler := _trace_sampler2(box[0] - Vector2(pad, pad), box[1] + Vector2(pad, pad))
	var ab := _trace_ab()
	var a: Vector3 = trace_path[0]
	var b: Vector3 = trace_path.back()
	var rz: float = ab.rot_z_deg
	var stations := TraceMath.stations(trace_path, step)
	var cum := TraceMath.cumulative(trace_path)
	var flat_cum := PackedFloat32Array()
	var run := 0.0
	for i in trace_path.size():
		if i > 0:
			run += TraceMath.flat_dist(trace_path[i], trace_path[i - 1])
		flat_cum.append(run)
	var slope10 := TraceMath.slope_series(trace_path, 10.0)
	var slope20 := TraceMath.slope_series(trace_path, 20.0)
	var rows: Array = []
	var station_points: Array = []
	for st in stations:
		station_points.append(st.p)
	var csv := "dist_surface_m,dist_flat_m,x,y,z,road_z,ground_z,on_road,slope10_pct,slope20_pct,azimuth_deg,local_x,local_y,local_z\n"
	var json_rows: Array = []
	var misses := 0
	for k in stations.size():
		var st: Dictionary = stations[k]
		var p: Vector3 = st.p
		var road := _trace_h2(sampler, p.x, p.z, p.y + 0.6, 2)
		var ground := _trace_h2(sampler, p.x, p.z, p.y + 2.5, 1)
		if is_nan(ground):
			misses += 1
		var at := 0
		var lo_i := 0
		var hi_i := flat_cum.size() - 1
		while lo_i < hi_i:
			var mid: int = (lo_i + hi_i) / 2
			if flat_cum[mid] < st.flat:
				lo_i = mid + 1
			else:
				hi_i = mid
		at = lo_i
		var look: Vector3 = station_points[mini(k + 1, station_points.size() - 1)]
		var back: Vector3 = station_points[maxi(k - 1, 0)]
		var heading := TraceMath.azimuth(back, look) if back.distance_to(look) > 0.01 else 0.0
		var g := TraceMath.gta(p)
		var local := TraceMath.local_of(p, a, rz)
		local.z = p.y - a.y
		var row := {"dist_surface_m": st.surf, "dist_flat_m": st.flat, "x": g.x, "y": g.y, "z": g.z, "road_z": road, "ground_z": ground,
			"on_road": 0 if is_nan(road) else 1, "slope10_pct": slope10[at], "slope20_pct": slope20[at], "azimuth_deg": heading,
			"local_x": local.x, "local_y": local.y, "local_z": local.z}
		rows.append(row)
		csv += "%s,%s,%s,%s,%s,%s,%s,%d,%s,%s,%s,%s,%s,%s\n" % [TraceMath.num(st.surf, 2), TraceMath.num(st.flat, 2), TraceMath.num(g.x, 2), TraceMath.num(g.y, 2), TraceMath.num(g.z, 3),
			TraceMath.num(road, 3), TraceMath.num(ground, 3), row.on_road, TraceMath.num(slope10[at], 2), TraceMath.num(slope20[at], 2), TraceMath.num(heading, 1),
			TraceMath.num(local.x, 3), TraceMath.num(local.y, 3), TraceMath.num(local.z, 3)]
		var jr := {}
		for key in row:
			jr[key] = null if (row[key] is float and is_nan(row[key])) else row[key]
		json_rows.append(jr)
	var files := {}
	files["trace_points.csv"] = csv.to_utf8_buffer()
	files["trace_points.json"] = JSON.stringify({"coordinates": "игра: x восток, y север, z вверх, метры", "step_m": step, "points": json_rows}, "\t").to_utf8_buffer()
	var strip := _trace_strip(sampler, stations, width, step)
	files["terrain_strip.csv"] = strip.csv.to_utf8_buffer()
	if strip.has("glb"):
		files["terrain_strip.glb"] = strip.glb
	var meta := {"myrza_object": 1, "single": true, "count": 1, "model": -1,
		"pos": ab.a, "rot": [0.0, 0.0, rz], "scale": 1.0,
		"trace": {"a": ab.a, "b": ab.b, "azimuth_a_to_b_deg": ab.azimuth_a_to_b_deg, "length_surface_m": trace_report.length,
			"length_flat_m": trace_report.flat, "road_axis_in_model": "+Y",
			"origin": "начало модели (0,0,0) = точка А; pos.z = высота поверхности дороги в А, верх дороги в модели делайте на z = 0",
			"rot_z_meaning": "поворот против часовой сверху, градусы; rot.z = -азимут; +Y модели смотрит от А к Б"}}
	files["meta.json"] = JSON.stringify(meta, "\t").to_utf8_buffer()
	files["A_B.json"] = JSON.stringify(ab, "\t").to_utf8_buffer()
	var text := _trace_text() + "\n" + _trace_how_text(ab)
	files["report.txt"] = text.to_utf8_buffer()
	files["README_AXES.md"] = TraceMath.readme().to_utf8_buffer()
	files["trace.json"] = TraceMath.to_json(trace_pts, trace_legs.map(func(leg): return leg.mode), trace_path, trace_report, _trace_names()).to_utf8_buffer()
	if misses > 0:
		files["WARNING.txt"] = ("Для %d точек из %d не найдена земля без дороги (ground_z пусто). Модели рядом могли не загрузиться: приблизьтесь к трассе, подождите и выгрузите заново." % [misses, stations.size()]).to_utf8_buffer()
	if images and DisplayServer.get_name() != "headless":
		var top := await _trace_capture_top()
		if top:
			files["top_view.png"] = top.save_png_to_buffer()
		var prof := await _trace_render_profile(rows, ab)
		if prof:
			files["profile.png"] = prof.save_png_to_buffer()
	return files


## Полоса рельефа: сетка вдоль трассы и поперёк (шаг поперёк 1 м), земля и верхняя поверхность.
func _trace_strip(sampler: Dictionary, stations: Array, width: float, step: float) -> Dictionary:
	var half := int(round(width * 0.5))
	var cols := half * 2 + 1
	var csv := "s_m,t_m,x,y,z,ground_z,surface_z,filled\n"
	var ground_grid: Array = []
	var surface_grid: Array = []
	var points: Array = []
	for st in stations:
		points.append(st.p)
	var xz_grid: Array = []
	var rows := mini(stations.size(), 3000)
	for k in rows:
		var st: Dictionary = stations[k]
		var p: Vector3 = st.p
		var right := TraceMath.right_of(points, k)
		var gz := PackedFloat32Array()
		var sz := PackedFloat32Array()
		gz.resize(cols)
		sz.resize(cols)
		gz.fill(NAN)
		sz.fill(NAN)
		var centre_g := _trace_h2(sampler, p.x, p.z, p.y + 2.5, 1)
		gz[half] = centre_g
		sz[half] = p.y
		for dir in [-1, 1]:
			var prev_g := centre_g if not is_nan(centre_g) else p.y
			var prev_s := p.y
			for j in range(1, half + 1):
				var q := p + right * float(dir * j)
				var hg := _trace_h2(sampler, q.x, q.z, prev_g + 2.5, 1)
				if not is_nan(hg):
					prev_g = hg
				var hs := _trace_h2(sampler, q.x, q.z, prev_s + 2.5, 0)
				if not is_nan(hs):
					prev_s = hs
				gz[half + dir * j] = hg
				sz[half + dir * j] = hs
		var filled := TraceMath.fill_gaps(gz)
		TraceMath.fill_gaps(sz)
		ground_grid.append(gz)
		surface_grid.append(sz)
		var line_xz: Array = []
		for j in cols:
			var offset := float(j - half)
			var q := p + right * offset
			line_xz.append(q)
			var g := TraceMath.gta(Vector3(q.x, gz[j], q.z))
			csv += "%s,%s,%s,%s,%s,%s,%s,%d\n" % [TraceMath.num(st.flat, 2), TraceMath.num(offset, 1), TraceMath.num(g.x, 2), TraceMath.num(g.y, 2),
				TraceMath.num(g.z, 3), TraceMath.num(gz[j], 3), TraceMath.num(sz[j], 3), filled[j]]
		xz_grid.append(line_xz)
	var out := {"csv": csv}
	var root := Node3D.new()
	for layer in [["ground", ground_grid, Color(0.55, 0.45, 0.3)], ["surface", surface_grid, Color(0.5, 0.55, 0.6)]]:
		var tool := SurfaceTool.new()
		tool.begin(Mesh.PRIMITIVE_TRIANGLES)
		var grid: Array = layer[1]
		var added := 0
		for k in range(grid.size() - 1):
			for j in range(cols - 1):
				var h00: float = grid[k][j]
				var h01: float = grid[k][j + 1]
				var h10: float = grid[k + 1][j]
				var h11: float = grid[k + 1][j + 1]
				if is_nan(h00) or is_nan(h01) or is_nan(h10) or is_nan(h11):
					continue
				var p00: Vector3 = xz_grid[k][j]
				var p01: Vector3 = xz_grid[k][j + 1]
				var p10: Vector3 = xz_grid[k + 1][j]
				var p11: Vector3 = xz_grid[k + 1][j + 1]
				var v00 := Vector3(p00.x, h00, p00.z)
				var v01 := Vector3(p01.x, h01, p01.z)
				var v10 := Vector3(p10.x, h10, p10.z)
				var v11 := Vector3(p11.x, h11, p11.z)
				for v in [v00, v10, v01, v01, v10, v11]:
					tool.add_vertex(v)
				added += 1
		if added == 0:
			continue
		tool.generate_normals()
		var instance := MeshInstance3D.new()
		instance.name = layer[0]
		instance.mesh = tool.commit()
		var m := StandardMaterial3D.new()
		m.albedo_color = layer[2]
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		instance.mesh.surface_set_material(0, m)
		root.add_child(instance)
	if root.get_child_count() > 0:
		var tmp := "user://trace_strip_tmp.glb"
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		add_child(root)
		if doc.append_from_scene(root, state) == OK and doc.write_to_filesystem(state, tmp) == OK:
			out["glb"] = FileAccess.get_file_as_bytes(tmp)
			DirAccess.remove_absolute(tmp)
		root.queue_free()
	else:
		root.free()
	return out


func _trace_how_text(ab: Dictionary) -> String:
	var t := "Точки А и Б (координаты игры: x восток, y север, z вверх):\n"
	t += "А: x %.2f, y %.2f, z %.2f\n" % [ab.a[0], ab.a[1], ab.a[2]]
	t += "Б: x %.2f, y %.2f, z %.2f\n" % [ab.b[0], ab.b[1], ab.b[2]]
	t += "Азимут А→Б по прямой: %.1f° (0 север, 90 восток, по часовой), rot.z для объекта: %.1f°\n" % [ab.azimuth_a_to_b_deg, ab.rot_z_deg]
	t += "Направление в начале: %.1f°, в конце: %.1f°. По прямой А-Б: %.1f м, перепад высоты %+.1f м\n" % [ab.start_heading_deg, ab.end_heading_deg, ab.chord_m, ab.dz_m]
	t += "\nКак считается: длина показана и по поверхности (3D, шаг ~1 м), и по горизонтали (сверху).\n"
	t += "Уклон: разность высот на окне 10 м (и 20 м), делённая на длину окна по горизонтали; высоты сглажены по 3 точкам.\n"
	t += "Самый крутой уклон по окну 10 м: %.1f%%, по окну 20 м: %.1f%%.\n" % [trace_report.max_slope, trace_report.get("max_slope20", 0.0)]
	t += "Высота линии: с дороги (дорожная текстура или модели отмеченных точек), где дороги нет - с земли. В таблице отдельно road_z и ground_z.\n"
	return t


func _trace_export_write(path: String) -> void:
	path = _zip_name(path, "trace")
	var packer := ZIPPacker.new()
	if packer.open(path) != OK:
		_say("Не удалось создать файл: " + path)
		return
	for name in trace_export_files:
		packer.start_file(name)
		packer.write_file(trace_export_files[name])
		packer.close_file()
	packer.close()
	var copy_note := ""
	var copy_dir := BACKUP_DIR.get_base_dir().path_join("objects")
	if OS.get_name() == "Android" and DirAccess.make_dir_recursive_absolute(copy_dir) == OK:
		var copy_path := copy_dir.path_join(path.get_file())
		if DirAccess.copy_absolute(path, copy_path) == OK:
			copy_note = "\nКопия: " + copy_path
	_say("Выгрузка трассы: %s (%d файлов)%s" % [path, trace_export_files.size(), copy_note])
	trace_export_files = {}


func _trace_hide_ui() -> Array:
	var hidden: Array = []
	for c in ui.get_children():
		if c is Control and c.visible:
			c.visible = false
			hidden.append(c)
	for c in trace_layer.get_children():
		if c is Control and c != ui and c != trace_overlay and c.visible:
			c.visible = false
			hidden.append(c)
	return hidden


## Вид строго сверху: без перспективы, север вверху, масштабная линейка и стрелка севера.
func _trace_capture_top() -> Image:
	if trace_path.size() < 2:
		return null
	var saved := {"target": target, "distance": distance, "yaw": yaw, "pitch": pitch, "projection": camera.projection}
	var hidden := _trace_hide_ui()
	grid.visible = false
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	var box := _trace_bounds2()
	var view := get_viewport().get_visible_rect().size
	var need_h: float = (box[1].y - box[0].y) * 1.3 + 30.0
	var need_w: float = (box[1].x - box[0].x) * 1.3 + 30.0
	var size := maxf(need_h, need_w * view.y / view.x)
	var mid: Vector2 = (box[0] + box[1]) * 0.5
	target = Vector3(mid.x, (trace_report.min + trace_report.max) * 0.5, mid.y)
	distance = size / 0.9
	yaw = 0.0
	pitch = -PI / 2.0
	_update_camera()
	_trace_rebuild_view()
	trace_overlay_text = "Трасса: %s, перепад высот %.1f м" % [TraceMath.meters(trace_report.length), trace_report.max - trace_report.min]
	trace_overlay.visible = true
	trace_overlay.queue_redraw()
	for i in 4:
		await get_tree().process_frame
	var image := get_viewport().get_texture().get_image()
	trace_overlay.visible = false
	for c in hidden:
		if is_instance_valid(c):
			c.visible = true
	grid.visible = true
	camera.projection = saved.projection
	target = saved.target
	distance = saved.distance
	yaw = saved.yaw
	pitch = saved.pitch
	_update_camera()
	_trace_rebuild_view()
	return image


func _trace_draw_overlay() -> void:
	if not trace_overlay.visible:
		return
	var font := ThemeDB.fallback_font
	var view := trace_overlay.size
	var px_per_m := view.y / maxf(camera.size, 0.001)
	var length := 1.0
	for candidate in [1.0, 2.0, 5.0, 10.0, 20.0, 50.0, 100.0, 200.0, 500.0, 1000.0, 2000.0, 5000.0]:
		if candidate * px_per_m <= view.x * 0.3:
			length = candidate
	var bar := length * px_per_m
	var origin := Vector2(30, view.y - 50)
	trace_overlay.draw_rect(Rect2(origin - Vector2(10, 34), Vector2(bar + 20, 62)), Color(0, 0, 0, 0.55))
	trace_overlay.draw_line(origin, origin + Vector2(bar, 0), Color.WHITE, 4.0)
	trace_overlay.draw_line(origin - Vector2(0, 8), origin + Vector2(0, 8), Color.WHITE, 3.0)
	trace_overlay.draw_line(origin + Vector2(bar, -8), origin + Vector2(bar, 8), Color.WHITE, 3.0)
	trace_overlay.draw_line(origin + Vector2(bar * 0.5, -5), origin + Vector2(bar * 0.5, 5), Color.WHITE, 2.0)
	trace_overlay.draw_string(font, origin + Vector2(0, -14), "0", HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color.WHITE)
	trace_overlay.draw_string(font, origin + Vector2(bar - 6, -14), ("%d м" % length) if length < 1000.0 else ("%d км" % (length / 1000.0)), HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color.WHITE)
	# стрелка севера
	var c := Vector2(view.x - 56, 90)
	trace_overlay.draw_rect(Rect2(c - Vector2(38, 70), Vector2(76, 128)), Color(0, 0, 0, 0.55))
	trace_overlay.draw_colored_polygon(PackedVector2Array([c + Vector2(0, -52), c + Vector2(16, 14), c + Vector2(0, 4), c + Vector2(-16, 14)]), Color(1, 0.3, 0.3))
	trace_overlay.draw_string(font, c + Vector2(-9, 46), "С", HORIZONTAL_ALIGNMENT_LEFT, -1, 28, Color.WHITE)
	trace_overlay.draw_rect(Rect2(Vector2(16, 14), Vector2(font.get_string_size(trace_overlay_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 22).x + 20, 38)), Color(0, 0, 0, 0.55))
	trace_overlay.draw_string(font, Vector2(26, 42), trace_overlay_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 22, Color.WHITE)


static func _nice_step(span: float, count: int) -> float:
	var raw := span / maxf(count, 1)
	var magnitude := pow(10.0, floor(log(maxf(raw, 0.0001)) / log(10.0)))
	for m in [1.0, 2.0, 5.0, 10.0]:
		if raw <= m * magnitude:
			return m * magnitude
	return 10.0 * magnitude


## Профиль высот отдельной картинкой: по обеим осям метры, подписи и сетка.
func _trace_render_profile(rows: Array, ab: Dictionary) -> Image:
	var sv := SubViewport.new()
	sv.size = Vector2i(1600, 760)
	sv.transparent_bg = false
	sv.render_target_update_mode = SubViewport.UPDATE_ONCE
	var ctl := Control.new()
	ctl.size = Vector2(1600, 760)
	sv.add_child(ctl)
	ctl.draw.connect(_trace_draw_profile_big.bind(ctl, rows, ab))
	add_child(sv)
	ctl.queue_redraw()
	for i in 3:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var image := sv.get_texture().get_image()
	sv.queue_free()
	return image


func _trace_draw_profile_big(ctl: Control, rows: Array, ab: Dictionary) -> void:
	var font := ThemeDB.fallback_font
	var size := ctl.size
	ctl.draw_rect(Rect2(Vector2.ZERO, size), Color.WHITE)
	var left := 120.0
	var right := 40.0
	var top := 140.0
	var bottom := 90.0
	var plot := Rect2(left, top, size.x - left - right, size.y - top - bottom)
	var span_x := 1.0
	var lo := INF
	var hi := -INF
	for r in rows:
		span_x = maxf(span_x, r.dist_flat_m)
		for key in ["z", "road_z", "ground_z"]:
			var v: float = r[key]
			if not is_nan(v):
				lo = minf(lo, v)
				hi = maxf(hi, v)
	var pad := maxf((hi - lo) * 0.08, 0.5)
	lo -= pad
	hi += pad
	var sx := plot.size.x / span_x
	var sy := plot.size.y / (hi - lo)
	var xs := _nice_step(span_x, 10)
	var ys := _nice_step(hi - lo, 7)
	var grey := Color(0.82, 0.82, 0.82)
	var x := 0.0
	while x <= span_x + 0.001:
		var px := plot.position.x + x * sx
		ctl.draw_line(Vector2(px, plot.position.y), Vector2(px, plot.end.y), grey, 1.0)
		ctl.draw_string(font, Vector2(px - 24, plot.end.y + 30), "%d" % x if xs >= 1.0 else "%.1f" % x, HORIZONTAL_ALIGNMENT_LEFT, -1, 22, Color.BLACK)
		x += xs
	var y := ceilf(lo / ys) * ys
	while y <= hi:
		var py := plot.end.y - (y - lo) * sy
		ctl.draw_line(Vector2(plot.position.x, py), Vector2(plot.end.x, py), grey, 1.0)
		var shown := 0.0 if absf(y) < 0.0001 else y
		ctl.draw_string(font, Vector2(8, py + 8), ("%.0f" % shown) if ys >= 1.0 else ("%.1f" % shown), HORIZONTAL_ALIGNMENT_LEFT, -1, 22, Color.BLACK)
		y += ys
	ctl.draw_rect(plot, Color.BLACK, false, 2.0)
	for series in [["ground_z", Color(0.55, 0.38, 0.15), 3.0], ["road_z", Color(0.15, 0.15, 0.15), 3.0], ["z", Color(0.95, 0.15, 0.5), 4.0]]:
		var line := PackedVector2Array()
		for r in rows:
			var v: float = r[series[0]]
			if is_nan(v):
				if line.size() > 1:
					ctl.draw_polyline(line, series[1], series[2], true)
				line = PackedVector2Array()
				continue
			line.append(Vector2(plot.position.x + r.dist_flat_m * sx, plot.end.y - (v - lo) * sy))
		if line.size() > 1:
			ctl.draw_polyline(line, series[1], series[2], true)
	var run := 0.0
	var flat_at := PackedFloat32Array()
	for i in trace_path.size():
		if i > 0:
			run += TraceMath.flat_dist(trace_path[i], trace_path[i - 1])
		flat_at.append(run)
	for k in trace_anchor_at.size():
		var px := plot.position.x + flat_at[trace_anchor_at[k]] * sx
		ctl.draw_line(Vector2(px, plot.position.y), Vector2(px, plot.end.y), Color(0.2, 0.5, 1.0), 2.0)
		ctl.draw_string(font, Vector2(px - 8, plot.position.y - 10), TraceMath.label(k), HORIZONTAL_ALIGNMENT_LEFT, -1, 26, Color(0.1, 0.3, 0.9))
	ctl.draw_string(font, Vector2(left, 36), "Профиль высот трассы А → Б: длина %s, перепад %.1f м, самый крутой уклон %.1f%% (окно 10 м)" % [TraceMath.meters(trace_report.length), trace_report.max - trace_report.min, trace_report.max_slope], HORIZONTAL_ALIGNMENT_LEFT, -1, 26, Color.BLACK)
	ctl.draw_string(font, Vector2(left, 66), "Масштаб по вертикали ×%.1f относительно горизонтали (метры по обеим осям)" % (sy / sx), HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color(0.3, 0.3, 0.3))
	ctl.draw_string(font, Vector2(plot.position.x + plot.size.x * 0.5 - 200, size.y - 36), "Расстояние от А по горизонтали, м", HORIZONTAL_ALIGNMENT_LEFT, -1, 24, Color.BLACK)
	ctl.draw_string(font, Vector2(8, plot.position.y - 44), "Высота z, м", HORIZONTAL_ALIGNMENT_LEFT, -1, 24, Color.BLACK)
	var lx := plot.end.x - 640.0
	for item in [["линия трассы", Color(0.95, 0.15, 0.5)], ["дорога", Color(0.15, 0.15, 0.15)], ["земля без дороги", Color(0.55, 0.38, 0.15)]]:
		ctl.draw_line(Vector2(lx, 100), Vector2(lx + 30, 100), item[1], 4.0)
		ctl.draw_string(font, Vector2(lx + 36, 108), item[0], HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color.BLACK)
		lx += 36.0 + font.get_string_size(item[0], HORIZONTAL_ALIGNMENT_LEFT, -1, 20).x + 24.0


func _trace_shot_top() -> void:
	if trace_path.size() < 2 or DisplayServer.get_name() == "headless":
		_say("Сначала проложите трассу: нужны две отметки")
		return
	var image := await _trace_capture_top()
	_ask_file(true, ["png"], func(path: String):
		_say(("Снимок сверху сохранён: " + path) if image.save_png(path) == OK else "Не удалось сохранить снимок"), "trace_top.png")


func _trace_shot_profile() -> void:
	if trace_path.size() < 2 or DisplayServer.get_name() == "headless":
		_say("Сначала проложите трассу: нужны две отметки")
		return
	_say("Рисую профиль...")
	var box := _trace_bounds2()
	var pad := 30.0
	var sampler := _trace_sampler2(box[0] - Vector2(pad, pad), box[1] + Vector2(pad, pad))
	var rows: Array = []
	for st in TraceMath.stations(trace_path, 1.0):
		var p: Vector3 = st.p
		rows.append({"dist_flat_m": st.flat, "z": p.y, "road_z": _trace_h2(sampler, p.x, p.z, p.y + 0.6, 2), "ground_z": _trace_h2(sampler, p.x, p.z, p.y + 2.5, 1)})
	var image := await _trace_render_profile(rows, _trace_ab())
	_ask_file(true, ["png"], func(path: String):
		_say(("Профиль сохранён: " + path) if image.save_png(path) == OK else "Не удалось сохранить профиль"), "trace_profile.png")


# ---------- предпросмотр замены дороги: висит над землёй / уходит под землю ----------

var trace_preview_dialog := ConfirmationDialog.new()
var trace_preview_nodes: Array = []
var trace_preview_glb := ""
var trace_preview_meta := {}


func _build_trace_preview_ui() -> void:
	trace_preview_dialog.title = "Предпросмотр замены дороги"
	trace_preview_dialog.ok_button_text = "Поставить модель"
	trace_preview_dialog.cancel_button_text = "Отмена"
	trace_preview_dialog.dialog_autowrap = true
	trace_preview_dialog.confirmed.connect(func():
		_trace_preview_clear()
		_replace_with(trace_preview_glb, trace_preview_meta))
	trace_preview_dialog.canceled.connect(_trace_preview_clear)
	ui.add_child(trace_preview_dialog)


func _trace_preview_clear() -> void:
	for n in trace_preview_nodes:
		if is_instance_valid(n):
			n.queue_free()
	trace_preview_nodes = []


## Ставит новую модель по meta.json поверх карты, сверяет её верх с землёй и подсвечивает:
## оранжевый - дорога выше земли больше чем на 0.35 м (висит), красный - земля выше дороги (дорога под землёй).
func _trace_preview(glb: String, meta: Dictionary) -> void:
	_trace_preview_clear()
	trace_preview_glb = glb
	trace_preview_meta = meta
	var model := _load_glb(glb)
	if model == null:
		_say("Не удалось прочитать модель из GLB")
		return
	var holder := Node3D.new()
	add_child(holder)
	holder.add_child(model)
	var pos := Vector3(meta.pos[0], meta.pos[1], meta.pos[2])
	var rot := Vector3(meta.rot[0], meta.rot[1], meta.rot[2])
	holder.transform = Transform3D(_basis(rot).scaled_local(Vector3.ONE * float(meta.get("scale", 1.0))), _to_godot(pos))
	trace_preview_nodes.append(holder)
	var parts: Array = []
	var box := AABB()
	var have := false
	for mi in _meshes_of(holder):
		if mi.mesh == null:
			continue
		var tri: TriangleMesh = mi.mesh.generate_triangle_mesh()
		if tri == null:
			continue
		parts.append([mi.global_transform.affine_inverse(), mi.global_transform, tri])
		var wb: AABB = mi.global_transform * mi.mesh.get_aabb()
		box = wb if not have else box.merge(wb)
		have = true
	if not have:
		_say("В модели нет геометрии")
		_trace_preview_clear()
		return
	var step := 1.0
	while (box.size.x / step) * (box.size.z / step) > 40000.0:
		step *= 1.5
	var sampler := _trace_sampler2(Vector2(box.position.x - 2, box.position.z - 2), Vector2(box.end.x + 2, box.end.z + 2))
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var cells := 0
	var hang := 0
	var under := 0
	var worst_hang := 0.0
	var worst_under := 0.0
	var no_ground := 0
	var x := box.position.x + step * 0.5
	while x < box.end.x:
		var z := box.position.z + step * 0.5
		while z < box.end.z:
			var top := -INF
			var origin := Vector3(x, box.end.y + 1.0, z)
			for part in parts:
				var inverse: Transform3D = part[0]
				var found: Dictionary = (part[2] as TriangleMesh).intersect_ray(inverse * origin, (inverse.basis * Vector3.DOWN).normalized())
				if not found.is_empty():
					var world: Transform3D = part[1]
					top = maxf(top, (world * (found.position as Vector3)).y)
			if top > -INF:
				cells += 1
				var ground := _trace_h2(sampler, x, z, top + 6.0, 1)
				var color := Color(0.2, 0.9, 0.3, 0.35)
				if is_nan(ground):
					no_ground += 1
					color = Color(0.6, 0.6, 0.6, 0.3)
				else:
					var diff := top - ground
					if diff > 0.35:
						hang += 1
						worst_hang = maxf(worst_hang, diff)
						color = Color(1.0, 0.6, 0.0, 0.7)
					elif diff < -0.05:
						under += 1
						worst_under = minf(worst_under, diff)
						color = Color(1.0, 0.1, 0.1, 0.75)
				var h := step * 0.5
				var y := top + 0.12
				var corners := [Vector3(x - h, y, z - h), Vector3(x + h, y, z - h), Vector3(x + h, y, z + h), Vector3(x - h, y, z + h)]
				for idx in [0, 1, 2, 0, 2, 3]:
					tool.set_color(color)
					tool.add_vertex(corners[idx])
			z += step
		x += step
	if cells > 0:
		var overlay := MeshInstance3D.new()
		overlay.mesh = tool.commit()
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.vertex_color_use_as_albedo = true
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.no_depth_test = true
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		m.render_priority = 15
		overlay.material_override = m
		add_child(overlay)
		trace_preview_nodes.append(overlay)
	target = box.get_center()
	distance = clampf(maxf(box.size.x, box.size.z) * 1.1 + 20.0, 30.0, 9000.0)
	_update_camera()
	var text := "Новая дорога встала в точку А по meta.json (старая, если осталась на карте, не удалена).\n"
	text += "Проверено клеток модели: %d (шаг %.1f м).\n" % [cells, step]
	if cells > 0:
		text += "Висит над землёй (выше 0.35 м): %.1f%% клеток, самое большое %.2f м - оранжевое.\n" % [100.0 * hang / cells, worst_hang]
		text += "Под землёй (земля выше дороги): %.1f%% клеток, самое глубокое %.2f м - красное.\n" % [100.0 * under / cells, -worst_under]
		text += "Лежит на земле (в пределах допуска): %.1f%% - зелёное.\n" % (100.0 * (cells - hang - under - no_ground) / cells)
		if no_ground > 0:
			text += "Нет земли под моделью: %.1f%% клеток - серое (модели рядом не загружены или земли нет).\n" % (100.0 * no_ground / cells)
	else:
		text += "Модель не попала ни в одну клетку проверки.\n"
	text += "Землёй считается всё, кроме дороги (текстуры road/asphalt и то, на что вы нажимали при трассировке)."
	touches.clear()
	trace_preview_dialog.dialog_text = text
	trace_preview_dialog.popup_centered(Vector2i(620, 0))
	preview_stats = {"cells": cells, "hang": hang, "under": under, "worst_hang": worst_hang, "worst_under": worst_under, "no_ground": no_ground}


var preview_stats := {}
