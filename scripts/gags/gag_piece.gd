class_name GagPiece
extends Node3D
# Lane gags: one world gag at one spot of the map (WorldGags makes them). It is built once from small primitive meshes
# (and the wildlife models where one exists), with no collision and in no group the match reads, so it moves no unit and
# blocks no shot: pure look. It acts when WorldGags pokes it (a unit near, a shot landing near, a KO near) and its
# cooldown has passed; then it plays its one-to-three-second cartoon on its own clock and its sound.
# Size rule (brief item 4): no moving part is bigger than a unit's torso, and nothing hangs at head height between a
# shooter and a target for longer than HIDE_S.

const HIDE_S := 0.5
## The leaping fish's size (at 1.6 its spinning box passed 0.9 m at body height for 0.65 s: gags_tools "world")
const FISH_SCALE := 1.1

## Per kind: reach of a unit (m, flat), of a shot's end point, of a KO; the cooldown (s); how long the cartoon runs (s)
const TUNE := {
	&"crab_pinch": {"unit": 5.0, "shot": 2.0, "kill": 6.0, "cool": 6.0, "run": 2.2},
	&"barrel_roll": {"unit": 1.6, "shot": 1.8, "kill": 4.0, "cool": 5.0, "run": 3.0},
	&"stall_boing": {"unit": 3.2, "shot": 2.5, "kill": 6.0, "cool": 4.0, "run": 1.2},
	&"bell_ring": {"unit": 1.8, "shot": 2.2, "kill": 8.0, "cool": 4.0, "run": 1.6},
	&"buoy_honk": {"unit": 15.0, "shot": 6.0, "kill": 16.0, "cool": 6.0, "run": 1.2}, # out at sea: few come near
	&"chest_burst": {"unit": 1.4, "shot": 1.8, "kill": 5.0, "cool": 6.0, "run": 1.6},
	&"wash_flap": {"unit": 3.0, "shot": 2.5, "kill": 6.0, "cool": 5.0, "run": 1.4},
	&"gull_queue": {"unit": 6.0, "shot": 4.0, "kill": 10.0, "cool": 7.0, "run": 3.0},
	&"hen_scatter": {"unit": 4.5, "shot": 4.0, "kill": 8.0, "cool": 6.0, "run": 2.6},
	&"fish_leap": {"unit": 14.0, "shot": 6.0, "kill": 16.0, "cool": 6.0, "run": 1.3},
}
const C_WOOD := Color("7a4a2a")
const C_WOOD_DARK := Color("4f2f1c")
const C_BRASS := Color("c9973a")
const C_BONE := Color("e6dcc6")
const C_RED := Color("9e2f2a")
const C_NAVY := Color("24427a")
const C_CANVAS := Color("e3d4b0")
const C_ROPE := Color("c8ae7a")
const C_LEAF := Color("5f9e45")
const C_IRON := Color("3b3f47")
const C_TILE := Color("c2603c")
const C_FISH := Color("aab4bc")
const MODEL := "res://assets/props/%s/%s.glb"

var kind: StringName
var spot_name: StringName
var home := Vector3.ZERO
## Seconds since it last acted (INF: never), and where from
var since: float = INF
var cause := Vector3.ZERO
var acts: int = 0
var parts: Array[Node3D] = []
var blobs: Array[MeshInstance3D] = []
var player: AudioStreamPlayer3D = null
var _rng := RandomNumberGenerator.new()
var _seeds := PackedFloat32Array()
var _rest: Array[Transform3D] = []
var _stall: Array[Node3D] = []
## The water's height, and the map bodies this piece stands in (the stall it borrows): the seen ray skips them
var sea_level: float = 0.0
var own_rids: Array[RID] = []
var _stall_rest: Array[Transform3D] = []

static func make(gag_kind: StringName, spot: MapSpot, sea_y: float) -> GagPiece:
	var p := GagPiece.new()
	p.kind = gag_kind
	p.spot_name = spot.name
	p.name = "Gag_%s" % spot.name
	var y := Terrain.height(spot.position.x, spot.position.z)
	p.home = Vector3(spot.position.x, y, spot.position.z)
	if gag_kind == &"buoy_honk" or gag_kind == &"fish_leap": # out in the water, seaward (+z) of the shore spot
		p.home = Vector3(spot.position.x, sea_y, spot.position.z + (6.0 if gag_kind == &"buoy_honk" else 4.5))
	p.sea_level = sea_y
	p._rng.seed = hash(String(spot.name))
	return p

