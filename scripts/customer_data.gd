class_name CustomerData
extends RefCounted

signal finished_business   # nothing left to buy or sell
signal dismissed           # the customer should leave now

const NAMES := ["Zero", "Kira", "Nyx", "Volt", "Jinx", "Rook", "Echo", "Mako", "Sable", "Hex", "Glitch", "Dax"]
const GREETINGS := ["Hey, got a minute?", "Anything good in stock?", "Hello there.", "Quiet night, huh?"]
const GRID_BIG := Vector2i(4, 3)  # the customer's inventory size, in big cells
const GRID_SUB := 4               # small cells per big cell, per side
const PRINT_DAYS := 3             # days until a print customer comes back
const RESTORE_DAYS := 2
const GRACE_DAYS := 2             # days after the due day that an order stays open
const WHOLESALE_DISCOUNT := 0.15  # off when you buy everything a customer sells

# "trader" = buys/sells, "print_offer" / "restore_offer" = asks for a job, "pickup" = returning for a job
var kind := "trader"
var role := ""                           # shown after the name: Thief, Supplier...
var greeting := ""                       # the bubble line when they arrive
var intro_text := ""                     # what they say in the dialogue (traders)
var offers_wholesale := false            # will sell everything in one go, at a discount
var offer: Dictionary = {}               # the job they propose (offer kinds)
var order: Dictionary = {}               # the job they come to collect (pickup)
var resolved_text := ""                  # set once the job/deal is settled: they only say goodbye

var display_name := "Customer"
var budget := 0                          # most they will spend
var pay_factor := 1.0                    # how generous they are compared to market value
var inventory: Array[Dictionary] = []    # items they carry, each with "for_sale" and "ask"
var traded := false
var note := ""                           # the status line shown under the budget

var _container: FurnitureTag = null

var wants_category := ""                 # the category of item they want ("" = any)
var wants_tags: Array = []               # qualities the item must have (empty = they don't care)
var wants_not: Array = []                # tags they refuse, e.g. "stolen" = clean goods only

var favour := 0   # market value given away above their budget (for faction rep later)

static var _razor_day := -1              # Razor visits at most once a day
const RAZOR_CHANCE := 0.12
var fence := false                       # buys stolen and illegal goods (Razor)

func has_wants() -> bool:
	return wants_category != "" or not wants_tags.is_empty()

func wants_text() -> String:
	var what := wants_category.capitalize() if wants_category != "" else "Anything"
	var q: Array[String] = []
	for t in wants_tags:
		q.append(str(t).replace("_", " "))
	for t in wants_not:
		q.append("not " + str(t).replace("_", " "))
	if q.is_empty():
		return "%s (any quality)" % what
	return "%s (%s)" % [what, ", ".join(PackedStringArray(q))]

# A customer coming back to collect a job
static func for_order(o: Dictionary) -> CustomerData:
	var d := CustomerData.new()
	d.kind = "pickup"
	d.role = "Client"
	d.display_name = str(o["customer"])
	d.order = o
	d.greeting = "Hi, it's me again. Is it ready?"
	return d

# ---------- dialogue text ----------

func title_text() -> String:
	if role == "" or role == display_name:
		return display_name
	return "%s - %s" % [display_name, role]

func dialogue_text() -> String:
	var parts: Array[String] = []
	if intro_text != "":
		parts.append(intro_text)
	if has_wants():
		parts.append("Looking for: %s." % wants_text())
	if intro_text == "":
		for e in inventory:
			if e.get("for_sale", false):
				parts.append("I've got a few things to sell.")
				break
	if parts.is_empty():
		parts.append("Just browsing.")
	return " ".join(PackedStringArray(parts))

func offer_text() -> String:
	var days: int = offer["days"]
	var reward: int = offer["reward"]
	if offer["kind"] == "print":
		return "I need a %s 3D printed. I'll leave you the filament. Come back in %d days and I'll pay you § %d." % [offer["want_name"], days, reward]
	return "Could you restore this %s? I'll be back in %d days, and pay § %d when it's done." % [offer["give"]["name"], days, reward]

func accepted_text() -> String:
	return "Great, see you in %d days." % int(offer["days"])

func pickup_text() -> String:
	return "Is my %s ready? I'll pay § %d." % [order["want_name"], int(order["reward"])]

