extends "res://tests/lib/test_case.gd"
# Pillar 8, "a calm, readable HUD" (lane calmhud). The desktop HUD at 1920x1080 and 1366x768, read from the live tree:
#
#   words    every on-screen hint and button is a word or a key name: no code of 3 letters or less (A2)
#   family   every HUD text control draws with the HUD theme's one font family
#   count    the elements visible in a fight frame (median over the judged frames) stay under COUNT_BUDGET
#   cover    on FRAMES seeded match frames, no HUD element or screen effect covers > COVER_MAX of a visible enemy (F3)
#   anchors  every Control anchored to fill its parent really fills it (the set_anchors_preset-in-_ready class)
#   roster   the top banner has one small head per player slot of each side: alive or fallen, bots marked, inside the banner
#   ring     button 3 (Q) is a charge ring whose fill is the charge share; a one-time "ready" tip the first time it fills
#
# Args: part=all|words|family|count|cover|anchors|ring|roster, seed=N, frames=N. Every check prints what it measured.

const Audit := preload("res://tests/lib/calmhud_audit.gd")
const SIZES := [["1920x1080", Vector2i(1920, 1080)], ["1366x768", Vector2i(1366, 768)]]
const FRAMES: int = 100
const COVER_MAX: float = 0.10
## The fight-frame element count on the base build was BASE_COUNT; the goal cuts it by at least 30 %
const BASE_COUNT: int = 29
const COUNT_BUDGET: int = 20

var part := "all"
var counts: Array = []
## How many judged frames each element was on screen in (path -> frames): says what the count is made of
var seen: Dictionary = {}

func run() -> void:
	timeout_sec = 900.0
	part = str(arg("part", "all"))
	await boot(int(arg("seed", 7)))
	await sim_seconds(8.0)
	if part in ["all", "words", "family", "anchors"]:
		await _each_size(_static_checks)
	if part in ["all", "ring"]:
		await _ring()
	if part in ["all", "roster"]:
		await _roster()
	if part in ["all", "cover", "count"]:
		await _cover(int(arg("frames", FRAMES)))
	if part in ["all", "cover"]:
		await _puppet_ghost()
	await unboot()

func _each_size(measure: Callable) -> void:
	var was := root.size
	for s: Array in SIZES:
		root.size = s[1]
		await frames(3)
		measure.call(str(s[0]))
	root.size = was
	await frames(2)

func _static_checks(size_name: String) -> void:
	var els := Audit.elements(root)
	for e: Dictionary in els:
		print("ELEMENT %s | %s | %s | ink %s | a %.2f | %s" % [size_name, e.kind, e.path, e.ink, e.alpha, str(e.text).replace("\n", " / ")])
	if part in ["all", "words"]:
		_words(els, size_name)
	if part in ["all", "family"]:
		_family(els, size_name)
	if part in ["all", "anchors"]:
		_anchors(size_name)

## 1. Words, not codes
func _words(els: Array, size_name: String) -> void:
	var keys := Audit.key_names()
	var bad: Array = []
	var seen := 0
	for e: Dictionary in els:
		if str(e.text) == "":
			continue
		seen += 1
		var codes := Audit.codes_in(str(e.text), keys)
		if not codes.is_empty():
			bad.append("%s '%s' -> %s" % [str(e.path).get_file(), e.text, ",".join(codes)])
	check("words %s: %d labels read, none a code" % [size_name, seen], seen > 0 and bad.is_empty(), "; ".join(bad))

## 2. One type family, the HUD theme's
func _family(els: Array, size_name: String) -> void:
	# the HUD theme (the HUD node's own theme; the project theme when the HUD sets none, as on the base)
	var hud := main_node.get_node_or_null("HUD")
	var consts: Dictionary = hud.get_script().get_script_constant_map() if hud and hud.get_script() else {}
	var theme: Theme = consts.get("HUD_THEME") as Theme
	if theme == null and str(ProjectSettings.get_setting("gui/theme/custom")) != "":
		theme = load(str(ProjectSettings.get_setting("gui/theme/custom")))
	var want := theme.default_font.get_font_name() if theme and theme.default_font else "(the theme names none)"
	var fams: Dictionary = {}
	for e: Dictionary in els:
		if e.node is Label or e.node is RichTextLabel or e.node is Button:
			var f := Audit.family_of(e.node)
			fams[f] = int(fams.get(f, 0)) + 1
	print("FAMILIES %s | %s | theme %s" % [size_name, fams, want])
	check("family %s: one family, the theme's" % size_name, fams.size() == 1 and fams.has(want), "families %s, theme %s" % [fams, want])

