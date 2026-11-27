extends RefCounted
# A census of the non-Node objects a soak can reach (feature leaks, 2026-11-25): from every node's properties and from
# every watched static var, through Arrays, Dictionaries and object properties. Each object counts once, under the
# variable that reached it first: "<holder script>:<var> <Class>". leak_soak prints the diff between two doors with
# census=1, which names the variable that holds what a door count gained or lost.

const DEPTH := 5

static func take(root: Node, statics: Array) -> Dictionary:
	var out := {}
	var seen := {}
	var stack: Array = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		var s := n.get_script() as Script
		var who := s.resource_path.get_file() if s else n.get_class()
		for p in n.get_property_list():
			if p.name in ["script", "owner"] or not (p.type in [TYPE_OBJECT, TYPE_ARRAY, TYPE_DICTIONARY]):
				continue
			_value(n.get(p.name), who + ":" + p.name, out, seen, DEPTH)
		stack.append_array(n.get_children(true))
	for row in statics:
		_value(row[0].get(row[1]), row[2], out, seen, DEPTH)
	return out

static func _value(v: Variant, holder: String, out: Dictionary, seen: Dictionary, depth: int) -> void:
	if depth <= 0:
		return
	match typeof(v):
		TYPE_OBJECT:
			if not is_instance_valid(v) or v is Node or v is Script:
				return
			var id: int = v.get_instance_id()
			if seen.has(id):
				return
			seen[id] = true
			var key: String = holder + " " + v.get_class()
			out[key] = int(out.get(key, 0)) + 1
			for p in v.get_property_list():
				if p.name != "script" and p.type in [TYPE_OBJECT, TYPE_ARRAY, TYPE_DICTIONARY]:
					_value(v.get(p.name), holder, out, seen, depth - 1)
		TYPE_ARRAY:
			for e in v:
				_value(e, holder, out, seen, depth - 1)
		TYPE_DICTIONARY:
			for key in v:
				_value(key, holder, out, seen, depth - 1)
				_value(v[key], holder, out, seen, depth - 1)

## The rows that changed from a to b, largest change first: [delta, key, a, b]
static func diff(a: Dictionary, b: Dictionary, n: int) -> Array:
	var rows: Array = []
	for key: String in b:
		if int(b[key]) != int(a.get(key, 0)):
			rows.append([int(b[key]) - int(a.get(key, 0)), key, int(a.get(key, 0)), int(b[key])])
	for key: String in a:
		if not b.has(key):
			rows.append([-int(a[key]), key, int(a[key]), 0])
	rows.sort_custom(func(x: Array, y: Array) -> bool: return absi(x[0]) > absi(y[0]))
	return rows.slice(0, n)