# The job that gets recorded when the player accepts the offer
func make_order() -> Dictionary:
	var days: int = offer["days"]
	var o := {
		"customer": display_name,
		"want_id": offer["want_id"],
		"want_name": offer["want_name"],
		"reward": offer["reward"],
		"due": GameState.day + days,
		"expires": GameState.day + days + GRACE_DAYS,
	}
	if offer.has("want_uid"):
		o["want_uid"] = offer["want_uid"]
	return o

# ---------- wholesale ----------

func wholesale_items() -> Array[Dictionary]:
	var list: Array[Dictionary] = []
	for e in inventory:
		if e.get("for_sale", false):
			list.append(e)
	return list

func _wholesale_price(e: Dictionary) -> int:
	return maxi(1, roundi(float(e.get("ask", 0)) * (1.0 - WHOLESALE_DISCOUNT)))

func wholesale_cost() -> int:
	var total := 0
	for e in wholesale_items():
		total += _wholesale_price(e)
	return total

# Hands every item for sale over, with its discounted price remembered as the purchase price
func take_wholesale() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e in wholesale_items():
		e["bought"] = _wholesale_price(e)
		e.erase("ask")
		e.erase("for_sale")
		out.append(e)
		inventory.erase(e)
	return out

# ---------- the customer's inventory as a shelf-style container ----------

func container() -> FurnitureTag:
	if _container == null:
		_container = FurnitureTag.new()
		_container.display_name = display_name
		_container.inventory_big_cells = GRID_BIG
		_container.inventory_sub = GRID_SUB
		_container.movable = false
		_container.stored = inventory
		_container.trader = self
	return _container

# Called when the customer is gone, to break the reference loop and free the container
func release() -> void:
	if _container != null and is_instance_valid(_container):
		_container.trader = null
		_container.free()
	_container = null

func header_lines() -> Array[String]:
	var lines: Array[String] = []
	if has_wants():
		lines.append("Wants: " + wants_text())
	else:
		lines.append("Wants: nothing")
	lines.append("Budget: § %d" % budget)
	lines.append(note)
	return lines

# ---------- trading ----------

func offer_for(entry: Dictionary) -> int:
	var v := float(ItemDB.value_of(entry))
	if fence:
		var h := ItemDB.heat_of(entry)
		if h > 0:
			v /= 1.0 - ItemDB.HEAT_DISCOUNT * h / 100.0
	return roundi(v * pay_factor)

# "" if the customer will buy this item, otherwise the reason they won't
func sale_problem(entry: Dictionary) -> String:
	if fence:
		if not _is_shady(entry):
			return "Only stolen or illegal goods"
		if budget <= 0:
			return "Out of budget"
		return ""
	if not has_wants():
		return "Doesn't need anything"
	if wants_category != "" and not (entry.get("categories", []) as Array).has(wants_category):
		return "Wrong kind of item"
	var tags: Array = ItemDB.tags_of(entry)
	for t in wants_not:
		if tags.has(t):
			return "Won't take %s goods" % str(t).replace("_", " ")
	for t in wants_tags:
		if not tags.has(t):
			return "Wants %s quality" % str(t).replace("_", " ")
	var offer_price := offer_for(entry)
	if budget <= 0:
		return "Out of budget"
	return ""

func receive_sale(entry: Dictionary) -> int:
	var worth := offer_for(entry)
	var price := mini(worth, budget)   # over budget: they pay what is left, the rest is a favour
	budget -= price
	favour += worth - price
	entry["for_sale"] = false
	entry.erase("ask")
	entry.erase("bought")
	traded = true
	if worth > price:
		note = "Sold %s for §%d (worth §%d, a favour)" % [entry["name"], price, worth]
	else:
		note = "Sold %s for §%d" % [entry["name"], price]
	if budget <= 0:
		_clear_wants()   # budget spent, nothing more to buy
	check_done()
	return price

func _clear_wants() -> void:
	wants_category = ""
	wants_tags = []
	wants_not = []

# The player bought `entry` from this customer.
func complete_purchase(entry: Dictionary) -> void:
	note = "You bought %s for §%d" % [entry["name"], int(entry.get("ask", 0))]
	entry["bought"] = int(entry.get("ask", 0))
	entry.erase("ask")
	entry.erase("for_sale")
	traded = true
	check_done()

func check_done() -> void:
	if not traded:
		return
	for e in inventory:
		if e.get("for_sale", false):
			return
	if not has_wants():
		finished_business.emit()

# ---------- random profile ----------

