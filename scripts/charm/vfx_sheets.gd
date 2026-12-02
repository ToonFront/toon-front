class_name VfxSheets
extends Node3D
# Feature charm, step 6 part 2: the generated VFX sheets (design note 3, 2026-11-23) in the matching effects.
# One atlas (assets/vfx/vfx_atlas.png, 1024 x 768, cut by tools/charm/cut_vfx.py): a row of 8 sprites per effect.
#   powder_smoke  every black-powder shot (musket, rifle, pistol, blunderbuss: the 1780s white cloud) and the keg blast
#                 (at a muzzle: a sprite layer of its recipe, FxRecipes, drawn by ToonFX; wave 5)
#   muzzle_flash  no gun draws it since wave 5 (a muzzle is ToonFX shapes); its row stays in the atlas
#   keg_blast     every keg and mine burst
#   water_splash  where a shot or a keg lands in the sea (at or below the map's sea level)
#   starch_puff, tea_leaves  "sent packing" (SentPacking dresses its own puffs with dress())
# One node per tree, made on first use. Each effect has a small pool of one-shot emitters per device class; a full
# pool restarts its oldest emitter, so the draw calls never pass the sum of the pools (frame_cost() reports them).
# Each emitter is one draw call and one transparent surface. Particles pick a sprite of their row through the engine's
# per-particle random (Godot 4.3 particles take no seed; cosmetic only); the CPU side (jitter, sizes, which way the
# smoke drifts) draws from this node's own generator, seeded with SEED. No light and no overlay: the flash gate holds.

const GROUP := &"charm_vfx"
const ATLAS_PATH := "res://assets/vfx/vfx_atlas.png"
const ROWS: Array[StringName] = [&"powder_smoke", &"starch_puff", &"tea_leaves", &"water_splash", &"keg_blast", &"muzzle_flash"]
const COLS: int = 8
const ADDITIVE: Array[StringName] = [&"keg_blast"]
const SEED: int = 1780
## Emitters per effect per device class (DeviceClass.Kind order: desktop, chromebook, android, ios)
const POOL := {&"powder_smoke": [6, 2, 2, 2], &"keg_blast": [2, 1, 1, 1], &"water_splash": [2, 1, 1, 1]}
## Particles a burst (desktop, weak), life (s), speed (m/s), spread (deg), gravity (m/s2 up), size (m)
const LOOK := {
	&"powder_smoke": {"amount": [6, 3], "life": 1.6, "speed": Vector2(0.4, 1.2), "spread": 25.0, "gravity": 0.35, "size": Vector2(0.35, 0.6)},
	&"keg_blast": {"amount": [5, 3], "life": 0.45, "speed": Vector2(1.0, 3.0), "spread": 90.0, "gravity": 0.0, "size": Vector2(0.9, 1.5)},
	&"water_splash": {"amount": [4, 2], "life": 0.6, "speed": Vector2(1.5, 3.0), "spread": 25.0, "gravity": -6.0, "size": Vector2(0.3, 0.55)},
}
const SPLASH_ABOVE_SEA: float = 0.15 ## a landing this close above the sea's surface still splashes (the swell)

static var _materials: Dictionary = {}

var used: Dictionary = {} ## effect -> bursts made (the checks read it)
var _rng := RandomNumberGenerator.new()
var _pools: Dictionary = {} ## effect -> Array[GPUParticles3D]
var _until: Dictionary = {} ## effect -> Array[float]: when each emitter's last burst is over
var _kind: int = -1
var _time: float = 0.0
var _spent_us: int = 0 ## this frame's work so far (bursts, the sweep)
var _frame_us: int = 0 ## the last whole frame's work

static func for_tree(tree: SceneTree) -> VfxSheets:
	var fx := tree.get_first_node_in_group(GROUP) as VfxSheets
	if fx == null:
		fx = VfxSheets.new()
		fx.name = "VfxSheets"
		tree.root.add_child(fx)
	return fx

## A shot left `muzzle` and landed at `to` (WeaponBase.shot_resolved; surface 2 is a character). `id` is the weapon's
## (data/weapons/<id>.tres); without it the stats' own file tells (a held weapon's stats are a copy with no file)
static func on_shot(tree: SceneTree, muzzle: Vector3, to: Vector3, surface: int, stats: Resource, weapon: Node3D = null, own := false, blazing := false,
		id := &"") -> void:
	if tree == null or tree.root.has_node(^"NetServer"): # a match server draws nothing (nobody watches it)
		return
	var fx := for_tree(tree)
	var aim := (to - muzzle).normalized() if to != muzzle else Vector3.FORWARD
	if id == &"" and stats:
		id = StringName(stats.resource_path.get_file().get_basename())
	var toon := ToonFX.for_tree(tree)
	if toon:
		toon.muzzle(id, muzzle, aim, weapon, own, blazing)
	if surface != 2 and to != muzzle and to.y <= sea_level() + SPLASH_ABOVE_SEA:
		fx.burst(&"water_splash", to, Vector3.UP)

