extends Control

@export var player: Node3D
@export var layout_editor: LayoutEditor
@export var inventory_panel: InventoryPanel
@export var interact_distance := 10.0

const MENU_W := 190.0
const MENU_ROW := 30.0
var _menu_tag: FurnitureTag = null
var _menu_pos := Vector2.ZERO

var _locked := false

var hovered: Node = null:   # a FurnitureTag or an InteractTag
	set(value):
		hovered = value
		_sync_outline()

@export var box_outline := false   # true = the old 2D box instead of the mesh outline
@export var outline_color := Color(1.0, 0.9, 0.2)
@export var outline_width := 0.025   # in metres

var _outline_root: Node3D = null
var _outlined: Array[GeometryInstance3D] = []
var _outline_mat: ShaderMaterial = null

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var root := get_tree().current_scene
	if player == null:
		player = root.find_child("Player", true, false) as Node3D
	if layout_editor == null:
		layout_editor = root.find_child("ShopEditor", true, false) as LayoutEditor
	if inventory_panel == null:
		inventory_panel = root.find_child("InventoryPanel", true, false) as InventoryPanel
	if player == null or layout_editor == null or inventory_panel == null:
		push_error("FurnitureHover: could not find Player, ShopEditor and InventoryPanel nodes.")
		set_process(false)
		set_process_unhandled_input(false)
		return
	inventory_panel.all_closed.connect(_on_all_closed)
	for n in get_tree().get_nodes_in_group("furniture_tag"):
		var t := n as FurnitureTag
		print("TAG ", t.get_parent().name, "  script=", t.get_script().get_global_name(), "  aabb=", _world_aabb(t.get_parent() as Node3D))

func _process(_delta: float) -> void:
	if _menu_tag != null:
		if player.busy or layout_editor.editing or not is_instance_valid(_menu_tag):
			_close_menu()
		else:
			hovered = _menu_tag   # keeps the outline while the menu is open
			queue_redraw()
			return
	if _locked and not inventory_panel.has_windows():
		_locked = false
		player.busy = false
	if hovered != null and not is_instance_valid(hovered):
		hovered = null
		queue_redraw()
	var old := hovered
	var blocked: bool = layout_editor.editing or (player.busy and not _locked)
	var over_window := _over_ui()
	if blocked or over_window:
		hovered = null
	else:
		hovered = _pick()
	# For InteractTags (customer conversations), only show pointer if player is leaning
	if hovered is InteractTag:
		var target_node := (hovered as InteractTag).get_parent()
		# Check if this is a customer (has can_talk property) or a generic InteractTag (like open button)
		if target_node is Customer:
			var player_node := player as Node3D
			var is_leanting: bool = player_node != null and player_node.get("leaning") == true
			if not is_leanting:
				hovered = null
	if hovered != old:
		Input.set_default_cursor_shape(
			Input.CURSOR_POINTING_HAND if hovered != null else Input.CURSOR_ARROW)
	if hovered != old or hovered != null:
		queue_redraw()

func _over_ui() -> bool:
	if inventory_panel.blocks_point(inventory_panel.get_local_mouse_position()):
		return true
	var mp := get_viewport().get_mouse_position()
	for n in get_tree().get_nodes_in_group("ui_blocker"):
		if n.blocks_point(mp):
			return true
	return false

func _get_outline_material() -> ShaderMaterial:
	if _outline_mat == null:
		var sh := Shader.new()
		sh.code = """
shader_type spatial;
render_mode cull_front, unshaded;
uniform vec4 color : source_color = vec4(1.0, 0.9, 0.2, 1.0);
uniform float width = 0.025;
void vertex() {
	float s = length(MODEL_MATRIX[0].xyz);   // so the width is in metres even on a scaled model
	VERTEX += NORMAL * width / s;
}
void fragment() {
	ALBEDO = color.rgb;
}
"""
		_outline_mat = ShaderMaterial.new()
		_outline_mat.shader = sh
	_outline_mat.set_shader_parameter("color", outline_color)
	_outline_mat.set_shader_parameter("width", outline_width)
	return _outline_mat

