class_name ToonFX
extends Node3D
# Lane vfx (wave 5): draws the recipes of FxRecipes. Every shape of every effect is a quad of ONE MultiMesh with one
# material (shaders/toon_fx.gdshader): one draw call for all of them, none when nothing is live. The quads, the holes
# in the walls and the lights are pools made at the start: a use makes no node and no material, and a full pool takes
# its oldest piece. Positions come from each piece's age, so a shot starts on the frame it was fired (age 0) and ends
# by time, not by frames. It lives under CombatFX (a replay keeps that running while the match is paused).

const CAP: Array[int] = [224, 96, 96, 96] ## quads per device class (desktop, chromebook, android, ios)
const LIGHTS: int = 2
const ZONES: int = 10 ## one heal zone a unit at most
const CLEAR: float = 0.03 ## the crosshair's circle, share of the screen height: the own flash stays out of it
const ATLAS := "res://assets/vfx/vfx_atlas.png"
const KINDS := {"star": 0, "tongue": 1, "ring": 2, "shard": 3, "streak": 4, "sheet": 5, "hole": 6, "plus": 7, "arc": 8}
const FACE := {"star": 0, "tongue": 1, "ring": 0, "shard": 1, "streak": 1, "sheet": 0, "hole": 2, "plus": 0, "arc": 0}

class Quad:
	var live := false
	var born := 0 ## the process frame it was made in: its age starts after it is drawn once
	var t := 0.0
	var life := 1.0
	var shape := 0
	var face := 0
	var at := Vector3.ZERO
	var heading := Vector3.FORWARD
	var speed := 0.0
	var drag := 0.0
	var rise := 0.0
	var size := Vector2.ONE
	var to := Vector2.ONE
	var pal := 0
	var cell := 0
	var seed := 0.0
	var ink := 2.2
	var core := 0.5
	var own := false
	var shrink := false
	var front := true ## drawn before the body it hits (not `behind`)
	var recipe := &""
	var anchor: Node3D = null ## moves with it
	var local := Vector3.ZERO

var used: Dictionary = {} ## recipe name -> plays (the checks read it)
var zones: Array[HealZoneFX] = []
var _quads: Array[Quad] = []
var _next := 0
var _mm := MultiMesh.new()
var _holder := MultiMeshInstance3D.new()
var _buffer := PackedFloat32Array()
var _lights: Array[OmniLight3D] = []
var _light_left: Array[float] = []
var _light_blast: Array[bool] = [] ## lane lamps: the slot holds a blast (a muzzle never takes it)
var _next_light := 0
var _hits: Array[Dictionary] = [] ## this frame's body hits, one a victim (pellets are one hit)
var _rng := RandomNumberGenerator.new()

## The match's pool, or null where nothing is drawn (a match server)
static func for_tree(tree: SceneTree) -> ToonFX:
	if tree == null or tree.root.has_node(^"NetServer"):
		return null
	return CombatFX.for_tree(tree).make_toon()

func _ready() -> void:
	name = "ToonFX"
	_rng.seed = 20261130
	var cap := CAP[int(DeviceClass.current)]
	for i in cap:
		_quads.append(Quad.new())
	var mesh := QuadMesh.new()
	mesh.size = Vector2.ONE * 2.0 # an instance's size is its half size
	var material := ShaderMaterial.new()
	material.shader = preload("res://shaders/toon_fx.gdshader")
	material.set_shader_parameter("pal", PackedColorArray(FxRecipes.COLORS))
	if ResourceLoader.exists(ATLAS):
		material.set_shader_parameter("atlas", load(ATLAS))
	_mm.transform_format = MultiMesh.TRANSFORM_3D
	_mm.use_colors = true
	_mm.use_custom_data = true
	_mm.mesh = mesh
	_mm.instance_count = cap
	_mm.visible_instance_count = 0
	_buffer.resize(cap * 20)
	_holder.name = "Shapes"
	_holder.multimesh = _mm
	_holder.material_override = material
	_holder.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_holder.custom_aabb = AABB(Vector3(-300, -20, -300), Vector3(600, 140, 600)) # it moves: never culled by a stale box
	_holder.visible = false
	add_child(_holder)
	for i in LIGHTS:
		var light := OmniLight3D.new()
		light.shadow_enabled = false
		light.omni_attenuation = 0.0 # lane lamps: 1 at the light, 0 at its range: toon_point cuts it into discs
		light.visible = false
		add_child(light)
		_lights.append(light)
		_light_left.append(0.0)
		_light_blast.append(false)
	for i in ZONES:
		var zone := HealZoneFX.new()
		zone.name = "Zone%d" % i
		add_child(zone)
		zones.append(zone)
	set_process(false)

