class_name DeviceClass
extends RefCounted
# The device class the game picks for itself at start (GAME_DESIGN 14.1), and the render settings that go with it.
# It reads what the browser says about the device in ONE synchronous call (user agent, memory, cores, touch points):
# nothing is measured and nothing is awaited, so the first frame is never held back. Main applies it in _ready.
#
#   A desktop     a Windows, Mac or Linux browser, or a native desktop build      MSAA 2x, the screen's own pixel ratio
#   B chromebook  ChromeOS, or any browser that reports 4 GB or less, or 2 cores   MSAA off, pixel ratio 1
#   C android     an Android or other mobile browser, or a native mobile build     MSAA off, pixel ratio 2 (1.5 under 6 GB)
#   D ios         iPhone, iPod, iPad (also iPadOS Safari, which says "Macintosh")  MSAA off, pixel ratio 1
#
# A wrong guess costs little either way: a strong device in a weak class looks softer, never slower. A player-facing
# quality option (not built here) would call apply() with its own class.

enum Kind { DESKTOP, CHROMEBOOK, ANDROID, IOS }

const NAMES: Array[String] = ["desktop", "chromebook", "android", "ios"]
## A browser that reports this much memory or less (navigator.deviceMemory, GB; Chromium only) is a weak device
const WEAK_MEMORY_GB := 4.0
## A browser that reports this many logical cores or fewer (navigator.hardwareConcurrency) is a weak device
const WEAK_CORES := 2
## MSAA for the 3D of each class (index = Kind)
const MSAA: Array[int] = [Viewport.MSAA_2X, Viewport.MSAA_DISABLED, Viewport.MSAA_DISABLED, Viewport.MSAA_DISABLED]
## The canvas's pixel ratio cap of each class: 0 = the screen's own (window.devicePixelRatio), 1 = one canvas pixel
## per CSS pixel (CrazyGames' rule for iOS and low-memory Android, "because these devices crash"). Android's entry is
## the cap of a weak phone; pixel_ratio_cap() gives a phone that says it has memory more (feature mobile, 2026-11-25).
const PIXEL_RATIO_CAP: Array[float] = [0.0, 1.0, 1.5, 1.0]
## An Android browser that reports this much memory or more (or none: a modern phone browser that does not say) draws
## at up to ANDROID_STRONG_RATIO. Pixel ratio 1 on a 2.6x phone screen draws 15 % of its pixels and looked grainy;
## the phone memory gate (tools/web/phone_gate.sh) measured the match at 2.0 (PROGRESS.md step 3).
const ANDROID_STRONG_MEMORY_GB := 6.0
const ANDROID_STRONG_RATIO := 2.0

## What the browser says, in one JSON string (read once, synchronously)
const PROBE_JS := "JSON.stringify({ua: navigator.userAgent || '', memory_gb: navigator.deviceMemory || 0, cores: navigator.hardwareConcurrency || 0, touch_points: navigator.maxTouchPoints || 0, pixel_ratio: window.devicePixelRatio || 1})"
## Caps the page's pixel ratio at 1: Godot's canvas reads window.devicePixelRatio on every size update, so the canvas
## drops to CSS size on the next frame (and the engine sees a smaller window, as on a 1x screen)
const PIXEL_RATIO_1_JS := "if ((window.devicePixelRatio || 1) > 1) { Object.defineProperty(window, 'devicePixelRatio', {configurable: true, get: function () { return 1; }}); }"
## The same for any cap (%s = the cap): the real ratio is read once, before the first override, so a second call
## (the door, then the match) caps from the screen's own ratio again
const PIXEL_RATIO_CAP_JS := "(function (cap) { if (window.__tfRealPixelRatio === undefined) { window.__tfRealPixelRatio = window.devicePixelRatio || 1; } var r = Math.min(window.__tfRealPixelRatio, cap); Object.defineProperty(window, 'devicePixelRatio', {configurable: true, get: function () { return r; }}); })(%s)"

## The phone class (android, ios) downloads each content pack's phone twin where the build made one: its 3D textures at
## half size (tools/web/phone_tex.mjs), a quarter of their memory. -1 = by this device's class; 0 = never; 1 = always
## (tools/web/packs_check.gd phone=1 and the tests set it)
static var phone_packs_override: int = -1
static var _phone_packs: int = -1

## The pixel ratio cap applied last (0 = none)
static var current_cap: float = 0.0
## The class applied last (DESKTOP until apply() runs)
static var current: Kind = Kind.DESKTOP
## What the device said about itself when the class was picked (for the stats line and bug reports)
static var probe: Dictionary = {}

