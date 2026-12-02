extends "res://tests/lib/test_case.gd"
# Lane look: the light of every map keeps a unit's own colours (look study, 2026-11-30: lit, a unit stood up to dE 45 from
# its concept). Two causes, two bars: too much light summed up (skin went white, navy light blue), and shade lit by a
# blue sky alone (skin went grey-blue). And one look for one skin: the body, a role's body and a cutscene's actor wear it.
# Fails on 7e5acd6: noon 2.10, dusk 2.22, fog 2.24; sky share 1.00; gamma 0.72.

const MOST_LIGHT := 1.65 ## (sun + ambient + the skin's shade fill) x the skin's boost: what the brightest band gives
const MOST_SKY := 0.4 ## the sky's own colour in the ambient light
const SKINS := ["res://data/skins/blue.tres", "res://data/skins/red.tres"]

func run() -> void:
	for path: String in SKINS:
		var skin := load(path) as CharacterSkin
		check("%s: the texture's lightness is its own (gamma 1, boost 1), no per-channel lift" % path.get_file(), is_equal_approx(skin.albedo_gamma, 1.0) and is_equal_approx(skin.albedo_boost, 1.0),
			"gamma %.2f boost %.2f" % [skin.albedo_gamma, skin.albedo_boost])
		for id: StringName in MapRegistry.all_ids():
			var light: MapLight = MapRegistry.get_def(id).light
			var env := light.environment
			var sum := (light.sun_energy + env.ambient_light_energy + skin.shade_fill) * skin.albedo_boost
			check("%s on %s: the light a unit stands in sums to %.2f or less" % [path.get_file(), id, MOST_LIGHT], sum <= MOST_LIGHT and sum > 1.0, "%.2f" % sum)
			check("%s on %s: the sky is %d %% of the ambient colour or less" % [path.get_file(), id, int(MOST_SKY * 100)], env.ambient_light_sky_contribution <= MOST_SKY, "%.2f" % env.ambient_light_sky_contribution)
	if not need_private_assets("one look for one skin: the body and a role's body"):
		return
	await boot(3)
	await freeze_ai()
	for u in [team_units(BaseCharacter.Team.BLUE)[1], team_units(BaseCharacter.Team.RED)[1]]:
		var visual: Node = u.find_children("*", "CharacterVisual", true, false)[0]
		for role: StringName in Roles.ORDER:
			Roles.assign(u, role)
			await frames(3)
			var body := (visual.get("model") as Node).find_child("body", true, false) as MeshInstance3D
			var m := body.get_active_material(0) as ShaderMaterial
			var skin := visual.get("skin") as CharacterSkin
			check("%s as %s wears its skin's look" % [u.team, role], m != null and is_equal_approx(m.get_shader_parameter("shade_fill"), skin.shade_fill)
				and is_equal_approx(m.get_shader_parameter("albedo_gamma"), skin.albedo_gamma) and is_equal_approx(m.get_shader_parameter("band_soft"), skin.band_soft)
				and is_equal_approx(m.get_shader_parameter("rim_amount"), 0.6), str(m.get_shader_parameter("band_soft") if m else null))
	await unboot()