# ---- the effects --------------------------------------------------------------------------------

## A gun's flash at `at`, fired along `aim`. `anchor` is the weapon (the flash rides it), `own` the player's own gun.
func muzzle(weapon_id: StringName, at: Vector3, aim: Vector3, anchor: Node3D = null, own := false, blazing := false) -> void:
	var recipe := FxRecipes.muzzle(weapon_id)
	var scale := FxRecipes.OWN if own else far_gain(at, 12.0, FxRecipes.FAR_GAIN)
	if own:
		scale = own_scale(recipe, at, aim, scale)
	play(&"muzzle", recipe, at, aim, {"scale": scale, "anchor": anchor, "own": own, "pal": FxRecipes.Pal.BLAZE if blazing else -1})
	if own:
		_light(FxRecipes.MUZZLE_LIGHT, at + aim * float(FxRecipes.MUZZLE_LIGHT.at), FxRecipes.COLORS[4] if blazing else LampLook.MUZZLE.color)

## A round that hit a body. Pellets of one frame on one body are one hit of their damage together.
func hit(at: Vector3, along: Vector3, damage: float, head := false, victim: Node = null) -> void:
	for row in _hits:
		if row.victim == victim and (victim != null or (row.at as Vector3).distance_to(at) < 0.6):
			row.damage += damage
			row.head = row.head or head
			return
	_hits.append({"at": at, "along": along, "damage": damage, "head": head, "victim": victim})
	if _hits.size() == 1:
		_flush_hits.call_deferred() # the same frame, after the last pellet

func _flush_hits() -> void:
	for row in _hits:
		var size := FxRecipes.hit_size(row.damage, row.head)
		play(size, FxRecipes.HIT[size], row.at, row.along, {"scale": far_gain(row.at, 14.0, FxRecipes.HIT_FAR_GAIN), "radial": true})
	_hits.clear()

func hole(at: Vector3, normal: Vector3) -> void:
	play(&"hole", FxRecipes.HOLE, at, normal)

## The unit a round that ended at `to` struck and whether in the head: {unit, head}. Offline the health just took the
## hit; online only the server knows, so the nearest body's hit boxes tell (a picture only, no rule reads it).
static func struck(tree: SceneTree, to: Vector3) -> Dictionary:
	var best: Node3D = null # duck-typed: CombatFX, which every weapon loads, must not load the units (a load cycle)
	var best_d := 2.2
	for node in tree.get_nodes_in_group("characters"):
		var unit := node as Node3D
		if unit == null or unit.get("health_component") == null:
			continue
		var d := (unit.global_position + Vector3.UP).distance_to(to)
		if d < best_d:
			best_d = d
			best = unit
	if best == null:
		return {"unit": null, "head": false}
	var health: Node = best.get("health_component")
	if (health.get("last_hit_position") as Vector3).is_equal_approx(to):
		return {"unit": best, "head": health.get("last_hit_headshot")}
	var head := best.get_node_or_null("HitBoxes/HeadHitBox") as Node3D
	return {"unit": best, "head": head != null and head.global_position.distance_to(to) < 0.26}

# ---- playing ------------------------------------------------------------------------------------

