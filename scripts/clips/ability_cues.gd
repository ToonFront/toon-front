class_name AbilityCues
extends Node
# Lane kitfeel: one place that says when an ability starts and ends, on every peer that sees it (offline, the server's
# own screen and each client). The effects listen here (lane vfx): `started` (the use), `ended` (its time is over, or
# what it placed is gone), and `live` between the two (the loop). Presentation only: no sim path reads it. The clocks are
# process time; a lean server (a silent visual) draws none.
#
#   AbilityCues.of(tree).started.connect(func(cue: Dictionary): ...)
#   cue = {id, unit, role, slot, at: Vector3 (feet at the use), radius: m (0: none), seconds, left, node: Node3D or null}

signal started(cue: Dictionary)
signal ended(cue: Dictionary)

const NODE_NAME := "AbilityCues"
const SOUND_DB: float = -8.0
## ability id -> [radius of the rule (m), seconds it lasts, the group of what it places (&"": nothing), start sound]
static func table() -> Dictionary:
	return {
		&"grapnel": [0.0, 0.5, &"", "whoosh"],
		&"spyglass": [0.0, Spyglass.BASE_SPOT_SECONDS, &"", "ting"],
		&"stew_pot": [StewPot.RADIUS, StewPot.LIFETIME, StewPot.GROUP, "chime"],
		&"sandbags": [0.0, Sandbags.LIFETIME, Sandbags.GROUP, "thud"],
		&"shoulder_barge": [0.0, KitAbilities.BARGE_SECONDS, &"", "whoosh"],
		&"field_bandage": [KitAbilities.BANDAGE_MATE_RADIUS, 3.0, &"", ""],
		&"keg_mine": [KitAbilities.MINE_REACH, KitAbilities.MINE_SECONDS, KitAbilities.MINE_GROUP, "thud"],
		&"signal_bell": [KitAbilities.BELL_RADIUS, KitAbilities.BELL_SECONDS, SignalBell.GROUP, "ting"],
		&"boarding_party": [KitAbilities.PARTY_RADIUS, KitAbilities.PARTY_SECONDS, &"", ""],
		&"pepper_pot": [KitAbilities.PEPPER_RADIUS, KitAbilities.PEPPER_SECONDS, &"", "whoosh"],
		&"blazing_barrel": [0.0, KitAbilities.BARREL_RANGE / KitAbilities.BARREL_SPEED, &"", "thud"],
		&"flare": [CutlassRun.RADIUS, CutlassRun.WINDUP + CutlassRun.SECONDS, &"", "whoosh"], # lane cutlass: the CUTLASS RUN
	}
const TOOL_IDS := {&"boarder": &"grapnel", &"lookout": &"spyglass", &"cook": &"stew_pot", &"sapper": &"sandbags"}

## The cues running now
var live: Array[Dictionary] = []
var _table: Dictionary = {}

static func of(tree: SceneTree) -> AbilityCues:
	var found := tree.root.get_node_or_null(NODE_NAME) as AbilityCues
	if found == null:
		found = AbilityCues.new()
		found.name = NODE_NAME
		tree.root.add_child(found)
	return found

## The ability's id in `slot` of a role (a tool has none in its data: TOOL_IDS names it)
static func id_of(role_id: StringName, slot: int) -> StringName:
	var def := Roles.def(role_id)
	if def == null:
		return &""
	if slot == ToolClips.Slot.TOOL:
		return TOOL_IDS.get(role_id, &"")
	var kit: KitAbility = def.gadget if slot == ToolClips.Slot.GADGET else def.moment
	return kit.id if kit else &""

static func start(unit: BaseCharacter, role_id: StringName, slot: int) -> void:
	if not unit.is_inside_tree() or unit.visual == null or unit.visual.silent: # a lean server draws none
		return
	of(unit.get_tree())._start(unit, role_id, slot)

func _start(unit: BaseCharacter, role_id: StringName, slot: int) -> void:
	if _table.is_empty():
		_table = table()
	var id := id_of(role_id, slot)
	if not _table.has(id):
		return
	for cue in live.duplicate():
		if cue.unit == unit and cue.id == id:
			_end(cue) # one of each kind a unit: a new one replaces it
	var row: Array = _table[id]
	var cue := {"id": id, "unit": unit, "role": role_id, "slot": slot, "at": unit.global_position, "radius": float(row[0]),
		"seconds": float(row[1]), "left": float(row[1]), "node": null}
	live.append(cue)
	if row[3] != "" and unit.visual and ResourceLoader.exists("res://assets/audio/kits/%s.ogg" % row[3]):
		unit.visual.play_sfx(load("res://assets/audio/kits/%s.ogg" % row[3]), SOUND_DB)
	started.emit(cue)

func _process(delta: float) -> void:
	for cue in live.duplicate():
		cue.left -= delta
		var gone: bool = not is_instance_valid(cue.unit)
		var group: StringName = _table[cue.id][2]
		if group != &"" and not gone:
			if cue.node == null:
				cue.node = _placed(cue.unit, group)
			elif not is_instance_valid(cue.node) or not (cue.node as Node).is_inside_tree():
				gone = true
		if gone or cue.left <= 0.0:
			_end(cue)

func _placed(unit: Node, group: StringName) -> Node:
	for node in get_tree().get_nodes_in_group(group):
		if node.get_meta(&"placed_by", node.get(&"by")) == unit and not node.is_queued_for_deletion():
			return node
	return null

func _end(cue: Dictionary) -> void:
	live.erase(cue)
	ended.emit(cue)