# Outlines the meshes of whatever is hovered, and removes the outline from the previous one
func _sync_outline() -> void:
	var root: Node3D = null
	if not box_outline and hovered != null and is_instance_valid(hovered):
		root = hovered.get_parent() as Node3D
	if root == _outline_root:
		return
	for g in _outlined:
		if is_instance_valid(g):
			g.material_overlay = null
	_outlined.clear()
	_outline_root = root
	if root == null:
		return
	var mat := _get_outline_material()
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		if n is MeshInstance3D or n is CSGShape3D:
			var g := n as GeometryInstance3D
			g.material_overlay = mat
			_outlined.append(g)

func _unhandled_input(event: InputEvent) -> void:
	if _menu_tag != null:
		_menu_input(event)
		return
	if hovered == null:
		return
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT:
			var target := hovered
			hovered = null
			Input.set_default_cursor_shape(Input.CURSOR_ARROW)
			queue_redraw()
			if target is FurnitureTag:
				if (target as FurnitureTag).is_openable():
					_locked = true
					player.busy = true
					inventory_panel.open_furniture(target as FurnitureTag)
			elif target is InteractTag:
				(target as InteractTag).interact()
			get_viewport().set_input_as_handled()
		elif event.button_index == MOUSE_BUTTON_RIGHT and hovered is FurnitureTag and (hovered as FurnitureTag).movable:
			_menu_tag = hovered as FurnitureTag
			var mp := get_local_mouse_position()
			_menu_pos = Vector2(clampf(mp.x, 0.0, size.x - MENU_W), clampf(mp.y, 0.0, size.y - MENU_ROW * 2.0))
			queue_redraw()
			get_viewport().set_input_as_handled()

func _menu_options() -> Array:
	var why := ""
	if layout_editor.locked:
		why = "shop is open"
	elif not inventory_panel.can_carry_box():
		why = "hands full"
	var can_use := _menu_tag.is_openable()
	return [
		{"id": "use", "on": can_use, "label": "Use" if can_use else "Use (nothing to use)"},
		{"id": "pack", "on": why == "", "label": "Pack up" if why == "" else "Pack up (%s)" % why},
	]

func _menu_hit(p: Vector2, count: int) -> int:
	for i in count:
		if Rect2(_menu_pos + Vector2(0, i * MENU_ROW), Vector2(MENU_W, MENU_ROW)).has_point(p):
			return i
	return -1

func _close_menu() -> void:
	_menu_tag = null
	queue_redraw()

func _menu_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		_close_menu()
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed:
		var opts := _menu_options()
		var i := _menu_hit(get_local_mouse_position(), opts.size())
		var tag := _menu_tag
		_close_menu()
		if event.button_index == MOUSE_BUTTON_LEFT and i >= 0 and opts[i]["on"]:
			_run_option(str(opts[i]["id"]), tag)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion:
		queue_redraw()

func _run_option(id: String, tag: FurnitureTag) -> void:
	if not is_instance_valid(tag):
		return
	hovered = null
	if id == "use":
		_locked = true
		player.busy = true
		inventory_panel.open_furniture(tag)
	elif id == "pack":
		if inventory_panel.carry_two_handed(tag.make_packed_item()):
			tag.pack_away()