func roll() -> void:
	pay_factor = randf_range(0.9, 1.4)
	if randf() < RAZOR_CHANCE and _razor_day != GameState.day:
		_razor_day = GameState.day
		_roll_razor()
		return
	var r := randf()
	var done := false
	if r < 0.10:
		done = _roll_print_offer()
	elif r < 0.20:
		done = _roll_restore_offer()
	elif r < 0.32:
		done = _roll_thief()
	elif r < 0.44:
		done = _roll_supplier()
	elif r < 0.54:
		done = _roll_scavenger()
	elif r < 0.62:
		done = _roll_collector()
	elif r < 0.72:
		done = _roll_netrunner()
	if not done:
		_roll_trader()
	if role == "":
		role = "Trader"
	display_name = role   # ordinary customers have no personal name, only their job

# Adds one item for sale, priced at value * a random factor between ask_min and ask_max.
# hot = stolen goods with a random heat from 0 to 100%.
func _add_for_sale(id: String, ask_min: float, ask_max: float, hot := false) -> void:
	var it := ItemDB.make_item(id)
	if it.is_empty():
		return
	if hot:
		ItemDB.set_heat(it, randi_range(0, 100))
	it["for_sale"] = true
	it["ask"] = maxi(1, roundi(ItemDB.value_of(it) * randf_range(ask_min, ask_max)))
	if _auto_place(it):
		inventory.append(it)

func _roll_print_offer() -> bool:
	if not (ItemDB.defs.has("filament") and ItemDB.defs.has("plastic_toy")):
		return false
	var toy := ItemDB.make_item("plastic_toy")
	kind = "print_offer"
	role = "Print Client"
	greeting = "Hey! Can you 3D print something for me?"
	offer = {
		"kind": "print",
		"give": ItemDB.make_item("filament"),
		"want_id": "plastic_toy",
		"want_name": toy["name"],
		"reward": roundi(ItemDB.value_of(toy) * randf_range(2.0, 3.0)),
		"days": PRINT_DAYS,
	}
	return true

func _roll_restore_offer() -> bool:
	var picks: Array[String] = []
	for key in ItemDB.defs:
		var def: Dictionary = ItemDB.defs[key]
		if def.has("restores_to") and ItemDB.defs.has(str(def["restores_to"])):
			picks.append(str(key))
	if picks.is_empty():
		return false
	var pick := picks[randi() % picks.size()]
	var give := ItemDB.make_item(pick)
	var uid := randi()
	give["order_uid"] = uid
	var target := ItemDB.make_item(str(ItemDB.defs[pick]["restores_to"]))
	kind = "restore_offer"
	role = "Restore Client"
	greeting = "Can you fix something for me?"
	offer = {
		"kind": "restore",
		"give": give,
		"want_id": target["id"],
		"want_name": target["name"],
		"want_uid": uid,
		"reward": roundi(ItemDB.value_of(target) * randf_range(0.6, 0.9)),
		"days": RESTORE_DAYS,
	}
	return true

func _roll_razor() -> void:
	kind = "trader"
	display_name = "Razor"
	role = ""
	fence = true
	pay_factor = randf_range(1.0, 1.3)
	budget = roundi(randf_range(250.0, 500.0))
	greeting = "Razor. I buy what the law wants back."
	intro_text = "Hot goods, illegal goods. I don't ask, you don't tell."

func _is_shady(entry: Dictionary) -> bool:
	return ItemDB.heat_of(entry) > 0 or (entry.get("categories", []) as Array).has("illegal")

# Sells stolen goods at a big discount
func _roll_thief() -> bool:
	var ids: Array = ItemDB.defs.keys()
	if ids.is_empty():
		return false
	role = "Thief"
	greeting = "Psst... wanna see something? No questions."
	intro_text = "Fell off a truck. Don't ask where. Cheap, and no receipts."
	for i in 2 + randi() % 3:
		_add_for_sale(str(ids[randi() % ids.size()]), 0.35, 0.6, true)
	return not inventory.is_empty()

# A big stock of one kind of goods: buy it all and it's cheaper
func _roll_supplier() -> bool:
	var themes: Array[String] = []
	for t in ["food", "drink", "medical", "electronics", "material"]:
		if not ItemDB.ids_in_category(t).is_empty():
			themes.append(t)
	if themes.is_empty():
		return false
	var theme := themes[randi() % themes.size()]
	var ids := ItemDB.ids_in_category(theme)
	role = "Supplier"
	offers_wholesale = true
	greeting = "Bulk stock. Good prices."
	intro_text = "I've got a whole lot of %s. Take the lot and I'll knock %d%% off." % [theme, roundi(WHOLESALE_DISCOUNT * 100.0)]
	for i in 5 + randi() % 4:
		_add_for_sale(ids[randi() % ids.size()], 0.9, 1.0)
	return not inventory.is_empty()

