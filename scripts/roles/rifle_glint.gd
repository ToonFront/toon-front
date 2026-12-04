class_name RifleGlint
extends Node3D
# Lane deadeye: the scope glint of a charged Long Rifle, the fair price of the one-shot (brief 1, "THE WARNING"). KitFx
# builds one under `Fx_glint` and shows it while the `glint` effect runs (RifleCharge marks it from 50 % charge, EV_FX
# carries it to clients). Each frame it sits at the rifle's muzzle, TOWARD_M nearer the camera so the Deadeye's own
# body does not cover it, and takes a size that holds PIXEL_RADIUS on a 768 px high view at any range and any zoom.
# The depth test stays on: a wall between the camera and the rifle hides it ("a free line"). The Deadeye and his
# mates do not see it. Names only FxKit (KitFx reaches this file, and WeaponBase reaches KitFx through RifleCharge).

const COLOR := Color("ffd98a") ## kit.PALETTE glass_warm (a glow colour)
const TOWARD_M: float = 0.4
const MIN_RADIUS_M: float = 0.25
## The core's radius on a 768 px high view, whatever the range and the viewer's zoom
const PIXEL_RADIUS: float = 9.0
const VIEW_H: float = 768.0
## The star's two rays: this many core radii long, this share of the core thick
const RAY_LONG: float = 4.0
const RAY_THICK: float = 0.3
const PULSE_HZ: float = 3.0

var unit: Node3D = null
var _core: MeshInstance3D
var _rays: Array[MeshInstance3D] = []
var _t: float = 0.0

func _init() -> void:
	_core = _dot("Core", 4.0)
	_rays = [_dot("RayH", 3.0), _dot("RayV", 3.0)]

func _dot(dot_name: String, energy: float) -> MeshInstance3D:
	var dot := MeshInstance3D.new()
	dot.name = dot_name
	dot.mesh = FxKit.quad()
	dot.material_override = FxKit.own_glow(false, energy, true)
	FxKit.tint(dot, COLOR)
	dot.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(dot)
	return dot

func _ready() -> void:
	var n := get_parent()
	while n != null and not (&"current_weapon" in n):
		n = n.get_parent()
	unit = n as Node3D

func _process(delta: float) -> void:
	_t += delta
	place(get_viewport().get_camera_3d())

## The core's radius in metres at `dist` metres from a camera of `fov_deg` (vertical)
static func radius_m(dist: float, fov_deg: float) -> float:
	return maxf(MIN_RADIUS_M, dist * PIXEL_RADIUS * 2.0 * tan(deg_to_rad(fov_deg) * 0.5) / VIEW_H)

## The unit whose eyes `camera` is (the local player: the camera hangs under it), or null (a free or replay camera)
static func viewer_of(camera: Node) -> Node:
	var n := camera
	while n != null and not (&"team" in n and &"health_component" in n):
		n = n.get_parent()
	return n

## Whether `viewer` (null: nobody's eyes) is shown the glint of `of_unit`: foes only
static func shown_to(of_unit: Node, viewer: Node) -> bool:
	return viewer == null or (viewer != of_unit and viewer.get(&"team") != of_unit.get(&"team"))

## Where the glint of `of_unit` starts: the muzzle of the weapon in its hand
static func muzzle(of_unit: Node3D) -> Vector3:
	var weapon: Node = of_unit.get(&"current_weapon")
	var point: Node3D = weapon.get(&"muzzle_point") if weapon else null
	return point.global_position if point else of_unit.global_position + Vector3(0.0, 1.4, 0.0)

## Puts the glint where `camera` sees it. False: hidden from that camera.
func place(camera: Camera3D) -> bool:
	visible = unit != null and camera != null and shown_to(unit, viewer_of(camera))
	if not visible:
		return false
	var from := muzzle(unit)
	var to_camera := camera.global_position - from
	var dist := to_camera.length()
	global_transform = Transform3D(Basis.IDENTITY, from + to_camera / maxf(dist, 0.001) * minf(TOWARD_M, dist * 0.5))
	var across := 2.0 * radius_m(dist, camera.fov) * (1.0 + 0.2 * absf(sin(_t * PI * PULSE_HZ))) # never under the bar
	_core.scale = Vector3.ONE * across
	_rays[0].scale = Vector3(across * RAY_LONG, across * RAY_THICK, 1.0)
	_rays[1].scale = Vector3(across * RAY_THICK, across * RAY_LONG, 1.0)
	return true