func _draw_menu() -> void:
	if _menu_tag == null:
		return
	var font := ThemeDB.fallback_font
	var opts := _menu_options()
	var mp := get_local_mouse_position()
	var whole := Rect2(_menu_pos, Vector2(MENU_W, MENU_ROW * opts.size()))
	draw_rect(whole, Color(0.08, 0.08, 0.1, 0.95))
	for i in opts.size():
		var r := Rect2(_menu_pos + Vector2(0, i * MENU_ROW), Vector2(MENU_W, MENU_ROW))
		var on: bool = opts[i]["on"]
		if on and r.has_point(mp):
			draw_rect(r, Color(0.25, 0.28, 0.4))
		var col := Color.WHITE if on else Color(0.5, 0.5, 0.55)
		draw_string(font, r.position + Vector2(10, 20), str(opts[i]["label"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 16, col)
	draw_rect(whole, Color(0.45, 0.45, 0.55), false, 2.0)

func _on_all_closed() -> void:
	if _locked:
		_locked = false
		player.busy = false
	hovered = null
	Input.set_default_cursor_shape(Input.CURSOR_ARROW)
	queue_redraw()

func _ray_dist(body: Node3D, from: Vector3, dir: Vector3) -> float:
	var box := _world_aabb(body)
	if box.size == Vector3.ZERO:
		return -1.0
	var hit = box.intersects_ray(from, dir)
	if hit == null:
		return -1.0
	return from.distance_to(hit)

func _pick() -> Node:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return null
	var mp := get_viewport().get_mouse_position()
	var from := cam.project_ray_origin(mp)
	var dir := cam.project_ray_normal(mp)

	var best: Node = null
	var best_d := INF
	for node in get_tree().get_nodes_in_group("furniture_tag"):
		var tag := node as FurnitureTag
		if not tag.is_openable() and not tag.movable:
			continue
		var d := _ray_dist(tag.get_parent() as Node3D, from, dir)
		if d >= 0.0 and d < best_d and d <= interact_distance:
			best = tag
			best_d = d
	for node in get_tree().get_nodes_in_group("interact_tag"):
		var it := node as InteractTag
		if not it.enabled:
			continue
		var d := _ray_dist(it.get_parent() as Node3D, from, dir)
		if d >= 0.0 and d < best_d and d <= interact_distance:
			best = it
			best_d = d
	if best == null:
		return null
	if best is InteractTag and (best as InteractTag).ignore_walls:
		return best

	# Something solid (a wall) between the camera and the target blocks it
	var query := PhysicsRayQueryParameters3D.create(from, from + dir * (best_d - 0.05))
	if not cam.get_world_3d().direct_space_state.intersect_ray(query).is_empty():
		return null
	return best

func _world_aabb(root: Node3D) -> AABB:
	var result := AABB()
	var first := true
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		if n is VisualInstance3D and not n is Light3D and not n is Label3D:
			var v := n as VisualInstance3D
			var b: AABB = v.global_transform * v.get_aabb()
			if first:
				result = b
				first = false
			else:
				result = result.merge(b)
	return result

func _draw() -> void:
	_draw_menu()
	if hovered == null:
		return
	if box_outline:
		_draw_box()
	if hovered is InteractTag:
		_draw_prompt((hovered as InteractTag).prompt)

func _draw_box() -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var box := _world_aabb(hovered.get_parent() as Node3D)
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for i in 8:
		var corner := box.get_endpoint(i)
		if cam.is_position_behind(corner):
			return
		var sp := cam.unproject_position(corner)
		lo = Vector2(minf(lo.x, sp.x), minf(lo.y, sp.y))
		hi = Vector2(maxf(hi.x, sp.x), maxf(hi.y, sp.y))
	draw_rect(Rect2(lo, hi - lo).grow(3.0), Color(1, 0.9, 0.2, 0.9), false, 2.0)

func _draw_prompt(text: String) -> void:
	var font := ThemeDB.fallback_font
	var fs := 16
	var ts := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	var pad := Vector2(8, 4)
	var box := ts + pad * 2.0
	var pos := get_local_mouse_position() + Vector2(16, 20)
	pos.x = clampf(pos.x, 0.0, size.x - box.x)
	pos.y = clampf(pos.y, 0.0, size.y - box.y)
	draw_rect(Rect2(pos, box), Color(0, 0, 0, 0.85))
	draw_string(font, pos + pad + Vector2(0, font.get_ascent(fs)), text,
		HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color.WHITE)
