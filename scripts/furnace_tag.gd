class_name FurnaceTag
extends MachineTag

const BATTERY_USE := 6   # % of battery used for each day of smelting
const BASE_WORK := 25    # work done per day; upgrade modules add their "work_bonus"

# To add a recipe, add one line:
#   "needs"  = item id -> how many are used up
#   "output" = the item id that comes out
#   "work"   = work needed (25 = one day at the base rate, 50 = two days)
# If the input holds the ingredients for several recipes, the first one in this list wins.
const RECIPES := [
	{"needs": {"scrap_metal": 3}, "output": "iron_ingot", "work": 25},
	{"needs": {"iron_ore": 2}, "output": "iron_ingot_hq", "work": 25},
]

var job: Dictionary = {}       # {"recipe": {...}, "progress": n}; empty = idle
var _waiting: Dictionary = {}  # a finished item waiting for room in the output

func _build_sections() -> void:
	_add_section("input", "Input", Vector2i(3, 2), 4)
	_add_section("output", "Output", Vector2i(3, 2), 4)
	var bat := _add_section("battery", "Battery", Vector2i(1, 1), 2)
	bat.cell_scale = 2.0
	_add_section("upgrades", "Upgrades", Vector2i(2, 2), 4)

func work_per_day() -> int:
	var total := BASE_WORK
	for it in section("upgrades").stored:
		total += int(it.get("work_bonus", 0))
	return total

# While smelting, the upgrades are locked (and the battery, unless it is too low to continue)
func slot_locked(slot_name: String) -> bool:
	if job.is_empty():
		return false
	match slot_name:
		"upgrades":
			return true
		"battery":
			var bat := _battery()
			if bat.is_empty():
				return false
			return int(bat.get("charge", 100)) >= BATTERY_USE
	return false

# True if this item is an ingredient of any recipe
func _is_ingredient(id: String) -> bool:
	for r in RECIPES:
		var recipe: Dictionary = r
		if (recipe["needs"] as Dictionary).has(id):
			return true
	return false

func accepts(slot_name: String, item: Dictionary) -> String:
	if slot_locked(slot_name):
		return "Locked while smelting"
	var cats: Array = item.get("categories", [])
	match slot_name:
		"battery":
			if str(item.get("id", "")) != "battery":
				return "Needs a battery"
			if not section("battery").stored.is_empty():
				return "Already has a battery"
		"input":
			if not _is_ingredient(str(item.get("id", ""))):
				return "The furnace can't melt that"
		"output":
			return "Output only"
		"upgrades":
			if not cats.has("upgrade"):
				return "Not an upgrade module"
	return ""

func process_day() -> void:
	# a finished item still waiting for room in the output
	if not _waiting.is_empty():
		if section("output").try_place(_waiting):
			_waiting = {}
		else:
			status = "Output is full"
			return
	var bat := _battery()
	if bat.is_empty():
		status = "No battery"
		return
	if int(bat.get("charge", 100)) < BATTERY_USE:
		status = "Battery too low"
		return
	if job.is_empty():
		var recipe := _find_recipe()
		if recipe.is_empty():
			status = "Nothing to smelt"
			return
		_consume(recipe)
		job = {"recipe": recipe.duplicate(true), "progress": 0}
	var r: Dictionary = job["recipe"]
	job["progress"] = int(job["progress"]) + work_per_day()
	bat["charge"] = maxi(0, int(bat.get("charge", 100)) - BATTERY_USE)
	if int(job["progress"]) >= int(r["work"]):
		var item := ItemDB.make_item(str(r["output"]))
		job = {}
		if section("output").try_place(item):
			status = "Made %s" % item["name"]
		else:
			_waiting = item
			status = "Output is full"
	else:
		status = "Smelting... (%d/%d)" % [int(job["progress"]), int(r["work"])]

func _battery() -> Dictionary:
	var s := section("battery")
	if s.stored.is_empty():
		return {}
	return s.stored[0]

func _item_name(id: String) -> String:
	var def: Dictionary = ItemDB.defs.get(id, {})
	return str(def.get("name", id))

# The first recipe the input has enough ingredients for ({} if none)
func _find_recipe() -> Dictionary:
	var have := {}
	for it in section("input").stored:
		var id := str(it.get("id", ""))
		have[id] = int(have.get(id, 0)) + 1
	for r in RECIPES:
		var recipe: Dictionary = r
		var needs: Dictionary = recipe["needs"]
		var ok := true
		for id in needs:
			if int(have.get(str(id), 0)) < int(needs[id]):
				ok = false
				break
		if ok:
			return recipe
	return {}

# Removes the recipe's ingredients from the input
func _consume(recipe: Dictionary) -> void:
	var inp := section("input")
	var needs: Dictionary = recipe["needs"]
	for id in needs:
		var left := int(needs[id])
		for i in range(inp.stored.size() - 1, -1, -1):
			if left > 0 and str(inp.stored[i].get("id", "")) == str(id):
				inp.stored.remove_at(i)
				left -= 1

func status_lines() -> Array:
	var l1 := "Idle"
	if not job.is_empty():
		var r: Dictionary = job["recipe"]
		l1 = "Smelting: %s  %d/%d" % [_item_name(str(r["output"])), int(job["progress"]), int(r["work"])]
	var bat := _battery()
	var l2 := "Battery: none"
	if not bat.is_empty():
		l2 = "Battery: %d%%   Work/day: %d" % [int(bat.get("charge", 100)), work_per_day()]
	var l3 := status
	if not job.is_empty():
		l3 = "Upgrades locked while smelting"
	return [l1, l2, l3]