# Cheap damaged goods from the ruins
func _roll_scavenger() -> bool:
	var ids := ItemDB.ids_with_any_tag(["damaged", "rusty", "expired"])
	if ids.is_empty():
		return false
	role = "Scavenger"
	greeting = "Found some stuff in the ruins. Wanna look?"
	intro_text = "Pulled this out of the old district. It's seen better days."
	for i in 2 + randi() % 3:
		_add_for_sale(ids[randi() % ids.size()], 0.5, 0.8)
	return not inventory.is_empty()

# Wants high quality goods of any category, pays well
func _roll_collector() -> bool:
	role = "Collector"
	wants_tags = ["high_quality"]
	pay_factor = randf_range(1.2, 1.6)
	budget = roundi(randf_range(120.0, 260.0))
	greeting = "I only buy the finest."
	intro_text = "I collect quality. Bring me the good stuff."
	return true

func _roll_netrunner() -> bool:
	var cats: Array[String] = []
	for t in ["electronics", "cyberware"]:
		if not ItemDB.ids_in_category(t).is_empty():
			cats.append(t)
	if cats.is_empty():
		return false
	role = "Netrunner"
	wants_category = cats[randi() % cats.size()]   # any quality: he just needs hardware
	pay_factor = randf_range(1.3, 1.8)
	budget = roundi(randf_range(100.0, 300.0))
	greeting = "Need hardware. Yesterday."
	intro_text = "Credits aren't a problem. Hardware is."
	return true

func _roll_trader() -> void:
	kind = "trader"
	greeting = GREETINGS[randi() % GREETINGS.size()]
	var ids: Array = ItemDB.defs.keys()
	if ids.is_empty():
		return
	var mode := randi() % 3  # 0 = buys, 1 = sells, 2 = both
	if mode != 1:
		_roll_wants(ids)
	if mode != 0:
		_roll_items(ids)
	offers_wholesale = wholesale_items().size() >= 2 and randf() < 0.3
	_name_trader()

func _roll_wants(ids: Array) -> void:
	var ref := ItemDB.make_item(str(ids[randi() % ids.size()]))
	var cats: Array = ref["categories"]
	if cats.is_empty():
		return
	wants_category = str(cats[randi() % cats.size()])
	# about half of them care about the quality: they ask for one of the item's own qualities
	var qualities: Array = []
	for t in ref["tags"]:
		if not ItemDB.HEAT_TAGS.has(t):
			qualities.append(t)
	if not qualities.is_empty() and randf() < 0.45:
		wants_tags = [qualities[randi() % qualities.size()]]
	# some only want clean (not stolen) goods
	if randf() < 0.2:
		wants_not = ["stolen"]
	budget = roundi(ItemDB.value_of(ref) * pay_factor * randf_range(1.5, 4.0))

func _roll_items(ids: Array) -> void:
	for i in 1 + randi() % 3:
		var it := ItemDB.make_item(str(ids[randi() % ids.size()]))
		it["for_sale"] = (i == 0) or randf() < 0.6
		it["ask"] = roundi(ItemDB.value_of(it) * randf_range(0.7, 1.2))
		if _auto_place(it):
			inventory.append(it)

# Put the item in the first free spot of the grid
func _auto_place(it: Dictionary) -> bool:
	var spot := ItemShape.find_spot(ItemShape.occupied_map(inventory), GRID_BIG * GRID_SUB, it, false)
	if spot.is_empty():
		return false
	it["tile"] = spot[0]
	return true

# "Water Trader" sells water, "Water Buyer" only buys it, "Trader" does both
func _name_trader() -> void:
	var sells := wholesale_items()
	var buys := wants_category != ""
	if sells.is_empty() and buys:
		role = "%s Buyer" % _pretty(wants_category)
	elif not sells.is_empty() and not buys:
		var cats: Array = sells[0].get("categories", [])
		role = "Trader" if cats.is_empty() else "%s Trader" % _pretty(str(cats[0]))
	else:
		role = "Trader"

func _pretty(s: String) -> String:
	return s.replace("_", " ").capitalize()
