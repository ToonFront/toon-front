class_name RoleDef
extends Resource
# One crew role (GAME_DESIGN 5): its job, its tool (button 1), its passive, its weapon family, the prop each faction
# wears and the squad orders it fits. Data only: data/roles/<id>.tres. The rules that read it live in scripts/roles/.
#
# Kits (M5) attach here: a kit is one bundle (a weapon, a gadget, a charged big moment) on buttons 2 and 3 (NetCmd
# KIT_1..KIT_3, owned by M5). Button 1 is always this role's tool, whatever kit is worn. `kits` stays empty in M4.

@export var id: StringName = &""
@export var display_name: String = ""
## The job in a few words (the deploy row shows it)
@export var job: String = ""
@export var tool_name: String = ""
## What the tool does, one line (the deploy row)
@export var tool_hint: String = ""
## Seconds between two uses of the tool (GAME_DESIGN 5: 12-20 s)
@export_range(12.0, 20.0) var tool_cooldown: float = 15.0
@export var passive: String = ""
## The weapon family the kits of this role draw from (M5)
@export var weapon_family: PackedStringArray = PackedStringArray()
## The prop worn above the shoulders: the Marines' and the Smugglers' (assets/roles/, tools/world_kit/roles.py)
@export var prop_marine: String = ""
@export var prop_smuggler: String = ""
## The squad orders (SquadOrder.Kind) this role is the first pick for: "Boarders push, Sappers hold, Lookouts
## flank, Cooks follow" (GAME_DESIGN 5). The scripted commander reads it through RoleOrders.
@export var order_kinds: PackedInt32Array = PackedInt32Array()

@export_group("Kit")
## Feature kits: button 2 (E), the role's gadget, and button 3 (Q), its big moment (charged from play). Each role's own:
## none is shared (2026-11-25). KitAbility sub-resources of this file.
@export var gadget: KitAbility = null
@export var moment: KitAbility = null

@export_group("Passive")
## A capture zone with this role in it fills this much faster (CapturePoint through Roles.capture_scale)
@export var capture_scale: float = 1.0
## An enemy this role spots stays spotted this long (Spyglass)
@export var spot_seconds: float = 0.0
## Self-heal out of a fight runs this much faster. Read by Roles.self_heal_scale; the regeneration that uses it
## comes with M5 (GAME_DESIGN 7.1: none is built before)
@export var self_heal_scale: float = 1.0
## Blast damage taken is multiplied by this. Read by Roles.blast_damage_scale; the blasts come with the keg mine
## (M13, feature cart) and the mortar (M5)
@export var blast_damage_scale: float = 1.0

@export_group("Clip")
## The body clip the tool's use plays (both faction GLBs), and its playback rate (ToolClips; feature install)
@export var tool_clip: StringName = &""
@export var tool_clip_speed: float = 1.0
## Lane kitfeel: the part of the clip that reads, in seconds of the clip (out 0: to its end)
@export var tool_clip_in: float = 0.0
@export var tool_clip_out: float = 0.0
## Where the left hand goes while it plays (unit space, x right, y up, -z ahead; ZERO: it stays on the gun)
@export var tool_hand: Vector3 = Vector3.ZERO
## What button 1 does, in 2-4 words (its HUD cell), and the line of at most 4 words its first uses show
@export var tool_verb: String = ""
@export var tool_line: String = ""

@export_group("Later")
## M8, after Test 1: the commander target of this role's verb (GAME_DESIGN 5: the spyglass intercepts the plan, the
## Sapper blows the commander's route, the Boarder raids its flag). Nothing reads it before then.
@export var commander_target: StringName = &""
## M5: the kits of this role (2 a role). Empty in M4.
@export var kits: Array[Resource] = []

## The prop this role wears on a team (BaseCharacter.Team)
func prop_for(team: int) -> String:
	return prop_marine if team == 0 else prop_smuggler

## Feature kits: the short text of button 1 on the touch screen (3 letters at most, like KitAbility.icon_text)
func tool_icon() -> String:
	return {&"boarder": "HK", &"lookout": "GLS", &"sapper": "BAG", &"cook": "POT"}.get(id, "TOOL")
