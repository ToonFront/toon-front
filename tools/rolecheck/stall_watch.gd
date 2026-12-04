extends RefCounted
# Lane moments, agent 10: says WHERE a headless sim hangs. 18 pepper_sim lines (2026-12-03) ran to the 1500 s timeout
# with no output after a point (rc 124); the suite's own watchdog lives in _process, so it cannot fire while the main
# thread is stuck inside one frame. This thread can: every BEAT_S of wall time it prints
#   WD wall=<s> frames=<physics frames> d=<frames since the last beat> mark=<last marker the main thread set>
# and when the physics frame count has not moved for STALL_S it prints "WD STALL ..." and kills the process
# (rc 137 at once instead of 1500 s of runner time). Measures only: no RNG, no node, nothing the match reads.

const BEAT_S := 30
const STALL_S := 120
## agent 11: TF_WD_STALL_S overrides STALL_S (only the self-test sets it)
static func stall_s() -> int:
	var e := OS.get_environment("TF_WD_STALL_S")
	return int(e) if e.is_valid_int() else STALL_S

static var mark := "start" # the main thread writes it; the watch thread only reads it

var _thread := Thread.new()
var _stop := false

func start() -> void:
	_thread.start(_loop)

func stop() -> void:
	_stop = true
	if _thread.is_started():
		_thread.wait_to_finish()

func _loop() -> void:
	var last := Engine.get_physics_frames()
	var still_s := 0
	var wall := 0
	while not _stop:
		OS.delay_msec(1000)
		wall += 1
		var f := Engine.get_physics_frames()
		still_s = still_s + 1 if f == last else 0
		if wall % BEAT_S == 0:
			print("WD wall=%d frames=%d still=%d mark=%s" % [wall, f, still_s, mark])
		if f != last:
			last = f
		if still_s >= stall_s():
			printerr("WD STALL wall=%d frames=%d still=%d mark=%s" % [wall, f, still_s, mark])
			print("WD STALL wall=%d frames=%d still=%d mark=%s" % [wall, f, still_s, mark])
			_threads() # agent 11: busy loop (main thread R, cpu rising) or deadlock (S, cpu flat)?
			OS.delay_msec(2000)
			_threads()
			OS.delay_msec(500)
			OS.kill(OS.get_process_id())
			return

## agent 11: one line a thread from /proc (Linux): "WD THREAD tid= comm= state= cpu_ticks= wchan=". The main thread's tid is
## the pid. Two calls 2 s apart: a main thread in state R whose cpu_ticks grow by ~200 spins; S with flat ticks waits on a lock.
func _threads() -> void:
	var pid := OS.get_process_id()
	var d := DirAccess.open("/proc/%d/task" % pid)
	if d == null:
		print("WD THREAD none (no /proc)")
		return
	for tid in d.get_directories():
		var st := _line("/proc/%d/task/%s/stat" % [pid, tid])
		var close := st.rfind(")")
		if close < 0:
			print("WD THREAD tid=%s unreadable" % tid)
			continue
		var comm := st.substr(st.find("(") + 1, close - st.find("(") - 1)
		var f := st.substr(close + 2).split(" ")
		var wchan := _line("/proc/%d/task/%s/wchan" % [pid, tid])
		print("WD THREAD tid=%s%s comm=%s state=%s cpu_ticks=%d wchan=%s" % [tid, " MAIN" if tid == str(pid) else "", comm, f[0], int(f[11]) + int(f[12]), wchan])

## /proc files report size 0, so FileAccess.get_file_as_string reads nothing: read a line instead
func _line(path: String) -> String:
	var fa := FileAccess.open(path, FileAccess.READ)
	return fa.get_line() if fa else ""