## A keg or a mine burst at `at` (ArmsKeg._burst)
static func on_keg(tree: SceneTree, at: Vector3) -> void:
	if tree == null or tree.root.has_node(^"NetServer"): # a match server draws nothing (nobody watches it)
		return
	GagKeg.note(at) # feature slapstick: a kill in this burst is the keg's gag
	LampLook.blast(tree, at) # lane lamps: the burst lights the units, ground and walls near it for a beat
	var fx := for_tree(tree)
	fx.burst(&"keg_blast", at, Vector3.UP)
	fx.burst(&"powder_smoke", at + Vector3.UP * 0.4, Vector3.UP)
	if at.y <= sea_level() + SPLASH_ABOVE_SEA:
		fx.burst(&"water_splash", at, Vector3.UP)

static func sea_level() -> float:
	var def := MapRegistry.active()
	return def.sea_level if def else -1000.0

## Dress an emitter of another effect (SentPacking's puffs) with its row of the atlas
static func dress(p: GPUParticles3D, effect: StringName) -> void:
	var process := p.process_material as ParticleProcessMaterial
	var row := ROWS.find(effect)
	if process == null or row < 0 or not ResourceLoader.exists(ATLAS_PATH):
		return
	process.anim_offset_min = float(row * COLS) / float(ROWS.size() * COLS)
	process.anim_offset_max = (float(row * COLS) + 7.99) / float(ROWS.size() * COLS)
	(p.draw_pass_1 as QuadMesh).material = material(ADDITIVE.has(effect))

static func material(additive: bool) -> StandardMaterial3D:
	if not _materials.has(additive):
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.vertex_color_use_as_albedo = true
		m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		m.billboard_keep_scale = true
		m.particles_anim_h_frames = COLS
		m.particles_anim_v_frames = ROWS.size()
		m.particles_anim_loop = false
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD if additive else BaseMaterial3D.BLEND_MODE_MIX
		m.albedo_texture = load(ATLAS_PATH)
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		_materials[additive] = m
	return _materials[additive]

func _enter_tree() -> void:
	add_to_group(GROUP)
	_rng.seed = SEED

## A sprite of this sheet was drawn by a recipe (ToonFX)
func note(effect: StringName) -> void:
	used[effect] = int(used.get(effect, 0)) + 1

func burst(effect: StringName, at: Vector3, dir: Vector3) -> void:
	if not POOL.has(effect):
		return
	var t0 := Time.get_ticks_usec()
	var kind := int(DeviceClass.current)
	if kind != _kind: # a new class: new pools of its size
		for list: Array in _pools.values():
			for old: Node in list:
				old.queue_free()
		_pools.clear()
		_until.clear()
		_kind = kind
	var pool: Array = _pools.get_or_add(effect, [])
	var until: Array = _until.get_or_add(effect, [])
	var slot := until.find(until.min()) if not until.is_empty() else -1
	if (slot < 0 or until[slot] > _time) and pool.size() < POOL[effect][kind]:
		pool.append(_make(effect, kind))
		until.append(0.0)
		slot = pool.size() - 1
	var p: GPUParticles3D = pool[slot]
	var process := p.process_material as ParticleProcessMaterial
	process.direction = (dir + Vector3(_rng.randf_range(-0.15, 0.15), _rng.randf_range(0.0, 0.2), _rng.randf_range(-0.15, 0.15))).normalized()
	p.global_position = at
	p.visible = true
	p.restart()
	p.emitting = true
	until[slot] = _time + p.lifetime
	used[effect] = int(used.get(effect, 0)) + 1
	_spent_us += Time.get_ticks_usec() - t0
	set_process(true)

func _make(effect: StringName, kind: int) -> GPUParticles3D:
	var look: Dictionary = LOOK[effect]
	var p := FxKit.emitter({"amount": look.amount[0 if kind == 0 else 1], "lifetime": look.life, "one_shot": true,
		"explosiveness": 0.95, "spread": look.spread, "speed": look.speed, "gravity": Vector3(0.0, look.gravity, 0.0),
		"size": look.size, "additive": ADDITIVE.has(effect)})
	p.name = "%s%d" % [effect, (_pools[effect] as Array).size()]
	add_child(p)
	dress(p, effect)
	return p

func _process(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	_time += delta
	var live := false
	for effect: StringName in _pools:
		var until: Array = _until[effect]
		for i in until.size():
			var p: GPUParticles3D = _pools[effect][i]
			if p.visible and until[i] <= _time:
				p.visible = false # a spent emitter costs no draw call
			live = live or p.visible
	_frame_us = _spent_us + Time.get_ticks_usec() - t0
	_spent_us = 0
	if not live:
		set_process(false)

## The cost of the sheets this frame: emitters drawn, transparent surfaces, particles alive (the emitters' amounts)
func frame_cost() -> Dictionary:
	var draw := 0
	var particles := 0
	for list: Array in _pools.values():
		for p: GPUParticles3D in list:
			if p.visible:
				draw += 1
				particles += p.amount
	return {"draw": draw, "transparent": draw, "particles": particles, "update_us": _frame_us}

## The most the pools can draw at once on a device class
static func draw_cap(kind: int) -> int:
	var total := 0
	for effect: StringName in POOL:
		total += int(POOL[effect][kind])
	return total
