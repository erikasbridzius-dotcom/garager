extends Node

const PATH := "res://Data/items.json"

# Tags describe an item's condition (quality) or history (heat). In the old format, where categories and
# tags were one mixed "tags" list, anything NOT in these two lists is treated as a category.
const QUALITY_TAGS := ["damaged", "rusty", "undamaged", "expired", "not_expired", "makeshift", "high_quality"]
const HEAT_TAGS := ["stolen"]

var defs: Dictionary = {}
var tag_multipliers: Dictionary = {}

const HEAT_DECAY_PER_DAY := 10   # heat points an item loses each day
const HEAT_DISCOUNT := 0.2       # price drop at 100% heat

func _ready() -> void:
	var f := FileAccess.open(PATH, FileAccess.READ)
	if f == null:
		push_error("ItemDB: cannot open " + PATH)
		return
	var parsed = JSON.parse_string(f.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("ItemDB: " + PATH + " is not valid JSON")
		return
	var data: Dictionary = parsed
	tag_multipliers = data.get("tag_price_multipliers", {})
	for d in data.get("items", []):
		_normalize(d)
		defs[str(d["id"])] = d

# Makes every item definition have separate "categories" and "tags"
func _normalize(d: Dictionary) -> void:
	if d.has("categories"):
		return   # already in the new format
	var cats: Array = []
	var tags: Array = []
	for t in d.get("tags", []):
		var s := str(t)
		if QUALITY_TAGS.has(s) or HEAT_TAGS.has(s):
			tags.append(s)
		else:
			cats.append(s)
	d["categories"] = cats
	d["tags"] = tags

# A fresh item, ready to put into an inventory or a hand
func make_item(id: String) -> Dictionary:
	if not defs.has(id):
		push_error("ItemDB: unknown item id '%s'" % id)
		return {}
	var d: Dictionary = defs[id]
	var sz: Array = d.get("size", [1, 1])
	var cats: Array = []
	for c in d.get("categories", []):
		cats.append(str(c))
	var tags: Array = []
	for t in d.get("tags", []):
		tags.append(str(t))
	var item := {
		"id": id,
		"name": str(d.get("name", id)),
		"size": Vector2i(int(sz[0]), int(sz[1])),
		"color": Color.html(str(d.get("color", "#cccccc"))),
		"categories": cats,
		"tags": tags,
		"price": int(d.get("price", 0)),
		"tile": Vector2i.ZERO,
	}
	if d.has("charge"):
		item["charge"] = int(d["charge"])
	if d.get("two_handed", false):
		item["two_handed"] = true
	if d.has("recipe"):
		item["recipe"] = (d["recipe"] as Dictionary).duplicate(true)
	if d.has("shape"):
		var rows: Array = d["shape"]
		var cells: Array = []
		var width := 0
		for y in rows.size():
			var row := str(rows[y])
			width = maxi(width, row.length())
			for x in row.length():
				if row[x] == "#":
					cells.append(Vector2i(x, y))
		item["cells"] = cells
		item["size"] = Vector2i(width, rows.size())
	return item

# Does the item fit what a customer asks for?
# category "" = any category; need_tags empty = they don't care about quality; avoid_tags = refused tags
func matches(entry: Dictionary, category: String, need_tags: Array, avoid_tags: Array) -> bool:
	if category != "" and not (entry.get("categories", []) as Array).has(category):
		return false
	var tags := tags_of(entry)
	for t in need_tags:
		if not tags.has(t):
			return false
	for t in avoid_tags:
		if tags.has(t):
			return false
	return true

# Market value: the default price times the multiplier of each quality tag, a discount for heat,
# and today's events (which target categories)
func value_of(entry: Dictionary) -> int:
	var v := float(entry.get("price", 0))
	for t in tags_of(entry):
		if HEAT_TAGS.has(t):
			continue   # heat is handled below, scaled by how hot the item is
		v *= float(tag_multipliers.get(t, 1.0))
	var heat := heat_of(entry)
	if heat > 0:
		v *= 1.0 - HEAT_DISCOUNT * heat / 100.0
	v *= GameState.event_multiplier(entry.get("categories", []))
	return maxi(1, roundi(v))

# The item's current heat, 0 to 100. It cools down over the days since it was set.
func heat_of(entry: Dictionary) -> int:
	if not entry.has("heat"):
		return 0
	var days_passed := GameState.day - int(entry.get("heat_day", GameState.day))
	return maxi(0, int(entry["heat"]) - HEAT_DECAY_PER_DAY * days_passed)

# Makes an item hot right now. 0 leaves it clean.
func set_heat(entry: Dictionary, amount: int) -> void:
	entry["heat"] = amount
	entry["heat_day"] = GameState.day
	var tags: Array = entry["tags"]
	if amount > 0 and not tags.has("stolen"):
		tags.append("stolen")

# The item's tags as they are today: "stolen" disappears once the heat has cooled to nothing
func tags_of(entry: Dictionary) -> Array:
	var tags: Array = entry.get("tags", [])
	if tags.has("stolen") and entry.has("heat") and heat_of(entry) <= 0:
		var out := tags.duplicate()
		out.erase("stolen")
		return out
	return tags

# ----- searching the item list -----

func ids_in_category(category: String) -> Array[String]:
	var out: Array[String] = []
	for key in defs:
		if (defs[key].get("categories", []) as Array).has(category):
			out.append(str(key))
	return out

func ids_with_any_tag(any_of: Array) -> Array[String]:
	var out: Array[String] = []
	for key in defs:
		var tags: Array = defs[key].get("tags", [])
		for t in any_of:
			if tags.has(t):
				out.append(str(key))
				break
	return out
