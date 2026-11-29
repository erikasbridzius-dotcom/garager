class_name ShopManager
extends Node

signal shop_opened
signal shop_closed

# CLOSED = ready to open, OPEN = customers coming, WAITING_CLOSE = last customer gone, shutter still open,
# NIGHT = shutter closed, furniture unlocked, waiting for the player to start the next day
enum State { CLOSED, OPENING, OPEN, WAITING_CLOSE, CLOSING, NIGHT, STARTING }

@export var shutter: Shutter
@export var entrance: Marker3D
@export var counter_spot: Marker3D
@export var open_button: InteractTag
@export var layout_editor: LayoutEditor
@export var customer_menu: CustomerMenu
@export var customers_per_day := 3
@export var arrival_delay := 2.0

signal customer_called

@export var call_button_pos := Vector3(3.85, 2.0, 2.9)   # on the shutter wall, beside the open button
@export var counter_pos := Vector3(3.85, 2.55, 2.9)   # directly above the call button

var call_tag: InteractTag
var counter_label: Label3D
var _waiting := -1   # customers still to come today; -1 = shop closed

var state := State.CLOSED
var day_card: DayCard

func _ready() -> void:
	var root := get_tree().current_scene
	if shutter == null:
		shutter = root.find_child("Shutter", true, false) as Shutter
	if entrance == null:
		entrance = root.find_child("Entrance", true, false) as Marker3D
	if counter_spot == null:
		counter_spot = root.find_child("CounterSpot", true, false) as Marker3D
	if open_button == null:
		open_button = root.find_child("OpenShopTag", true, false) as InteractTag
	if layout_editor == null:
		layout_editor = root.find_child("ShopEditor", true, false) as LayoutEditor
	if customer_menu == null:
		customer_menu = root.find_child("CustomerMenu", true, false) as CustomerMenu
	if shutter == null or entrance == null or counter_spot == null or open_button == null \
			or layout_editor == null or customer_menu == null:
		push_error("ShopManager: missing Shutter, Entrance, CounterSpot, OpenShopTag, ShopEditor or CustomerMenu.")
		return
	day_card = DayCard.new()
	add_child(day_card)
	_build_call_button()
	_build_counter()
	open_button.interacted.connect(_on_button)
	_set_state(State.CLOSED)

func _build_call_button() -> void:
	var level := open_button.get_parent().get_parent()
	var holder := Node3D.new()
	holder.name = "CallButton"
	holder.position = call_button_pos
	level.add_child(holder)
	var box := CSGBox3D.new()
	box.size = Vector3(0.15, 0.3, 0.3)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.2, 0.85, 0.5)
	mat.emission_enabled = true
	mat.emission = Color(0.1, 0.5, 0.25)
	box.material = mat
	holder.add_child(box)
	call_tag = InteractTag.new()
	call_tag.prompt = "Call next customer"
	call_tag.enabled = false
	call_tag.interacted.connect(func() -> void: customer_called.emit())
	holder.add_child(call_tag)

func _build_counter() -> void:
	var level := open_button.get_parent().get_parent()
	var holder := Node3D.new()
	holder.name = "CustomerCounter"
	holder.position = counter_pos
	level.add_child(holder)
	var box := CSGBox3D.new()
	box.size = Vector3(0.15, 0.3, 0.3)   # same size as the buttons
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.06, 0.07, 0.1)
	box.material = mat
	holder.add_child(box)
	counter_label = Label3D.new()
	counter_label.position = Vector3(-0.08, 0, 0)   # on the face that looks into the shop
	counter_label.rotation.y = -PI / 2.0
	counter_label.pixel_size = 0.005
	counter_label.font_size = 56
	counter_label.outline_size = 8
	counter_label.modulate = Color(0.3, 0.9, 1.0)
	holder.add_child(counter_label)
	_update_counter()

func _update_counter() -> void:
	counter_label.text = str(maxi(_waiting, 0))

# The button's prompt and availability follow the state
func _set_state(s: State) -> void:
	state = s
	match s:
		State.CLOSED:
			open_button.prompt = "Open shop"
			open_button.enabled = true
		State.WAITING_CLOSE:
			open_button.prompt = "Close shop"
			open_button.enabled = true
		State.NIGHT:
			open_button.prompt = "Start next day"
			open_button.enabled = true
		_:
			open_button.enabled = false

func _on_button() -> void:
	match state:
		State.CLOSED:
			await _open_shop()
		State.WAITING_CLOSE:
			await _close_shop()
		State.NIGHT:
			await _start_next_day()

func _open_shop() -> void:
	_set_state(State.OPENING)
	layout_editor.locked = true
	shutter.open()
	await shutter.finished
	_set_state(State.OPEN)
	shop_opened.emit()
	await _run_day()
	customer_menu.close_menu()
	_set_state(State.WAITING_CLOSE)  # shutter stays open until the player closes it

func _run_day() -> void:
	var queue: Array[CustomerData] = []
	for o in GameState.orders_due():
		queue.append(CustomerData.for_order(o))
	for i in customers_per_day:
		var d := CustomerData.new()
		d.roll()
		queue.append(d)
	for i in queue.size():
		_waiting = queue.size() - i
		_update_counter()
		call_tag.enabled = true          # wait for the player to call the next one
		await customer_called
		call_tag.enabled = false
		_waiting -= 1
		_update_counter()
		var c := Customer.new()
		c.data = queue[i]
		c.entrance_pos = entrance.global_position
		c.spot_pos = counter_spot.global_position
		c.clicked.connect(customer_menu.open)
		get_tree().current_scene.add_child(c)
		c.walk_in()
		await c.finished
	_waiting = 0
	_update_counter()

func _close_shop() -> void:
	_set_state(State.CLOSING)
	shutter.close()
	await shutter.finished
	_waiting = -1
	_update_counter()
	layout_editor.locked = false  # furniture can be moved now
	_set_state(State.NIGHT)
	shop_closed.emit()

func _start_next_day() -> void:
	_set_state(State.STARTING)
	GameState.next_day()  # new events are rolled and machines do their daily work
	var player := get_tree().current_scene.find_child("Player", true, false)
	if player != null:
		player.set("busy", true)
	var notes: Array = []
	if GameState.rent_paid_today > 0:
		notes.append({ "title": "Rent paid", "text": "- § %d" % GameState.rent_paid_today, "mult": 1.5 })
	await day_card.show_day(GameState.day, GameState.today_events + notes)
	if player != null:
		player.set("busy", false)
	_set_state(State.CLOSED)