## Where a viewer looks at the piece: the centre of what it draws (its meshes, or the stall it borrows), never under
## the water (the seen ray aims here; ruling 14)
func view_point() -> Vector3:
	var box := AABB()
	var any := false
	var meshes: Array = find_children("*", "MeshInstance3D", true, false)
	meshes.append_array(_stall)
	for m in meshes:
		var mi := m as MeshInstance3D
		if mi == null or not mi.is_inside_tree():
			continue
		var b := mi.global_transform * mi.get_aabb()
		box = b if not any else box.merge(b)
		any = true
	var at := box.get_center() if any else home + Vector3.UP
	at.y = maxf(at.y, sea_level + 0.3)
	return at

func tune(key: String) -> float:
	return float((TUNE[kind] as Dictionary)[key])

func _ready() -> void:
	position = home
	match kind:
		&"crab_pinch": _add_model(&"crab", Vector3(0, -0.12, 0), 1.6)
		&"barrel_roll":
			var b := _box_or_cyl(Vector3(0.55, 0.9, 0.55), C_WOOD, true, Vector3(0, 0.45, 0))
			for y in [0.15, 0.75]:
				_attach(b, _cyl_mesh(0.29, 0.06, C_IRON), Vector3(0, y - 0.45, 0))
		&"stall_boing":
			_find_stall()
			for i in 5:
				_blob(0.13, C_RED if i % 2 == 0 else Color("c99a2e"))
		&"bell_ring":
			_box_or_cyl(Vector3(0.14, 2.9, 0.14), C_WOOD_DARK, false, Vector3(0, 1.45, 0)) # tall: the bell swings over head height
			_box_or_cyl(Vector3(0.9, 0.12, 0.12), C_WOOD_DARK, false, Vector3(0.35, 2.8, 0))
			var bell := Node3D.new()
			bell.position = Vector3(0.65, 2.74, 0)
			add_child(bell)
			parts.append(bell)
			var cup := MeshInstance3D.new()
			var cm := CylinderMesh.new()
			cm.top_radius = 0.13
			cm.bottom_radius = 0.26
			cm.height = 0.36
			cup.mesh = cm
			cup.material_override = ToonKit.flat(C_BRASS)
			cup.position = Vector3(0, -0.22, 0)
			bell.add_child(cup)
			for i in 6:
				_blob(0.07, C_BRASS)
		&"buoy_honk":
			var buoy := _box_or_cyl(Vector3(0.7, 1.1, 0.7), C_RED, true, Vector3(0, 0.3, 0))
			_attach(buoy, _cyl_mesh(0.36, 0.2, C_BONE), Vector3(0, 0.05, 0))
			_attach(buoy, _cyl_mesh(0.12, 0.5, C_IRON), Vector3(0, 0.75, 0))
			for i in 4:
				_blob(0.22, C_BONE)
		&"chest_burst":
			_box_or_cyl(Vector3(0.9, 0.6, 0.65), C_WOOD, false, Vector3(0, 0.3, 0))
			_box_or_cyl(Vector3(0.95, 0.12, 0.7), C_WOOD_DARK, false, Vector3(0, 0.66, 0))
			for i in 10:
				_blob(0.1, C_LEAF if i % 3 else Color("3f7a3a"))
		&"wash_flap":
			_box_or_cyl(Vector3(0.1, 2.6, 0.1), C_WOOD_DARK, false, Vector3(-2.0, 1.3, 0))
			_box_or_cyl(Vector3(0.1, 2.6, 0.1), C_WOOD_DARK, false, Vector3(2.0, 1.3, 0))
			var rope := _box_or_cyl(Vector3(4.0, 0.03, 0.03), C_ROPE, false, Vector3(0, 2.45, 0))
			rope.name = "Rope"
			parts.clear()
			for i in 4:
				var cloth := Node3D.new()
				cloth.position = Vector3(-1.4 + 0.95 * i, 2.45, 0)
				add_child(cloth)
				var m := MeshInstance3D.new()
				var bm := BoxMesh.new()
				bm.size = Vector3(0.55, 0.7 if i != 2 else 0.35, 0.03)
				m.mesh = bm
				m.material_override = ToonKit.flat([C_CANVAS, C_NAVY, C_RED, C_BONE][i])
				m.position = Vector3(0, -bm.size.y * 0.5, 0)
				cloth.add_child(m)
				parts.append(cloth)
		&"gull_queue":
			for i in 3:
				_add_model(&"gull", Vector3(-0.8 + 0.8 * i, 0.0, 0.0), 1.0)
		&"hen_scatter":
			for i in 3:
				_add_model(&"hen", Vector3(cos(i * 2.1) * 0.7, 0.0, sin(i * 2.1) * 0.7), 1.0)
			for i in 8:
				_blob(0.08, C_BONE)
		&"fish_leap":
			_add_model(&"fish", Vector3(0, -0.6, 0), FISH_SCALE)
			for i in 6:
				_blob(0.16, Color("cfe6ee"))
	for p in parts:
		_rest.append(p.transform)
	for b in blobs:
		b.visible = false
	_seeds.resize(16)
	for i in 16:
		_seeds[i] = _rng.randf()
	player = AudioStreamPlayer3D.new()
	player.stream = GagSounds.stream(kind)
	player.bus = KillGags.BUS
	player.max_distance = 70.0
	player.unit_size = 12.0
	player.position = Vector3(0, 1.0, 0)
	add_child(player)
	_pose(INF)

