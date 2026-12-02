extends "res://tests/lib/test_case.gd"
# Lane shareclip, main's ruling 15: a press on Save clip or Copy link counts as Stay. One seeded bot match ends; after
# the Play of the Match replay the results count down to Home; Save clip is pressed (natively it is hidden: the press
# is emitted); 12 s later (past RESULTS_SECONDS 10) the results are still up, and Copy link still copies.

const SEED := 23
const MATCH_S := 80.0

func run() -> void:
	timeout_sec = 300.0
	await boot(SEED)
	await sim_seconds(MATCH_S)
	gm.end_match(true)
	await frames(4)
	await _hold_check()
	await unboot()

## main's ruling 15: a press on Save clip counts as Stay; 12 s later the results are still up and Copy link still copies
## (before: the results went Home RESULTS_SECONDS 10 s after they showed, and Copy link was gone)
func _hold_check() -> void:
	var node := main_node.get_node_or_null("ShareClip")
	var res := main_node.get_node_or_null("ArcResults") as ArcResults
	var replay := main_node.get_node_or_null("MatchReplay") as MatchReplay
	var n := 0
	while replay and not replay.active and n < 60 * 3: # the autoplay starts <= 1.5 s after the results
		await process_frame
		n += 1
	n = 0
	while replay and replay.active and n < 60 * 25:
		await process_frame
		n += 1
	await frames(30)
	var save := main_node.find_child("SaveClipButton", true, false) as Button
	var copy := main_node.find_child("CopyLinkButton", true, false) as Button
	if not check("hold: the results count down to Home after the replay (%.1f s left)" % (res.time_left if res else -1.0),
			res != null and save != null and copy != null and res.time_left > 0.0 and not res.went_home):
		return
	save.pressed.emit()
	await frames(60 * 12)
	check("hold: 12 s after a press on Save clip the results are still up (went home %s, screen %s)" % [res.went_home, res.screen.visible],
		not res.went_home and res.screen.visible and copy.is_visible_in_tree())
	node.set("last_url", "")
	copy.pressed.emit()
	check("hold: then Copy link still copies (%d bytes, button %s)" % [str(node.get("last_url")).length(), copy.text],
		res.screen.visible and str(node.get("last_url")).contains("/clip.html#") and copy.text == "Link copied")