## 8. Anchored to fill = fills
func _anchors(size_name: String) -> void:
	var screen := root.get_visible_rect().size
	var bad: Array = []
	var n := 0
	for c: Control in root.find_children("*", "Control", true, false):
		if c.get_viewport() != root or not c.is_visible_in_tree():
			continue
		if not (is_zero_approx(c.anchor_left) and is_zero_approx(c.anchor_top) and is_equal_approx(c.anchor_right, 1.0) and is_equal_approx(c.anchor_bottom, 1.0)):
			continue
		var parent_size: Vector2 = c.get_parent_area_size()
		if parent_size.x < 2.0 or parent_size.y < 2.0:
			continue
		n += 1
		var want := parent_size + Vector2(c.offset_right - c.offset_left, c.offset_bottom - c.offset_top)
		if c.size.x < 2.0 or c.size.y < 2.0 or c.size.distance_to(want) > 1.0:
			bad.append("%s size %s (parent %s)" % [str(root.get_path_to(c)), c.size, parent_size])
	for named: Array in [["DamageArc", DamageArc], ["ToolMark", ToolMark]]:
		var found := root.find_children("*", "", true, false).filter(func(x: Node) -> bool: return is_instance_of(x, named[1]))
		for x: Control in found:
			print("SITE %s | %s | rect %s | screen %s" % [size_name, named[0], x.get_global_rect(), screen])
			if x.get_global_rect().size.distance_to(screen) > 1.0:
				bad.append("%s rect %s, want the screen %s" % [named[0], x.get_global_rect(), screen])
	check("anchors %s: %d fill-anchored controls fill their parent" % [size_name, n], n > 0 and bad.is_empty(), "; ".join(bad))

## 5. Button 3's charge ring and its one-time ready tip
func _ring() -> void:
	var p := player()
	var layer := main_node.get_node_or_null("RoleLayer")
	if p == null or layer == null:
		check("ring: a player and the role layer", false)
		return
	var st: RoleState = Roles.assign(p, &"cook")
	st.moment_charge = 0.0
	if layer.has_method("reset_ready_tip"):
		layer.call("reset_ready_tip")
	await frames(3)
	var ring := layer.get("moment_bar") as Control
	var is_ring := ring != null and ring.has_method("fill_share") and ring.is_visible_in_tree() # a ChargeRing (by name: the base has none)
	var want: float = st.role.moment.charge
	var shares: Array = []
	for f: float in [0.0, 0.4, 0.9]:
		st.moment_charge = want * f
		await frames(2)
		shares.append("%.2f->%.2f" % [f, float(ring.call("fill_share")) if is_ring else -1.0])
	var fill_ok := is_ring and shares.all(func(x: String) -> bool: return absf(float(x.get_slice("->", 0)) - float(x.get_slice("->", 1))) < 0.01)
	var tips0: int = int(layer.get("ready_tips")) if layer.get("ready_tips") != null else -1
	st.moment_charge = want
	await frames(2)
	var plate := layer.get("why_plate") as Control
	var label := layer.get("why_label") as Label
	var tip := label.text if label and plate and plate.is_visible_in_tree() else ""
	var over_q := plate != null and absf(plate.get_global_rect().get_center().x - ring.get_global_rect().get_center().x) < 2.0
	await sim_seconds(3.5)
	var gone := plate != null and not plate.is_visible_in_tree()
	st.moment_charge = 0.0 # used: it drains, then fills a second time
	await frames(2)
	st.moment_charge = want
	await frames(2)
	var again := plate != null and plate.is_visible_in_tree() and label.text.begins_with("Ready")
	var tips1: int = int(layer.get("ready_tips")) if layer.get("ready_tips") != null else -1
	print("RING | ring %s | shares %s | tip '%s' over Q %s | gone after 3.5 s %s | second fill shows it %s | tips %d -> %d" % [is_ring, shares, tip, over_q, gone, again, tips0, tips1])
	check("ring: button 3 is a charge ring and its fill is the charge share (%s)" % ", ".join(shares), fill_ok)
	check("ring: the first fill shows one tip over Q, '%s', gone after 3.5 s; the second fill shows none (tips %d -> %d)" % [tip, tips0, tips1],
		tip.begins_with("Ready") and tip.length() > 7 and over_q and gone and not again and tips0 == 0 and tips1 == 1)