## Pokes it: it acts if its cooldown is over. Returns true when it acted.
func poke(from: Vector3) -> bool:
	if since < tune("cool"):
		return false
	since = 0.0
	cause = from
	acts += 1
	if player and player.is_inside_tree() and player.stream:
		player.play()
	return true

func busy() -> bool:
	return since < tune("run")

func tick(delta: float) -> void:
	var was := since
	since += delta
	if was < tune("run") + 0.1:
		_pose(since)

# ---- the cartoons ----------------------------------------------------------------------------------------------

func _pose(t: float) -> void:
	var run := tune("run")
	var on := t < run
	var u := clampf(t / run, 0.0, 1.0) if on else 1.0
	var away := Vector3(home.x - cause.x, 0.0, home.z - cause.z)
	away = away.normalized() if away.length() > 0.05 else Vector3.FORWARD
	for b in blobs:
		b.visible = false
	match kind:
		&"crab_pinch":
			var c := parts[0]
			var toward := -away
			var reach := minf(2.5, Vector2(cause.x - home.x, cause.z - home.z).length())
			var go := 0.0
			if on:
				go = smoothstep(0.1, 0.4, u) * (1.0 - smoothstep(0.6, 0.95, u))
			var pop := 0.18 if on and u > 0.04 and u < 0.97 else 0.0
			var snap := 1.0 + (0.35 * absf(sin(t * 30.0)) if on and u > 0.4 and u < 0.6 else 0.0)
			c.transform = Transform3D(Basis.looking_at(toward.rotated(Vector3.UP, PI * 0.5), Vector3.UP).scaled(Vector3(snap, 1.0, snap) * 1.6), _rest[0].origin + toward * reach * go + Vector3(0, pop, 0))
		&"barrel_roll":
			var b := parts[0]
			if not on:
				b.transform = _rest[0]
				return
			var dist := 3.2
			var side := away.cross(Vector3.UP).normalized()
			var tip := smoothstep(0.0, 0.08, u) * (1.0 - smoothstep(0.5, 0.6, u))
			var along := dist * smoothstep(0.05, 0.5, u) * (1.0 - smoothstep(0.62, 1.0, u))
			var roll := along / 0.28 # it rolls on its side, radius 0.28
			var wobble := sin(t * 18.0) * 0.25 * (smoothstep(0.6, 0.65, u) * (1.0 - u))
			var basis := Basis(side, -PI * 0.5 * tip) * Basis(Vector3.UP, roll * tip) * Basis(away, wobble)
			var lift := 0.28 * tip - 0.45 * tip + (0.5 * sin(smoothstep(0.5, 0.62, u) * PI))
			b.transform = Transform3D(basis, Vector3(0, 0.45 + lift, 0) + away * along)
		&"stall_boing":
			var k := 0.0
			if on:
				k = sin(t * 18.0) * exp(-t * 3.5) * 0.14
			for i in _stall.size():
				var r := _stall_rest[i]
				_stall[i].transform = Transform3D(r.basis.scaled(Vector3(1.0 + k * 0.5, 1.0 - k, 1.0 + k * 0.5)), r.origin)
			if on:
				for i in blobs.size():
					var lt := t - 0.05 * i
					if lt < 0.0 or lt > 0.9:
						continue
					var a := TAU * _seeds[i]
					blobs[i].visible = true
					blobs[i].position = Vector3(cos(a) * (0.6 + 1.2 * lt), 2.7 + 5.0 * lt - 9.0 * lt * lt, sin(a) * (0.6 + 1.2 * lt))
		&"bell_ring":
			var bell := parts[2]
			var swing := sin(t * 11.0) * exp(-t * 2.2) * 0.7 if on else 0.0
			bell.transform = Transform3D(Basis(Vector3.BACK, swing), _rest[2].origin)
			if on and t < 0.6:
				for i in blobs.size():
					var a := TAU * float(i) / blobs.size()
					var r := 0.3 + 2.2 * t
					blobs[i].visible = true
					blobs[i].position = _rest[2].origin + Vector3(cos(a) * r, -0.2 + sin(a) * r * 0.5, sin(a) * r * 0.4)
		&"buoy_honk":
			var b := parts[0]
			var bob := sin(t * 9.0) * 0.08 * (1.0 - u) if on else 0.0
			var k := sin(t * 14.0) * exp(-t * 4.0) * 0.35 if on else 0.0
			b.transform = Transform3D(Basis(away.cross(Vector3.UP).normalized(), k * 0.5).scaled(Vector3(1.0 - k * 0.4, 1.0 + k, 1.0 - k * 0.4)), _rest[0].origin + Vector3(0, bob, 0))
			if on and t < 0.7:
				for i in blobs.size():
					var lt := t - 0.08 * i
					if lt < 0.0:
						continue
					blobs[i].visible = true
					blobs[i].scale = Vector3.ONE * (1.0 + 2.0 * lt)
					blobs[i].position = Vector3(0, 1.4 + 2.2 * lt, 0)
		&"chest_burst":
			var lid := parts[1]
			if on:
				var h := 2.4 * sin(clampf(t / 0.9, 0.0, 1.0) * PI)
				lid.transform = Transform3D(Basis(Vector3.RIGHT, t * 9.0 if t < 0.9 else 0.0), _rest[1].origin + Vector3(0, h, 0))
				for i in blobs.size():
					if t > 1.1:
						break
					var a := TAU * _seeds[i]
					var sp := 1.0 + 1.5 * _seeds[i + 1]
					blobs[i].visible = true
					blobs[i].position = Vector3(cos(a) * sp * t, 0.7 + 4.0 * t - 6.0 * t * t, sin(a) * sp * t)
			else:
				lid.transform = _rest[1]
		&"wash_flap":
			for i in parts.size():
				var flap := sin(t * 16.0 + i) * exp(-t * 2.0) * 1.2 if on else 0.0
				parts[i].transform = Transform3D(Basis(Vector3.RIGHT, flap + (away.z * 0.6 if on and t < 0.3 else 0.0)), _rest[i].origin)
			if on and t > 0.2: # the sock lets go and falls (it is back on the line when the cartoon ends)
				var ft := t - 0.2
				var y := maxf(0.15, 2.45 - 4.9 * ft * ft)
				parts[2].transform = Transform3D(Basis(Vector3.BACK, ft * 6.0), Vector3(_rest[2].origin.x + away.x * ft, y + 0.35, away.z * ft))
		&"gull_queue":
			for i in parts.size():
				var lt := t - 0.18 * i
				var g := parts[i]
				if not on or lt < 0.0:
					g.transform = _rest[i]
					continue
				var side := Vector3(0, 0, 1.6 if i % 2 == 0 else -1.6) + away * 0.6
				var out := smoothstep(0.0, 0.5, lt) * (1.0 - smoothstep(1.5, 2.4, lt))
				var hop := absf(sin(lt * 6.0)) * 0.9 * (1.0 - smoothstep(0.5, 1.6, lt))
				var flap := sin(lt * 40.0) * 0.3 * (1.0 - smoothstep(0.4, 1.0, lt))
				g.transform = Transform3D(_rest[i].basis * Basis(Vector3.FORWARD, flap), _rest[i].origin + side * out + Vector3(0, hop, 0))
		&"hen_scatter":
			for i in parts.size():
				var h := parts[i]
				if not on:
					h.transform = _rest[i]
					continue
				var dir := (_rest[i].origin + away * 0.6).normalized()
				var out := 1.8 * smoothstep(0.0, 0.4, u) * (1.0 - smoothstep(0.55, 1.0, u))
				var hop := maxf(0.0, sin(t * 7.0 + i)) * 0.8 * (1.0 - smoothstep(0.3, 0.6, u))
				h.transform = Transform3D(_rest[i].basis * Basis(Vector3.FORWARD, sin(t * 30.0) * 0.4 * (1.0 - u)), _rest[i].origin + dir * out + Vector3(0, hop, 0))
			if on and t < 0.7:
				for i in blobs.size():
					var a := TAU * _seeds[i]
					blobs[i].visible = true
					blobs[i].position = Vector3(cos(a) * 1.6 * t, 0.5 + 2.5 * t - 3.0 * t * t, sin(a) * 1.6 * t)
		&"fish_leap":
			var f := parts[0]
			if not on:
				f.transform = _rest[0]
				return
			var toward := -away
			var arc := sin(u * PI)
			f.transform = Transform3D(Basis.looking_at(toward + Vector3(0, cos(u * PI) * 1.2, 0), Vector3.UP).rotated(toward, t * 10.0).scaled(Vector3.ONE * FISH_SCALE),
				Vector3(0, -0.2 + 2.8 * arc, 0) + toward * 2.5 * u)
			for i in blobs.size():
				var lt := t if u < 0.5 else t - run * 0.95
				if lt < 0.0 or lt > 0.35:
					continue
				var a := TAU * float(i) / blobs.size()
				blobs[i].visible = true
				blobs[i].position = (Vector3.ZERO if u < 0.5 else toward * 2.5) + Vector3(cos(a) * 1.5 * lt, 1.2 * lt, sin(a) * 1.5 * lt)

