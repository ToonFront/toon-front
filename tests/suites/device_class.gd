extends "res://tests/lib/test_case.gd"
# The device class picked at start (scripts/device_class.gd, GAME_DESIGN 14.1): which device lands in which class,
# what each class sets, that the game applies it when it boots, and that picking it costs no frame.
# The script is loaded by path, so on a build without it this suite still runs and says so in a FAIL line.

const DEVICE_CLASS_PATH := "res://scripts/device_class.gd"

const UA_WINDOWS_CHROME := "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
const UA_MAC_SAFARI := "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Safari/605.1.15"
const UA_LINUX_FIREFOX := "Mozilla/5.0 (X11; Linux x86_64; rv:132.0) Gecko/20100101 Firefox/132.0"
const UA_CHROMEBOOK := "Mozilla/5.0 (X11; CrOS x86_64 14541.0.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
const UA_ANDROID := "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36"
const UA_ANDROID_TABLET := "Mozilla/5.0 (Linux; Android 13; SM-X200) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
const UA_IPHONE := "Mozilla/5.0 (iPhone; CPU iPhone OS 17_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Mobile/15E148 Safari/604.1"

func run() -> void:
	# --- the game applies a class when it boots (the headless run is a native desktop: class A, MSAA 2x) ---
	await boot(1)
	var msaa := get_root().msaa_3d
	check("the game's viewport gets class A's MSAA (2x, not 4x) when the game boots on a desktop", msaa == Viewport.MSAA_2X,
		"msaa_3d=%d (0 off, 1 2x, 2 4x, 3 8x)" % msaa)
	var script := load(DEVICE_CLASS_PATH) as GDScript if ResourceLoader.exists(DEVICE_CLASS_PATH) else null
	if not check("scripts/device_class.gd exists", script != null):
		return
	var dc: Variant = script
	var kind: Dictionary = dc.Kind
	check("the class picked at boot is recorded (desktop in a headless run)", dc.current == kind.DESKTOP, dc.NAMES[dc.current])

	# --- which device lands in which class ---
	var cases := [
		["Windows Chrome, 8 GB, 8 cores", {"web": true, "ua": UA_WINDOWS_CHROME, "memory_gb": 8, "cores": 8}, kind.DESKTOP],
		["Mac Safari (reports no memory), no touch", {"web": true, "ua": UA_MAC_SAFARI, "cores": 8, "touch_points": 0}, kind.DESKTOP],
		["Linux Firefox (reports no memory)", {"web": true, "ua": UA_LINUX_FIREFOX, "cores": 4}, kind.DESKTOP],
		["a browser that reports nothing at all", {"web": true}, kind.DESKTOP],
		["Chromebook, even an 8 GB one", {"web": true, "ua": UA_CHROMEBOOK, "memory_gb": 8, "cores": 8}, kind.CHROMEBOOK],
		["Windows Chrome with 4 GB", {"web": true, "ua": UA_WINDOWS_CHROME, "memory_gb": 4, "cores": 4}, kind.CHROMEBOOK],
		["Windows Chrome with 2 cores", {"web": true, "ua": UA_WINDOWS_CHROME, "memory_gb": 8, "cores": 2}, kind.CHROMEBOOK],
		["Android phone", {"web": true, "ua": UA_ANDROID, "memory_gb": 2, "cores": 8, "touch_points": 5}, kind.ANDROID],
		["Android tablet (no 'Mobile' in its agent)", {"web": true, "ua": UA_ANDROID_TABLET, "memory_gb": 4, "touch_points": 10}, kind.ANDROID],
		["iPhone Safari", {"web": true, "ua": UA_IPHONE, "cores": 6, "touch_points": 5}, kind.IOS],
		["iPadOS Safari in desktop mode (says Macintosh, has touch points)", {"web": true, "ua": UA_MAC_SAFARI, "touch_points": 5}, kind.IOS],
		["a native desktop build (the user agent is ignored)", {"web": false, "ua": UA_IPHONE}, kind.DESKTOP],
		["a native mobile build", {"web": false, "mobile": true}, kind.ANDROID],
	]
	for case in cases:
		var got: int = dc.classify(case[1])
		check("class: %s -> %s" % [case[0], dc.NAMES[case[2]]], got == case[2], "got " + dc.NAMES[got])

	# --- what each class sets ---
	check("class A keeps MSAA 2x and the screen's own pixel ratio",
		dc.MSAA[kind.DESKTOP] == Viewport.MSAA_2X and dc.PIXEL_RATIO_CAP[kind.DESKTOP] == 0.0)
	for weak: String in ["CHROMEBOOK", "IOS"]:
		check("class %s turns MSAA off and caps the pixel ratio at 1" % dc.NAMES[kind[weak]],
			dc.MSAA[kind[weak]] == Viewport.MSAA_DISABLED and dc.pixel_ratio_cap(kind[weak], {"memory_gb": 8}) == 1.0)
	# feature mobile: ratio 1 on a 2.6x phone screen drew 15 % of its pixels (grainy); the cap follows the phone's memory
	var phone_caps := [[8, 2.0], [6, 2.0], [0, 2.0], [4, 1.5], [3, 1.5], [2, 1.5]]
	var phone_ok: bool = dc.MSAA[kind.ANDROID] == Viewport.MSAA_DISABLED
	var phone_got := []
	for pc: Array in phone_caps:
		var cap: float = dc.pixel_ratio_cap(kind.ANDROID, {"memory_gb": pc[0]})
		phone_got.append("%d GB -> %s" % [pc[0], cap])
		phone_ok = phone_ok and cap == pc[1]
	check("class android: MSAA off, pixel ratio 2 at 6 GB or more (or unreported), 1.5 below", phone_ok, ", ".join(phone_got))
	# --- the phones take the half-texture twin of a content pack (tools/web/phone_tex.mjs); the others the pack ---
	var halves := []
	for k: int in kind.values():
		halves.append(dc.halves_textures(k))
	var pack := {"file": "packs/match.aaaa.pck", "bytes": 10, "phone": {"file": "packs/match.phone.bbbb.pck", "bytes": 4}}
	dc.phone_packs_override = 1
	var as_phone: Dictionary = dc.pack_variant(pack)
	var bare: Dictionary = dc.pack_variant({"file": "packs/voices.cccc.pck"})
	dc.phone_packs_override = 0
	var as_desk: Dictionary = dc.pack_variant(pack)
	dc.phone_packs_override = -1
	check("android and ios take a pack's phone twin, desktop and chromebook the pack; a pack without a twin is itself",
		halves == [false, false, true, true] and as_phone.file == "packs/match.phone.bbbb.pck" and as_desk.file == "packs/match.aaaa.pck"
		and bare.file == "packs/voices.cccc.pck" and not dc.uses_phone_packs(), "%s %s %s" % [halves, as_phone.get("file"), as_desk.get("file")])
	var viewport := SubViewport.new()
	root.add_child(viewport)
	var applied_ok := true
	for k: int in kind.values():
		viewport.msaa_3d = Viewport.MSAA_8X
		dc.apply(viewport, k)
		applied_ok = applied_ok and viewport.msaa_3d == dc.MSAA[k] and dc.current == k
	check("apply() sets each class's MSAA on the viewport it is given", applied_ok)
	viewport.queue_free()
	dc.apply(get_root(), kind.DESKTOP)

	# --- the choice never holds back a frame: one synchronous read, well under a millisecond ---
	var frame_before := Engine.get_process_frames()
	var t0 := Time.get_ticks_usec()
	for i in 100:
		dc.classify(dc.read_device())
	var per_call_ms := (Time.get_ticks_usec() - t0) / 100000.0
	check("reading the device and picking a class takes no frame and under 1 ms", Engine.get_process_frames() == frame_before and per_call_ms < 1.0,
		"%.4f ms a call" % per_call_ms)
	check("the probe and the pixel-ratio cap are one-line JavaScript expressions",
		not dc.PROBE_JS.contains("\n") and dc.PROBE_JS.begins_with("JSON.stringify(") and dc.PIXEL_RATIO_1_JS.contains("devicePixelRatio")
		and not dc.PIXEL_RATIO_CAP_JS.contains("\n") and (dc.PIXEL_RATIO_CAP_JS % "2.0").ends_with("(2.0)"))