## 6. Roster heads in the top banner
func _roster() -> void:
	var heads := main_node.get_node_or_null("HUD/TopBanner/RosterHeads") as Control
	if heads == null:
		check("roster: HUD/TopBanner/RosterHeads exists", false)
		return
	var p := player()
	var foe: BaseCharacter = null
	for c: BaseCharacter in characters():
		if c.team != p.team and not c.health_component.is_dead:
			foe = c
			break
	foe.health_component.take_damage(9999.0, false, null)
	await sim_seconds(0.5)
	var want := {"blue": team_units(BaseCharacter.Team.BLUE).size(), "red": team_units(BaseCharacter.Team.RED).size(),
		"dead": characters().filter(func(c: BaseCharacter) -> bool: return c.health_component.is_dead).size(),
		"bots": characters().filter(func(c: BaseCharacter) -> bool: return BotTag.is_bot(c)).size()}
	var got := {"blue": 0, "red": 0, "dead": 0, "bots": 0, "own": 0}
	for s: Dictionary in heads.get("slots"):
		got["blue" if int(s.team) == BaseCharacter.Team.BLUE else "red"] += 1
		got.dead += 0 if s.alive else 1
		got.bots += 1 if s.bot else 0
		got.own += 1 if s.own else 0
	var bad: Array = []
	await _each_size(func(size_name: String) -> void:
		var flags_rect := Rect2() # the three badges (their HBox spans the whole banner)
		for b: Control in (main_node.get_node("HUD/TopBanner/FlagsContainer") as Control).get_children():
			flags_rect = b.get_global_rect() if flags_rect.size == Vector2.ZERO else flags_rect.merge(b.get_global_rect())
		var banner := (main_node.get_node("HUD/TopBanner") as Control).get_global_rect()
		for pair: Array in heads.call("head_rects"):
			var r: Rect2 = (pair[1] as Rect2)
			r.position += heads.global_position
			if not banner.encloses(r) or r.intersects(flags_rect):
				bad.append("%s %s" % [size_name, r]))
	print("ROSTER | want %s | got %s | heads outside the banner or on the flags: %s" % [want, got, bad.slice(0, 4)])
	check("roster: one head per slot per side (%s), the fallen grey (%d), bots marked (%d), own head rimmed, all in the banner" % [got, got.dead, got.bots],
		got.blue == want.blue and got.red == want.red and got.dead == want.dead and got.dead >= 1 and got.bots == want.bots and got.own == 1 and bad.is_empty())

