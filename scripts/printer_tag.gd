class_name PrinterTag
extends MachineTag

const BATTERY_USE := 6   # % of battery used for each day of printing
const BASE_WORK := 25    # work the printer does per day; upgrade modules add their "work_bonus"

# A chip in the Chip slot (one with a "recipe" in items.json) decides what gets printed.
# Put a chip here at the start of the game ("" = none).
@export var starting_chip := "chip_pistol"

var job: Dictionary = {}          # {"recipe": {...}, "progress": n}; empty = no print in progress
var _waiting: Dictionary = {}     # a finished print waiting for room in the output

func _build_sections() -> void:
	_add_section("input", "Input", Vector2i(3, 2), 4)
	_add_section("output", "Output", Vector2i(3, 2), 4)
	var chip := _add_section("chip", "Chip", Vector2i(1, 1), 1)
	chip.cell_scale = 2.0
	var bat := _add_section("battery", "Battery", Vector2i(1, 1), 2)
	bat.cell_scale = 2.0
	_add_section("upgrades", "Upgrades", Vector2i(2, 2), 4)
	if starting_chip != "" and ItemDB.defs.has(starting_chip):
		section("chip").try_place(ItemDB.make_item(starting_chip))

# Work done per day: the base plus every upgrade module's work_bonus
func work_per_day() -> int:
	var total := BASE_WORK
	for it in section("upgrades").stored:
		total += int(it.get("work_bonus", 0))
	return total

# While a print is unfinished the modules are locked (except a dead battery, so it can be swapped)
func slot_locked(slot_name: String) -> bool:
	if job.is_empty():
		return false
	match slot_name:
		"chip", "upgrades":
			return true
		"battery":
			var bat := _battery()
			if bat.is_empty():
				return false
			return int(bat.get("charge", 100)) >= BATTERY_USE
	return false

func accepts(slot_name: String, item: Dictionary) -> String:
	if slot_locked(slot_name):
		return "Locked while printing"
	var cats: Array = item.get("categories", [])
	match slot_name:
		"battery":
			if str(item.get("id", "")) != "battery":
				return "Needs a battery"
			if not section("battery").stored.is_empty():
				return "Already has a battery"
		"chip":
			if not item.has("recipe"):
				return "Needs a recipe chip"
			if not section("chip").stored.is_empty():
				return "Already has a chip"
		"input":
			if not cats.has("material"):
				return "The printer only takes materials"
		"output":
			return "Output only"
		"upgrades":
			if not cats.has("upgrade"):
				return "Not an upgrade module"
	return ""

func process_day() -> void:
	# a finished print still waiting for room in the output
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
		var why := _start_job()
		if why != "":
			status = why
			return
	var recipe: Dictionary = job["recipe"]
	job["progress"] = int(job["progress"]) + work_per_day()
	bat["charge"] = maxi(0, int(bat.get("charge", 100)) - BATTERY_USE)
	if int(job["progress"]) >= int(recipe["work"]):
		var item := ItemDB.make_item(str(recipe["output"]))
		job = {}
		if section("output").try_place(item):
			status = "Printed %s" % item["name"]
		else:
			_waiting = item
			status = "Output is full"
	else:
		status = "Printing... (%d/%d)" % [int(job["progress"]), int(recipe["work"])]

func _battery() -> Dictionary:
	var s := section("battery")
	if s.stored.is_empty():
		return {}
	return s.stored[0]

func _chip() -> Dictionary:
	var s := section("chip")
	if s.stored.is_empty():
		return {}
	return s.stored[0]

func _item_name(id: String) -> String:
	var def: Dictionary = ItemDB.defs.get(id, {})
	return str(def.get("name", id))

# Uses up the chip recipe's materials and starts a print. Returns "" or the reason it can't start.
func _start_job() -> String:
	var chip := _chip()
	if chip.is_empty():
		return "Needs a recipe chip"
	var recipe: Dictionary = chip["recipe"]
	var needs := str(recipe["needs"])
	var count := int(recipe.get("count", 1))
	var inp := section("input")
	var found: Array[int] = []
	for i in inp.stored.size():
		if found.size() < count and str(inp.stored[i].get("id", "")) == needs:
			found.append(i)
	if found.size() < count:
		return "Needs %dx %s" % [count, _item_name(needs)]
	for i in range(found.size() - 1, -1, -1):
		inp.stored.remove_at(found[i])
	job = {"recipe": recipe.duplicate(true), "progress": 0}
	return ""

func status_lines() -> Array:
	var l1 := "No chip"
	if not job.is_empty():
		var r: Dictionary = job["recipe"]
		l1 = "Printing: %s  %d/%d" % [_item_name(str(r["output"])), int(job["progress"]), int(r["work"])]
	else:
		var chip := _chip()
		if not chip.is_empty():
			l1 = "Chip: %s" % chip["name"]
	var bat := _battery()
	var l2 := "Battery: none"
	if not bat.is_empty():
		l2 = "Battery: %d%%   Work/day: %d" % [int(bat.get("charge", 100)), work_per_day()]
	var l3 := status
	if not job.is_empty():
		l3 = "Modules locked while printing"
	return [l1, l2, l3]
