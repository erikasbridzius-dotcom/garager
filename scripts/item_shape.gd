class_name ItemShape
extends RefCounted

# Items can have an irregular shape: "cells" is a list of Vector2i offsets from the item's top-left.
# Items without "cells" are plain rectangles of "size". "size" is always the bounding box.

static func cells_of(item: Dictionary) -> Array:
	if item.has("cells"):
		return item["cells"]
	var out: Array = []
	var s: Vector2i = item.get("size", Vector2i.ONE)
	for y in s.y:
		for x in s.x:
			out.append(Vector2i(x, y))
	return out

static func cells_copy(item: Dictionary) -> Array:
	if item.has("cells"):
		return (item["cells"] as Array).duplicate()
	return []

# Is the cell (relative to the item's top-left) part of the item?
static func has_cell(item: Dictionary, local: Vector2i) -> bool:
	var s: Vector2i = item.get("size", Vector2i.ONE)
	if local.x < 0 or local.y < 0 or local.x >= s.x or local.y >= s.y:
		return false
	if item.has("cells"):
		return (item["cells"] as Array).has(local)
	return true

static func rotate(item: Dictionary, clockwise: bool) -> void:
	var s: Vector2i = item["size"]
	if item.has("cells"):
		var out: Array = []
		for c in item["cells"]:
			var v: Vector2i = c
			if clockwise:
				out.append(Vector2i(s.y - 1 - v.y, v.x))
			else:
				out.append(Vector2i(v.y, s.x - 1 - v.x))
		item["cells"] = out
	item["size"] = Vector2i(s.y, s.x)

# Every grid cell used by the items in a container: Vector2i -> true
static func occupied_map(stored: Array) -> Dictionary:
	var map := {}
	for e in stored:
		mark(map, e)
	return map

# Adds an item's cells (at its "tile") to the map
static func mark(map: Dictionary, item: Dictionary) -> void:
	var t: Vector2i = item["tile"]
	for c in cells_of(item):
		var v: Vector2i = c
		map[t + v] = true

# First free spot for the item in a grid of `cells`. With allow_rotate it also tries the 3 other turns.
# Returns [tile, clockwise_turns] or [] if there is no room.
static func find_spot(occupied: Dictionary, cells: Vector2i, item: Dictionary, allow_rotate := true) -> Array:
	var probe := {"size": item["size"], "tile": Vector2i.ZERO}
	if item.has("cells"):
		probe["cells"] = (item["cells"] as Array).duplicate()
	var turns := 4 if allow_rotate else 1
	for k in turns:
		var s: Vector2i = probe["size"]
		var local := cells_of(probe)
		for y in cells.y - s.y + 1:
			for x in cells.x - s.x + 1:
				var t := Vector2i(x, y)
				var free := true
				for c in local:
					var v: Vector2i = c
					if occupied.has(t + v):
						free = false
						break
				if free:
					return [t, k]
		rotate(probe, true)
	return []
