extends SceneTree
# Proof for the clip factory's slow-motion sound (tools/clips/slowmo_sound_check.sh runs it under Movie Maker):
# a steady 1 kHz tone plays for 1.5 s at full speed and 1.5 s at the slow-motion speed, set exactly the way
# render_clip.gd sets it. The check then measures the tone in the movie's sound track: 1000 Hz, then 500 Hz at 0.5x.

const TONE_HZ: float = 1000.0
const PART_FRAMES: int = 90

func _initialize() -> void:
	_run()

func _run() -> void:
	var speed := 0.5
	for a in OS.get_cmdline_user_args():
		if a.begins_with("speed="):
			speed = float(a.trim_prefix("speed="))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = 48000
	var data := PackedByteArray()
	data.resize(48000 * 2)
	for i in 48000: # one second, a whole number of cycles: it loops without a click
		data.encode_s16(i * 2, roundi(sin(TAU * TONE_HZ * i / 48000.0) * 12000.0))
	wav.data = data
	wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
	wav.loop_end = 48000
	var player := AudioStreamPlayer.new()
	player.stream = wav
	root.add_child(player)
	await process_frame
	player.play()
	var f0 := Engine.get_frames_drawn()
	for i in PART_FRAMES:
		await process_frame
	Engine.time_scale = speed
	AudioServer.playback_speed_scale = speed
	var f1 := Engine.get_frames_drawn()
	for i in PART_FRAMES:
		await process_frame
	var f2 := Engine.get_frames_drawn()
	Engine.time_scale = 1.0
	AudioServer.playback_speed_scale = 1.0
	print("PROBE_FRAMES %d %d %d speed=%s tone=%d" % [f0, f1, f2, speed, roundi(TONE_HZ)])
	quit(0)
