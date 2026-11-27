extends "res://tests/lib/test_case.gd"
# Feature arms: the D20 weapons' sounds (BRIEF step 5; GAME_DESIGN 4.7 "play by sound": a shot tells which role fired it).
# Each role's main has its own shot (the Pepperbox keeps the SMG scene's own), the brightness order is long rifle >
# blunderbuss > keg launch (zero-crossing rate over the audible part), a lobbed keg is heard when it leaves (WeaponFX
# plays only on a resolved ray) and where it bursts. The suite reaches the arms scripts by path, never by class name,
# so it also runs on a build without them (each check then FAILs).

const ARMS := "res://scripts/arms/arms.gd"
const SOUND := "res://scripts/arms/arms_sound.gd"
const NET := "res://scripts/arms/arms_net.gd"
const KEG := "res://scripts/arms/arms_keg.gd"
const ROLE_COMBAT := "res://scripts/roles/role_combat.gd"
const BURST_REACH_M := 60.0 ## the burst carries as far as the loudest gun (the SMG scene's max_distance)
const AUDIBLE := 0.05 ## the zero-crossing rate counts up to the last sample at 5 % of the peak (-26 dB)

const LABELS := [
	"Arms.equip puts the weapon's own shot in the gun's ShootAudio: every main but the Pepperbox brings a stream",
	"a weapon that names no shot gets the scene's own back (the Pepperbox after the blunderbuss)",
	"the four mains sound apart: each role's main has its own stream, none shared with another main or the pistol",
	"brightness by zero-crossing rate: long rifle > blunderbuss > keg launch",
	"each new sound is a 16-bit WAV, so SoundCues measures its loudness from the samples",
	"a keg leaving the mortar plays its launch (a lobbed shot resolves no ray, so WeaponFX alone stays silent)",
	"a net client drawing another unit's keg (EV_KEG) plays the launch too",
	"the burst sounds at the burst point: a positional player on the Weapons bus, max 60 m, not named ShootAudio",
	"the sounds' pitch never draws from the match RNG",
]

var K: GDScript