## Draws `recipe` at `at`, heading `dir`. options: scale, anchor, own, pal (in place of the guns' own palette), radial
## (the layers with `ring` spread round `dir` as the camera sees it)
func play(id: StringName, recipe: Array, at: Vector3, dir: Vector3, options: Dictionary = {}) -> void:
	used[id] = int(used.get(id, 0)) + 1
	dir = dir.normalized() if dir.length() > 0.001 else Vector3.FORWARD
	var scale: float = options.get("scale", 1.0)
	var pal: int = options.get("pal", -1)
	var side := dir.cross(Vector3.UP if absf(dir.y) < 0.95 else Vector3.RIGHT).normalized()
	var up := side.cross(dir).normalized()
	var turn := _rng.randf() * TAU
	for layer: Dictionary in recipe:
		var n: int = layer.get("n", 1)
		var kind: String = layer.kind
		for i in n:
			var heading := dir
			if layer.has("fan"):
				var fan := deg_to_rad(layer.fan)
				var slot := (i + 0.5 + _rng.randf_range(-0.35, 0.35)) / n
				var round_a := _rng.randf() * TAU
				if layer.has("arc_deg"):
					round_a = deg_to_rad(lerpf(layer.arc_deg.x, layer.arc_deg.y, slot))
				elif layer.get("ring", false):
					round_a = turn + TAU * slot
				else:
					fan *= sqrt(_rng.randf())
				heading = (dir * cos(fan) + (side * cos(round_a) + up * sin(round_a)) * sin(fan)).normalized()
			var q := _take()
			q.live = true
			q.born = Engine.get_process_frames()
			q.t = -float(layer.get("t", 0.0))
			q.life = layer.life
			q.shape = KINDS[kind]
			q.face = layer.get("face", FACE[kind])
			q.heading = heading
			var grow := scale * (_rng.randf_range(0.75, 1.2) if n > 1 else 1.0)
			var by := Vector2(grow, grow)
			if layer.has("vary"): # long and short ones beside each other: the golden ratio's steps never cluster
				grow = scale * lerpf(layer.vary.x, layer.vary.y, fposmod(turn + i * 0.618, 1.0))
				by = Vector2(grow, sqrt(grow * scale))
			q.size = (layer.size as Vector2) * by
			q.to = (layer.get("to", layer.size) as Vector2) * by
			q.speed = float(layer.get("speed", 0.0)) * scale * (_rng.randf_range(0.8, 1.15) if n > 1 else 1.0)
			q.drag = layer.get("drag", 0.0)
			q.rise = layer.get("rise", 0.0)
			q.pal = layer.pal
			if pal >= 0 and q.pal == FxRecipes.Pal.GUN:
				q.pal = pal
			q.cell = FxRecipes.SHEETS.find(layer.row) * 8 + _rng.randi() % 8 if kind == "sheet" else 0
			q.seed = _rng.randf()
			q.ink = layer.get("ink", 2.2)
			q.core = layer.get("core", 0.5)
			q.own = options.get("own", false)
			q.shrink = layer.get("shrink", false)
			q.front = not layer.has("behind")
			q.recipe = id
			q.at = at + dir * (float(layer.get("at", 0.0)) * scale + float(layer.get("behind", 0.0))) + Vector3.UP * float(layer.get("up", 0.0)) \
				+ heading * float(layer.get("off", 0.0)) * scale
			q.anchor = options.get("anchor") if layer.get("hold", false) else null
			if q.anchor:
				q.local = q.anchor.global_transform.affine_inverse() * q.at
			if kind == "sheet" and id == &"muzzle" and i == 0:
				get_tree().call_group(&"charm_vfx", &"note", layer.row) # VfxSheets counts its sheets
	_write()
	set_process(true)

func _take() -> Quad:
	for i in _quads.size():
		var k := (_next + i) % _quads.size()
		if not _quads[k].live:
			_next = (k + 1) % _quads.size()
			return _quads[k]
	_next = (_next + 1) % _quads.size() # full: the oldest (the slots go round)
	return _quads[_next]

func far_gain(at: Vector3, near: float, most: float) -> float:
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	return clampf(cam.global_position.distance_to(at) / near, 1.0, most) if cam else 1.0

