class_name GagKeg
extends RefCounted
# Feature slapstick: where and when the last keg bursts were. VfxSheets.on_keg writes it, KillGags reads it (a kill in a
# burst is the keg's gag). It is its own file with no other class in it on purpose: VfxSheets is loaded by every
# weapon (weapon_fx.gd), and a weapon script that reaches KillGags reaches SentPacking, the roles and GameManager,
# whose bot scene loads the weapons again: a load cycle that breaks bot.tscn (2026-11-25).

const REACH_M: float = 9.0
const FRAMES: int = 20
const KEEP: int = 8

static var _kegs: Array = [] # [at, physics frame]

static func note(at: Vector3) -> void:
	_kegs.append([at, Engine.get_physics_frames()])
	if _kegs.size() > KEEP:
		_kegs.pop_front()

static func near(at: Vector3, frame: int) -> bool:
	for k: Array in _kegs:
		if absi(int(k[1]) - frame) <= FRAMES and (k[0] as Vector3).distance_to(at) <= REACH_M:
			return true
	return false