## 3 and 4. Seeded fight frames: the player stands behind a blue bot and aims at the enemy nearest to it
func _cover(want_frames: int) -> void:
	root.size = SIZES[0][1]
	var rng := RandomNumberGenerator.new()
	rng.seed = int(arg("seed", 7)) * 7919
	var p := player()
	var judged := 0
	var worst := 0.0
	var worst_line := ""
	var over: Array = []
	var why: Dictionary = {}
	var i := -1
	while judged < want_frames and i < want_frames * 4:
		i += 1
		await sim_seconds(0.6)
		p = player()
		if p == null or p.health_component.is_dead:
			why["dead"] = int(why.get("dead", 0)) + 1
			continue
		var pair := _fight_pair(p, rng)
		if pair.is_empty():
			why["no pair"] = int(why.get("no pair", 0)) + 1
			continue
		var buddy: BaseCharacter = pair[0]
		var target: BaseCharacter = pair[1]
		var side := (target.global_position - buddy.global_position).cross(Vector3.UP).normalized()
		var at := buddy.global_position + side * rng.randf_range(0.8, 1.4) * (1.0 if rng.randf() < 0.5 else -1.0)
		place(p, at, yaw_towards(at, target.global_position))
		for k in 2: # turn by what the camera still misses (the rig sits over a shoulder)
			await frames(2)
			var fwd := -p.camera.global_basis.z
			var to := body_point(target) - p.camera.global_position
			p.rotate_y(Vector2(fwd.x, fwd.z).angle_to(Vector2(to.x, to.z)) * -1.0)
		await aim_at(p, body_point(target))
		var screen := root.get_visible_rect().size
		var els := Audit.elements(root)
		var boxes := _enemy_boxes(p, screen)
		if boxes.is_empty():
			why["no box"] = int(why.get("no box", 0)) + 1
			continue
		judged += 1
		counts.append(els.size())
		for e: Dictionary in els:
			seen[e.path] = int(seen.get(e.path, 0)) + 1
		for b: Array in boxes:
			var share: Dictionary = Audit.cover_share(els, b[1], screen)
			if float(share.share) > worst:
				worst = share.share
				worst_line = "frame %d %s box %s: %.2f, most by %s (%.2f)" % [i, b[0], b[1], share.share, share.worst, share.worst_share]
			if float(share.share) > COVER_MAX:
				over.append("frame %d %s %.2f by %s" % [i, b[0], share.share, str(share.worst).get_file()])
	print("COVER frames judged %d of %d wanted (%d tried) | worst %s | skipped %s" % [judged, want_frames, i + 1, worst_line, why])
	if part in ["all", "cover"]:
		check("cover: %d frames judged, no enemy > %d %% covered" % [judged, roundi(COVER_MAX * 100.0)], judged > 0 and over.is_empty(),
			"%d over: %s" % [over.size(), "; ".join(over.slice(0, 8))])
	counts.sort()
	var median: int = counts[counts.size() / 2] if not counts.is_empty() else -1
	print("COUNT fight-frame elements at 1920x1080: median %d (min %d max %d, %d frames) | base %d budget %d" % [median,
		counts.min() if not counts.is_empty() else -1, counts.max() if not counts.is_empty() else -1, counts.size(), BASE_COUNT, COUNT_BUDGET])
	if part in ["all", "count"]:
		check("count: fight frame median %d <= budget %d (base %d, -30 %%)" % [median, COUNT_BUDGET, BASE_COUNT],
			median > 0 and COUNT_BUDGET > 0 and median <= COUNT_BUDGET)
		_print_frame_list()
		var paths: Array = seen.keys()
		paths.sort_custom(func(a: String, b: String) -> bool: return int(seen[a]) > int(seen[b]))
		for k: String in paths:
			print("SEEN %3d of %d | %s" % [seen[k], counts.size(), k])

func _print_frame_list() -> void:
	for e: Dictionary in Audit.elements(root):
		print("FIGHT %s | %s | %s" % [e.kind, e.path, str(e.text).replace("\n", " / ")])

## A living mate of the player and an enemy it can see (eye to chest, no wall), in seeded random order; [] if none
func _fight_pair(p: Player, rng: RandomNumberGenerator) -> Array:
	var blues: Array = team_units(p.team).filter(func(c: BaseCharacter) -> bool: return c != p and not c.health_component.is_dead)
	var reds: Array = characters().filter(func(c: BaseCharacter) -> bool: return c.team != p.team and not c.health_component.is_dead)
	var space := p.get_world_3d().direct_space_state
	for k in blues.size():
		var j := rng.randi_range(k, blues.size() - 1)
		var tmp: Variant = blues[k]
		blues[k] = blues[j]
		blues[j] = tmp
		var b: BaseCharacter = blues[k]
		var eye := b.global_position + Vector3.UP * head_height(b)
		var best: BaseCharacter = null
		for r: BaseCharacter in reds:
			var d := r.global_position.distance_to(b.global_position)
			if d > 80.0 or (best and d >= best.global_position.distance_to(b.global_position)):
				continue
			var q := PhysicsRayQueryParameters3D.create(eye, body_point(r))
			q.exclude = [b.get_rid(), p.get_rid()]
			var hit := space.intersect_ray(q)
			if hit.is_empty() or hit.collider == r or hit.collider is BaseCharacter:
				best = r
		if best:
			return [b, best]
	return []

