extends RefCounted
# The flash gate's meter (WCAG 2.3.1, general flash threshold): frame by frame, how bright the screen-wide effects
# make the view, and how many flashes that adds up to in any one second. A headless engine draws no pixels, so it
# measures what the game puts on screen that can change a large part of the view at once:
#   - an overlay: a ColorRect, TextureRect or Panel that covers AREA_SHARE of the view or more (a damage tint, a
#     fade, a white flash). Its level is its alpha (modulate down the tree, its own colour, a shader's
#     strength/intensity/amount/alpha uniform) times the most it can move the luminance it covers (max(L, 1 - L));
#   - a light near the lens (an OmniLight3D or SpotLight3D: a muzzle flash, an explosion): a grid of rays from the
#     camera finds what each pixel shows, and the light's diffuse add on it (energy, the engine's omni attenuation,
#     N.L, ALBEDO). It counts only where the add is STEP or more on AREA_SHARE of the view or more.
# A flash is a pair of opposite changes of STEP (10 % of full brightness) or more; more than MAX_FLASHES in any one
# second fails. "Full screen" here is AREA_SHARE (25 %) of the view; WCAG's stricter area (25 % of any 10 degree
# field) is not measured.

const AREA_SHARE: float = 0.25
const STEP: float = 0.1
const MAX_FLASHES: int = 3
const ALBEDO: float = 0.5
const GRID := Vector2i(16, 9)
const FPS: int = 60
const SHADER_LEVELS: Array[String] = ["strength", "intensity", "amount", "alpha"]

## The screen-wide level of each sampled frame
var levels: Array[float] = []
## What made the level of the frame with the highest one (for a FAIL line)
var loudest: String = ""
var _loudest_level: float = -1.0

## Samples one frame of the tree's current view
func sample(tree: SceneTree) -> float:
	var view := tree.root.get_visible_rect()
	var level := 0.0
	var parts: PackedStringArray = []
	for node in tree.root.find_children("*", "Control", true, false):
		var control := node as Control
		if not (control is ColorRect or control is TextureRect or control is Panel) or not control.is_visible_in_tree():
			continue
		var covered := control.get_global_rect().intersection(view)
		if covered.get_area() < AREA_SHARE * view.get_area():
			continue
		var add := overlay_level(control)
		if add > 0.0:
			level += add
			parts.append("%s %.2f" % [control.name, add])
	var camera := tree.root.get_camera_3d()
	if camera:
		for node in tree.root.find_children("*", "Light3D", true, false):
			if node is DirectionalLight3D:
				continue
			var add := light_level(node as Light3D, camera)
			if add > 0.0:
				level += add
				parts.append("%s %.2f" % [node.name, add])
	levels.append(level)
	if level > _loudest_level:
		_loudest_level = level
		loudest = ", ".join(parts)
	return level

## An overlay's level: how far it can move the brightness under it
static func overlay_level(control: Control) -> float:
	var alpha := control.self_modulate.a
	var colour := Color.WHITE
	var item: Node = control
	while item is CanvasItem:
		alpha *= (item as CanvasItem).modulate.a
		item = item.get_parent()
	if control is ColorRect:
		colour = (control as ColorRect).color
		alpha *= colour.a
	var shader := control.material as ShaderMaterial
	if shader:
		for uniform in SHADER_LEVELS:
			var value: Variant = shader.get_shader_parameter(uniform)
			if value is float:
				alpha *= clampf(value, 0.0, 1.0)
				break
		var tint: Variant = shader.get_shader_parameter("tint")
		if tint is Color:
			colour = tint
	var lum := colour.get_luminance()
	return clampf(alpha, 0.0, 1.0) * maxf(lum, 1.0 - lum)

## A light's screen-wide level: the mean diffuse add over the view, when it adds STEP or more to AREA_SHARE of it
static func light_level(light: Light3D, camera: Camera3D) -> float:
	if not light.is_visible_in_tree() or light.light_energy <= 0.0:
		return 0.0
	var reach := 0.0
	if light is OmniLight3D:
		reach = (light as OmniLight3D).omni_range
	elif light is SpotLight3D:
		reach = (light as SpotLight3D).spot_range
	if reach <= 0.0 or camera.global_position.distance_to(light.global_position) > reach + camera.far:
		return 0.0
	var space := camera.get_world_3d().direct_space_state
	var size := camera.get_viewport().get_visible_rect().size
	var total := 0.0
	var lit := 0
	for gx in GRID.x:
		for gy in GRID.y:
			var pixel := Vector2((gx + 0.5) / GRID.x * size.x, (gy + 0.5) / GRID.y * size.y)
			var from := camera.project_ray_origin(pixel)
			var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + camera.project_ray_normal(pixel) * 200.0, 0b111))
			if hit.is_empty():
				continue
			var to_light: Vector3 = light.global_position - hit.position
			var d := to_light.length()
			if d >= reach:
				continue
			var x := d / reach
			var falloff := pow(maxf(1.0 - x * x * x * x, 0.0), 2.0) / maxf(pow(d, (light as OmniLight3D).omni_attenuation if light is OmniLight3D else 1.0), 0.0001)
			var add := minf(1.0, light.light_energy * falloff * maxf(0.0, (hit.normal as Vector3).dot(to_light / maxf(d, 0.0001))) * ALBEDO)
			total += add
			if add >= STEP:
				lit += 1
	var cells := GRID.x * GRID.y
	return total / cells if float(lit) / cells >= AREA_SHARE else 0.0

## The most flashes in any one second of the sampled frames: a flash is a pair of opposite changes of STEP or more
func max_flashes_per_second() -> int:
	var changes: Array[int] = [] # the frame of each change
	if levels.is_empty():
		return 0
	# a change ends when the level has come STEP back from the extreme the last change reached
	var low := levels[0]
	var high := levels[0]
	var going := 0 # 1 the last change went up, -1 down, 0 none yet
	for i in range(1, levels.size()):
		var v := levels[i]
		low = minf(low, v)
		high = maxf(high, v)
		if going <= 0 and v - low >= STEP:
			going = 1
			changes.append(i)
			high = v
		elif going >= 0 and high - v >= STEP:
			going = -1
			changes.append(i)
			low = v
	var most := 0
	for i in changes.size():
		var j := i
		while j < changes.size() and changes[j] - changes[i] < FPS:
			j += 1
		most = maxi(most, (j - i) / 2)
	return most