# ---- building ----------------------------------------------------------------------------------------------------

func _box_or_cyl(size: Vector3, color: Color, round: bool, at: Vector3) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	if round:
		var c := CylinderMesh.new()
		c.top_radius = size.x * 0.5
		c.bottom_radius = size.x * 0.5
		c.height = size.y
		c.radial_segments = 12
		c.rings = 1
		m.mesh = c
	else:
		var b := BoxMesh.new()
		b.size = size
		m.mesh = b
	m.material_override = ToonKit.flat(color)
	m.position = at
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(m)
	parts.append(m)
	return m

func _cyl_mesh(radius: float, height: float, color: Color) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	var c := CylinderMesh.new()
	c.top_radius = radius
	c.bottom_radius = radius
	c.height = height
	c.radial_segments = 12
	c.rings = 1
	m.mesh = c
	m.material_override = ToonKit.flat(color)
	return m

func _attach(to: Node3D, child: MeshInstance3D, at: Vector3) -> void:
	child.position = at
	to.add_child(child)

func _blob(radius: float, color: Color) -> void:
	var m := MeshInstance3D.new()
	var s := SphereMesh.new()
	s.radius = radius
	s.height = radius * 2.0
	s.radial_segments = 8
	s.rings = 4
	m.mesh = s
	m.material_override = ToonKit.flat(color)
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(m)
	blobs.append(m)