## The scale at which no flash shape of `recipe` (the player's own gun) enters the crosshair's circle
func own_scale(recipe: Array, at: Vector3, aim: Vector3, full: float) -> float:
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	if cam == null:
		return full
	var scale := full
	for step in 8:
		if _clear_of_crosshair(cam, recipe, at, aim, scale):
			return scale
		scale *= 0.75
	return 0.0

func _clear_of_crosshair(cam: Camera3D, recipe: Array, at: Vector3, aim: Vector3, scale: float) -> bool:
	for layer: Dictionary in recipe:
		if not layer.get("hold", false):
			continue
		var most := maxf((layer.size as Vector2).length(), (layer.get("to", layer.size) as Vector2).length()) + float(layer.get("off", 0.0)) \
			+ float(layer.get("speed", 0.0)) * float(layer.life)
		var sideways := (layer.size as Vector2).y if layer.kind == "tongue" and not layer.has("fan") else most
		var mid := at + aim * float(layer.get("at", 0.0)) * scale
		var tips := [mid]
		if layer.kind == "tongue" and not layer.has("fan"):
			tips = [mid - aim * most * scale, mid, mid + aim * most * scale]
		for tip: Vector3 in tips:
			if crosshair_gap(cam, tip, sideways * scale) < CLEAR:
				return false
	return true

## How far a ball of `radius` round `at` stays from the middle of the view (shares of its height; < 0: over it)
static func crosshair_gap(cam: Camera3D, at: Vector3, radius: float) -> float:
	var p := cam.global_transform.affine_inverse() * at
	if p.z > -0.05:
		return INF # behind the lens
	var h := 2.0 * -p.z * tan(deg_to_rad(cam.fov) * 0.5) # fov is the view's height (Camera3D.KEEP_HEIGHT)
	return (Vector2(p.x, p.y).length() - radius) / h

func _light(_layer: Dictionary, at: Vector3, color: Color) -> void:
	var i := -1
	for j in LIGHTS: # a gun firing fast restarts its own flash: one light, not two
		i = j if i < 0 and _light_left[j] > 0.0 and not _light_blast[j] else i
	i = i if i >= 0 else _light_slot(false)
	if i < 0:
		return # every slot holds a blast: the flash gives way
	_light_on(i, at, color, LampLook.MUZZLE.range, LampLook.MUZZLE.energy, LampLook.MUZZLE.life)
	_light_blast[i] = false

## Lane lamps: a blast's light at `at` for LampLook.BLAST's beat (LampLook.blast calls it). It takes a free slot, else
## a muzzle's, else the blast with the least time left: never more than LIGHTS lights at once.
func blast_light(at: Vector3) -> void:
	var i := _light_slot(true)
	_light_on(i, at, LampLook.BLAST.color, LampLook.BLAST.range, LampLook.BLAST.energy, LampLook.BLAST.life)
	_light_blast[i] = true
	set_process(true)

func _light_slot(blast: bool) -> int:
	var best := -1
	for i in LIGHTS:
		var j := (_next_light + i) % LIGHTS
		if _light_left[j] <= 0.0:
			_next_light = (j + 1) % LIGHTS
			return j
		if not _light_blast[j] and best < 0:
			best = j
	if best >= 0 or not blast:
		return best
	for j in LIGHTS:
		best = j if best < 0 or _light_left[j] < _light_left[best] else best
	return best

func _light_on(i: int, at: Vector3, color: Color, reach: float, energy: float, life: float) -> void:
	var light := _lights[i]
	light.global_position = at
	light.omni_range = reach
	light.light_energy = energy
	light.light_color = color
	light.visible = true
	_light_left[i] = life

## Lights alive now (the lamps checks read it)
func lights_alive() -> int:
	return _lights.filter(func(l: OmniLight3D) -> bool: return l.visible).size()