func run() -> void:
	timeout_sec = 240.0
	var RC: GDScript = load(ROLE_COMBAT) if ResourceLoader.exists(ROLE_COMBAT) else null
	var A: GDScript = load(ARMS) if ResourceLoader.exists(ARMS) else null
	var S: GDScript = load(SOUND) if ResourceLoader.exists(SOUND) else null
	var N: GDScript = load(NET) if ResourceLoader.exists(NET) else null
	K = load(KEG) if ResourceLoader.exists(KEG) else null
	if RC == null or A == null or S == null or N == null or K == null:
		for label: String in LABELS:
			check(label, false, "no arms sound on this build (%s)" % SOUND)
		return
	K.manual = true
	var ground := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	(shape.shape as BoxShape3D).size = Vector3(240, 1, 240)
	ground.add_child(shape)
	root.add_child(ground)
	ground.global_position = Vector3(0, -0.5, 0)
	var shooter := lone_character(BaseCharacter.Team.BLUE, Vector3.ZERO)
	await frames(3)
	var gun: WeaponBase = shooter.weapons[0]
	var audio := gun.get_node("FX/ShootAudio") as AudioStreamPlayer3D
	var scene_shot := audio.stream

	# 1-3. each main's stream, read from the role table
	var mains: Array[StringName] = []
	for role: StringName in RC.TABLE:
		var id: StringName = RC.TABLE[role].primary
		if not mains.has(id):
			mains.append(id)
	var streams := {}
	var own := []
	for id in mains:
		A.equip(gun, id)
		streams[id] = audio.stream
		if id != RC.PEPPERBOX:
			own.append("%s %s" % [id, audio.stream.resource_path.get_file() if audio.stream and audio.stream == gun.stats.get("shot_sound") else "none"])
	check(LABELS[0], own.all(func(s: String) -> bool: return not s.ends_with("none")), ", ".join(own))
	A.equip(gun, RC.BLUNDERBUSS)
	var was := audio.stream
	A.equip(gun, RC.PEPPERBOX)
	check(LABELS[1], was != scene_shot and audio.stream == scene_shot, "%s -> %s (scene %s)" % [path_of(was), path_of(audio.stream), path_of(scene_shot)])
	var pistol_shot := (shooter.weapons[1].get_node("FX/ShootAudio") as AudioStreamPlayer3D).stream
	var paths := []
	for id in streams:
		paths.append(path_of(streams[id]))
	var distinct := {}
	for p: String in paths:
		distinct[p] = true
	check(LABELS[2], distinct.size() == mains.size() and not distinct.has("none") and not distinct.has(path_of(pistol_shot)), ", ".join(paths) + " | pistol " + path_of(pistol_shot))

	# 4-5. the samples
	var zcr := {}
	var wav_ok := []
	for id in [RC.LONG_RIFLE, RC.BLUNDERBUSS, RC.KEG_MORTAR]:
		zcr[id] = crossings_per_s(streams[id])
		wav_ok.append(SoundCues.loudness_known(streams[id]) and (streams[id] as AudioStreamWAV) != null)
	var burst_stream: AudioStream = S.get("BURST_STREAM")
	wav_ok.append(burst_stream != null and SoundCues.loudness_known(burst_stream) and burst_stream is AudioStreamWAV)
	check(LABELS[3], zcr[RC.LONG_RIFLE] > zcr[RC.BLUNDERBUSS] and zcr[RC.BLUNDERBUSS] > zcr[RC.KEG_MORTAR],
		"rifle %.0f, blunderbuss %.0f, keg %.0f crossings a second" % [zcr[RC.LONG_RIFLE], zcr[RC.BLUNDERBUSS], zcr[RC.KEG_MORTAR]])
	check(LABELS[4], wav_ok.all(func(b: bool) -> bool: return b), str(wav_ok))

	# 6. the launch
	A.equip(gun, RC.KEG_MORTAR)
	audio.stop()
	gun.reset_state()
	var lobbed: Dictionary = gun.fire(Vector3(0, BotBrain.MUZZLE_HEIGHT, 0), Vector3(1, 0, 0), false, shooter)
	var keg: Variant = lobbed.get("keg")
	check(LABELS[5], keg != null and audio.playing and audio.stream == streams[RC.KEG_MORTAR], "keg %s, playing %s" % [keg != null, audio.playing])

	# 8. the burst (read the burst point before the keg frees itself)
	var burst_at: Vector3 = keg.to if keg else Vector3.INF
	var heard := []
	if keg:
		for f in 200:
			K.step_all(1.0 / 60.0)
			if not is_instance_valid(keg) or keg.is_queued_for_deletion():
				break
		await frames(1)
		for node in root.find_children("*", "AudioStreamPlayer3D", true, false):
			var p := node as AudioStreamPlayer3D
			if p.stream == burst_stream and p.is_inside_tree():
				heard.append(p)
	var b: AudioStreamPlayer3D = heard[0] if heard.size() == 1 else null
	check(LABELS[7], b != null and b.playing and b.global_position.distance_to(burst_at) < 0.1 and b.bus == &"Weapons" and b.max_distance > 0.0
		and b.max_distance <= BURST_REACH_M and b.name != "ShootAudio",
		"%d players%s" % [heard.size(), "" if b == null else ", %.2f m off, bus %s, max %.0f m, %s" % [b.global_position.distance_to(burst_at), b.bus, b.max_distance, b.name]])

	# 7. a net client draws another unit's keg
	audio.stop()
	N.draw_keg(shooter, {"to": Vector3(20, 0, 0), "flight": 1.2})
	check(LABELS[6], audio.playing, "playing %s" % audio.playing)
	for k in K.live.duplicate():
		k.queue_free()

	# 9. pitch from the sounds' own RNG
	seed(77)
	S.shot(gun)
	S.burst(self, Vector3(3, 0, 3))
	var after := randf()
	seed(77)
	check(LABELS[8], after == randf(), "the match RNG moved")

func path_of(stream: AudioStream) -> String:
	return stream.resource_path.get_file() if stream else "none"

## Zero crossings a second over the audible part (up to the last sample at AUDIBLE of the peak): a brighter sound
## crosses more often. -1 when the stream is no 16-bit WAV.
func crossings_per_s(stream: AudioStream) -> float:
	var wav := stream as AudioStreamWAV
	if wav == null or wav.format != AudioStreamWAV.FORMAT_16_BITS or wav.data.is_empty():
		return -1.0
	var count := wav.data.size() / 2
	var peak := 0
	for i in count:
		peak = maxi(peak, absi(wav.data.decode_s16(i * 2)))
	var last := 0
	for i in count:
		if absi(wav.data.decode_s16(i * 2)) >= peak * AUDIBLE:
			last = i
	var crossings := 0
	var prev := wav.data.decode_s16(0)
	for i in range(1, last + 1):
		var v := wav.data.decode_s16(i * 2)
		if (prev < 0 and v > 0) or (prev > 0 and v < 0):
			crossings += 1
		if v != 0:
			prev = v
	return crossings / (maxf(1.0, last) / wav.mix_rate)