func _add_model(model: StringName, at: Vector3, scale_by: float) -> void:
	var holder := Node3D.new()
	holder.position = at
	holder.scale = Vector3.ONE * scale_by
	add_child(holder)
	parts.append(holder)
	var path := MODEL % [model, model]
	if ResourceLoader.exists(path):
		var inst := (load(path) as PackedScene).instantiate()
		ToonKit.restyle(inst) # the game's toon shader, never the import's default grey PBR (static_lint)
		holder.add_child(inst)
	else: # no model installed (an export tree): a small stand-in of the right size
		var m := MeshInstance3D.new()
		var b := BoxMesh.new()
		b.size = Vector3(0.3, 0.25, 0.4)
		m.mesh = b
		m.material_override = ToonKit.flat(C_BONE)
		holder.add_child(m)

## The market stall over an awning spot (its art; never its collision): its mesh nodes bounce
func _find_stall() -> void:
	var root: Node = get_tree().root if get_tree() else null
	if root == null:
		return
	var best: Node3D = null
	var best_d := 3.0
	for n in root.find_children("MarketStall*", "Node3D", true, false):
		var d := Vector2((n as Node3D).global_position.x - home.x, (n as Node3D).global_position.z - home.z).length()
		if d < best_d:
			best_d = d
			best = n
	if best == null:
		return
	for m in best.find_children("*", "MeshInstance3D", true, false):
		_stall.append(m)
		_stall_rest.append((m as Node3D).transform)
	for b in best.find_children("*", "CollisionObject3D", true, false):
		own_rids.append((b as CollisionObject3D).get_rid())
	if best is CollisionObject3D:
		own_rids.append((best as CollisionObject3D).get_rid())