## Steps the lights' time by `delta` (the frame does it; a frozen look shot calls it): a blast's or a shot's discs pull in
## to `pull` of its range over the beat and its energy fades after `hold` of it (LampLook.BLAST, LampLook.MUZZLE). True while one is alive.
func advance_lights(delta: float) -> bool:
	var busy := false
	for i in LIGHTS:
		if _light_left[i] <= 0.0:
			continue
		_light_left[i] -= delta
		if _light_left[i] <= 0.0:
			_lights[i].visible = false
			_light_blast[i] = false
			continue
		busy = true
		var look: Dictionary = LampLook.BLAST if _light_blast[i] else LampLook.MUZZLE
		var k := _light_left[i] / float(look.life) # 1 at the burst or shot, 0 at the end
		_lights[i].omni_range = float(look.range) * (float(look.pull) + (1.0 - float(look.pull)) * sqrt(k))
		_lights[i].light_energy = float(look.energy) * minf(1.0, k / (1.0 - float(look.hold)))
	return busy

# ---- drawing ------------------------------------------------------------------------------------

## Pieces live now (a recipe's own with `id`)
func live(id: StringName = &"") -> int:
	var n := 0
	for q in _quads:
		if q.live and (id == &"" or q.recipe == id):
			n += 1
	return n

## Every live piece that is drawn now
func shown() -> Array[Quad]:
	var out: Array[Quad] = []
	for q in _quads:
		if q.live and q.t >= 0.0:
			out.append(q)
	return out

## Where a piece is now and its half size
func place_of(q: Quad) -> Vector3:
	var t := maxf(q.t, 0.0)
	var base := q.at
	if q.anchor and is_instance_valid(q.anchor) and q.anchor.is_inside_tree():
		base = q.anchor.global_transform * q.local
	var went := q.speed * ((1.0 - exp(-q.drag * t)) / q.drag if q.drag > 0.0 else t)
	return base + q.heading * went + Vector3.UP * 0.5 * q.rise * t * t

func size_of(q: Quad) -> Vector2:
	var k := clampf(q.t / q.life, 0.0, 1.0)
	var ease := 1.0 - (1.0 - k) * (1.0 - k)
	return q.size.lerp(q.to, ease) * (1.0 - smoothstep(0.55, 1.0, k) if q.shrink else 1.0)

func _process(delta: float) -> void:
	var frame := Engine.get_process_frames()
	var busy := false
	for q in _quads:
		if not q.live:
			continue
		if q.born != frame:
			q.t += delta
		if q.t >= q.life or (q.anchor != null and not is_instance_valid(q.anchor)):
			q.live = false
			q.anchor = null
			continue
		busy = true
	busy = advance_lights(delta) or busy
	_write()
	if not busy:
		set_process(false)

func _write() -> void:
	var k := 0
	for q in _quads:
		if not q.live or q.t < 0.0:
			continue
		var size := size_of(q)
		if size.x < 0.002:
			continue
		var at := place_of(q)
		var x := Vector3(size.x, 0.0, 0.0)
		var y := Vector3(0.0, size.y, 0.0)
		var z := Vector3(0.0, 0.0, 1.0)
		if q.face != 0:
			var up := Vector3.UP if absf(q.heading.y) < 0.95 else Vector3.RIGHT
			var side := q.heading.cross(up).normalized()
			if q.face == 1:
				x = q.heading * size.x
				y = side * size.y
				z = q.heading.cross(side)
			else:
				x = side * size.x
				y = side.cross(q.heading).normalized() * size.y
				z = q.heading
		var o := k * 20
		for r in 3:
			_buffer[o + r * 4] = x[r]
			_buffer[o + r * 4 + 1] = y[r]
			_buffer[o + r * 4 + 2] = z[r]
			_buffer[o + r * 4 + 3] = at[r]
		_buffer[o + 12] = q.face
		_buffer[o + 13] = q.ink
		_buffer[o + 14] = 1.0 if q.own else 0.0
		_buffer[o + 15] = q.core
		_buffer[o + 16] = q.shape
		_buffer[o + 17] = q.t / q.life
		_buffer[o + 18] = q.seed
		_buffer[o + 19] = q.pal + 32 * q.cell
		k += 1
	_holder.visible = k > 0
	if k > 0:
		_mm.buffer = _buffer
	_mm.visible_instance_count = k
