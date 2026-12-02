extends RefCounted
# The C math library's fingerprint, as the sim sees it: the bits of a fixed set of sin/cos/tan/exp/log/pow/atan2/sqrt
# results, in double (GDScript's own calls) and in float (Vector2/Basis/Quaternion, which Godot computes with the
# float functions sinf/cosf/atan2f). Two machines whose libm returns the same bits for the sim's math replay the same
# frozen minute; a newer glibc (its correctly rounded float functions, glibc 2.41+) returns other bits and plays
# another minute. The hash is of the RESULTS, not of the libm file: Debian 12 (glibc 2.36) and the CI runner
# (Ubuntu 24.04, glibc 2.39) have different files and the same results.
#
# Print it: godot --headless --path . --script res://tests/ci/libm_print.gd

const N := 2048

static func fingerprint() -> String:
	var d := PackedFloat64Array()
	var f := PackedFloat32Array()
	for i in N:
		var x := (i - N / 2) * 0.0123456789 + 0.000731 * (i % 7)
		var ax := absf(x)
		d.append_array([sin(x), cos(x), tan(x * 0.37), exp(x * 0.05), log(ax + 0.001), pow(ax + 0.5, 1.37),
			atan2(x, 1.3 + 0.01 * (i % 5)), sqrt(ax), asin(clampf(x * 0.07, -1.0, 1.0)), acos(clampf(x * 0.05, -1.0, 1.0))])
		var v := Vector2.from_angle(x)
		var b := Basis.from_euler(Vector3(x, x * 0.7, x * 0.3))
		var q := Quaternion(Vector3.UP, x).slerp(Quaternion(Vector3.RIGHT, x * 0.5), 0.3)
		f.append_array([v.x, v.y, Vector2(x, 1.1).angle(), b.x.x, b.y.z, b.z.y, q.x, q.w,
			Vector3(1, 2, 3).rotated(Vector3.UP, x).x, Vector3(x, 1, 2).normalized().y])
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(d.to_byte_array())
	ctx.update(f.to_byte_array())
	return ctx.finish().hex_encode().substr(0, 16)