## Picks a class from what the device says about itself. Pure: the unit test feeds it user agents.
## info: web (bool), mobile (bool, a native mobile build), ua (String), memory_gb (float, 0 = not reported),
## cores (int, 0 = not reported), touch_points (int)
static func classify(info: Dictionary) -> Kind:
	if not info.get("web", false):
		return Kind.ANDROID if info.get("mobile", false) else Kind.DESKTOP
	var ua := str(info.get("ua", ""))
	# iPadOS Safari asks for the desktop site and calls itself "Macintosh"; only the touch points give it away
	if ua.contains("iPhone") or ua.contains("iPad") or ua.contains("iPod") \
			or (ua.contains("Macintosh") and int(info.get("touch_points", 0)) > 1):
		return Kind.IOS
	if ua.contains("Android") or ua.contains("Mobi"):
		return Kind.ANDROID
	if ua.contains("CrOS"):
		return Kind.CHROMEBOOK
	var memory := float(info.get("memory_gb", 0.0))
	if memory > 0.0 and memory <= WEAK_MEMORY_GB:
		return Kind.CHROMEBOOK
	var cores := int(info.get("cores", 0))
	if cores > 0 and cores <= WEAK_CORES:
		return Kind.CHROMEBOOK
	return Kind.DESKTOP

## The pixel ratio cap for a class on this device (0 = the screen's own). Pure: the unit test feeds it devices.
## An Android phone that says it has 6 GB or more, or says nothing, gets 2; one under 6 GB gets 1.5.
static func pixel_ratio_cap(kind: Kind, info: Dictionary = {}) -> float:
	if kind == Kind.ANDROID:
		var memory := float(info.get("memory_gb", 0.0))
		return ANDROID_STRONG_RATIO if memory == 0.0 or memory >= ANDROID_STRONG_MEMORY_GB else PIXEL_RATIO_CAP[kind]
	return PIXEL_RATIO_CAP[kind]

## What this device says about itself: one JavaScript call on the web, the feature tags elsewhere
static func read_device() -> Dictionary:
	var info := {"web": OS.has_feature("web"), "mobile": OS.has_feature("mobile")}
	if info.web:
		var parsed: Variant = JSON.parse_string(str(JavaScriptBridge.eval(PROBE_JS, true)))
		if parsed is Dictionary:
			info.merge(parsed)
	return info

## Picks this device's class and applies it to the game's viewport. Main calls it once, in _ready.
static func apply_detected(viewport: Viewport) -> Kind:
	probe = read_device()
	var kind := apply(viewport, classify(probe), probe)
	WebPerfProbe.attach_if_asked(viewport) # ?perf=1 only: where a slow device's frame goes (scripts/web_perf_probe.gd)
	LampBench.attach_if_asked(viewport) # ?lamps=N|blasts only: what a point light costs (lane lamps)
	print_rich("[device class] %s (msaa_3d %d, pixel ratio cap %s)" % [NAMES[kind], MSAA[kind], "none" if current_cap == 0.0 else str(current_cap)])
	return kind

## Applies a class's render settings: MSAA on the viewport now, the pixel-ratio cap on the page (web only)
static func apply(viewport: Viewport, kind: Kind, info: Dictionary = {}) -> Kind:
	current = kind
	current_cap = pixel_ratio_cap(kind, info)
	viewport.msaa_3d = MSAA[kind] as Viewport.MSAA
	if current_cap > 0.0 and OS.has_feature("web"):
		JavaScriptBridge.eval(PIXEL_RATIO_CAP_JS % str(current_cap), true)
	return kind

## Whether this device takes the phone twins of the content packs (its class is read once; the door has no class yet)
static func uses_phone_packs() -> bool:
	if phone_packs_override >= 0:
		return phone_packs_override == 1
	if _phone_packs < 0:
		_phone_packs = int(halves_textures(classify(read_device())))
	return _phone_packs == 1

## The classes that take half-size 3D textures: the phones (a Chromebook and a desktop keep the full ones)
static func halves_textures(kind: Kind) -> bool:
	return kind == Kind.ANDROID or kind == Kind.IOS

## A content pack's manifest entry as this device downloads it: its "phone" twin on a phone, else the pack itself
static func pack_variant(pack: Dictionary) -> Dictionary:
	return pack.phone if pack.has("phone") and uses_phone_packs() else pack