## [name, screen box] of each enemy the camera sees (in front, on screen, not behind a wall)
func _enemy_boxes(p: Player, screen: Vector2) -> Array:
	var cam := root.get_camera_3d()
	var out: Array = []
	if cam == null:
		return out
	var space := p.get_world_3d().direct_space_state
	for c: BaseCharacter in characters():
		if c.team == p.team or c.health_component.is_dead or not c.is_visible_in_tree():
			continue
		var chest := body_point(c)
		if cam.is_position_behind(chest):
			continue
		var q := PhysicsRayQueryParameters3D.create(cam.global_position, chest)
		q.exclude = [p.get_rid()]
		var hit := space.intersect_ray(q)
		if not hit.is_empty() and hit.collider != c and not (hit.collider is BaseCharacter):
			continue
		var h := head_height(c)
		var box := Rect2()
		var first := true
		for y: float in [0.0, h]:
			for dx: float in [-0.45, 0.45]:
				for dz: float in [-0.45, 0.45]:
					var pt := c.global_position + Vector3(dx, y, dz)
					if cam.is_position_behind(pt):
						continue
					var s := cam.unproject_position(pt)
					box = Rect2(s, Vector2.ZERO) if first else box.expand(s)
					first = false
		box = box.intersection(Rect2(Vector2.ZERO, screen))
		if box.get_area() >= 64.0:
			out.append([c.name, box])
	return out


## Lane fuse (item 11): planted, not sampled. A commander speaks, an enemy stands where the puppet is drawn: the puppet
## ghosts, so the enemy is covered no more than COVER_MAX (the sampled check above met this case on 1 frame in 100)
func _puppet_ghost() -> void:
	root.size = SIZES[0][1]
	var p := player()
	var card := main_node.find_child("RadioCard", true, false) as RadioCard
	var foe: BaseCharacter = null
	for c: BaseCharacter in characters():
		if p and c.team != p.team and not c.health_component.is_dead:
			foe = c
			break
	if p == null or p.health_component.is_dead or card == null or foe == null:
		check("planted: a commander's puppet over an enemy ghosts (enemy covered <= %d %% by it)" % roundi(COVER_MAX * 100.0), false, "no player, card or foe")
		return
	card.enqueue({"team": p.team, "announcer": false, "commander": CommanderCast.of_team(p.team), "intercepted": false,
		"priority": 2, "text": "Hold that flag, all of you!"})
	await frames(2)
	var puppet := card.portrait.puppet
	var cam := root.get_camera_3d()
	var screen := root.get_visible_rect().size
	var rect := puppet.get_global_rect()
	# the part of the puppet that rises above the card (the card's own slot is the card's, judged by the sample above)
	var above := Rect2(rect.position, Vector2(rect.size.x, maxf(card.get_global_rect().position.y - rect.position.y, 1.0)))
	place(foe, cam.project_position(above.get_center(), 20.0) - Vector3(0.0, head_height(foe) * 0.5, 0.0), 0.0)
	await frames(2)
	var box := Rect2()
	var first := true
	for y: float in [0.0, head_height(foe)]:
		for dx: float in [-0.45, 0.45]:
			for dz: float in [-0.45, 0.45]:
				var sp := cam.unproject_position(foe.global_position + Vector3(dx, y, dz))
				box = Rect2(sp, Vector2.ZERO) if first else box.expand(sp)
				first = false
	box = box.intersection(Rect2(Vector2.ZERO, screen))
	# the puppet's own share (the card under it is the card's, judged by the sample above)
	var mine := Audit.elements(root).filter(func(e: Dictionary) -> bool: return e.node == puppet or puppet.is_ancestor_of(e.node))
	var share: Dictionary = Audit.cover_share(mine, box, screen)
	check("planted: a commander's puppet over an enemy ghosts (enemy covered <= %d %% by it)" % roundi(COVER_MAX * 100.0),
		puppet.visible and box.intersects(rect) and float(share.share) <= COVER_MAX,
		"puppet visible %s, alpha %.2f, rect %s, enemy box %s, covered %.2f by %s" % [puppet.visible, puppet.modulate.a, rect, box, share.share, str(share.worst).get_file()])

