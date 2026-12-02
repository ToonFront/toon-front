class_name CharacterSkin
extends Resource
# One character model and how a Trooper wears it: where the hit boxes sit on it, where the gun goes, and
# whether the model keeps its own materials. Each team has a skin in data/skins/ (CharacterVisual.pick_skin);
# a unit wears the first one whose model exists on disk.

## The model scene (a .glb). It must face glTF +Z with its feet at the origin and carry an AnimationPlayer
## with the clips idle, walk and jump (optional: back, strafe_l, strafe_r, death).
@export_file("*.glb", "*.tscn") var model_path: String = ""
## Used when fit_height_m is 0
@export var model_scale: float = 1.0
## Above 0: the model is scaled until it stands this tall, whatever size it was made at (model_scale is ignored)
@export var fit_height_m: float = 0.0
## true: paint the parts in flat team colours (an untextured model). false: keep the model's own textures.
@export var repaint_in_team_colours: bool = false
@export var outline_width_px: float = 2.0
## Multiplies the model's own colours
@export var albedo_boost: float = 1.0
## Below 1 lifts the dark parts of the model's texture more than its light parts (colour = texture ^ gamma)
@export var albedo_gamma: float = 1.0
## Share of the model's colour that shows even in full shade, so a unit in shadow does not sink to black
@export var shade_fill: float = 0.0
## How soft the edge between the lit and the shaded band is (toon_light.gdshaderinc's band_soft)
@export var band_soft: float = 0.05
## The share of the model's own normal map strength it wears (a 12,000-triangle body shows the map's noise at the edge)
@export var normal_share: float = 1.0

@export_group("Proportions (fractions of the model's measured height)")
@export var head_center: float = 0.9
@export var head_radius: float = 0.1
@export var body_center: float = 0.41
@export var body_size: Vector3 = Vector3(0.28, 0.79, 0.19)
@export var aim_height: float = 0.62
@export var marker_height: float = 1.14

@export_group("Mounts (metres, in the unit's own space)")
@export var weapon_mount: Vector3 = Vector3(0.28, 1.2, -0.5)
## Where the pistol sits, from the weapon mount: a rifle is shouldered, a pistol is held out in front of the chest
@export var pistol_offset: Vector3 = Vector3.ZERO

@export_group("Weapon hold (skinned models only)")
## What the arm bones' names start with ("mixamorig_" for RightArm, RightForeArm, RightHand and the Left ones).
## Empty: the model does not reach for the gun.
@export var bone_prefix: String = ""
## From the wrist joint to the middle of the palm, along the hand: the palm, not the wrist, goes on the grip
@export var palm_offset_m: float = 0.07
## Turns both hands about their own length (mirrored on the left), for a rig whose hands sit twisted on the grip
@export var hand_roll_deg: float = 0.0
## This skin's own guns ("" = the weapon scene's own model). The scene may carry its own Hold and MuzzlePoint.
@export_file("*.glb", "*.tscn") var smg_model_path: String = ""
@export_file("*.glb", "*.tscn") var pistol_model_path: String = ""
## This skin's own model of any weapon, by RoleCombat weapon id (&"long_rifle": the path of a GLB); wins over the two above
@export var weapon_models: Dictionary = {}
## A role's own body, by role id (&"boarder": the path of a GLB rigged on this skin's skeleton); RoleLook swaps it in
@export var role_bodies: Dictionary = {}

## The look ToonKit gives every model this skin wears: its own body, a role's, a cutscene's
func unit_look() -> Dictionary:
	return {"rim": 0.6, "boost": albedo_boost, "gamma": albedo_gamma, "fill": shade_fill, "band": band_soft, "normal": normal_share}

func exists() -> bool:
	return model_path != "" and ResourceLoader.exists(model_path)
