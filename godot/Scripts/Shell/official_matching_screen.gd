extends RocoEdgeOfficialShellScreen
class_name RocoEdgeOfficialMatchingScreen

## The matching page: the wait clock and the authored match animation. It has no status line
## of its own, so the base leaves it hidden.

var _matching_seconds := 0


func _page_key() -> String:
	return "Matching"


func _bind_page() -> void:
	$MatchingDelay.timeout.connect(func() -> void: modulate = Color.WHITE; $MatchingPlayback.play(&"Matching"))
	$MatchingElapsed.timeout.connect(func() -> void: _matching_seconds += 1; _set_label("Elapsed", "%dS" % _matching_seconds))
	_set_label("MaximumCaption", "最大匹配时间：")
	_set_label("ElapsedCaption", "实际等待时间：")
	_set_label("Maximum", "—")
	modulate = Color(1,1,1,0)


func _apply_page(snapshot: RocoEdgeOfficialShellSnapshot) -> void:
	var maximum := snapshot.ladder.match_wait_seconds
	_set_label("Maximum", "%dS" % maximum if maximum > 0 else "—")


func _on_page_visibility_changed() -> void:
	$MatchingDelay.stop()
	$MatchingElapsed.stop()
	$MatchingPlayback.stop()
	if is_visible_in_tree():
		_matching_seconds = 0
		_set_label("Elapsed", "0S")
		modulate = Color(1, 1, 1, 0)
		$MatchingDelay.start()
		$MatchingElapsed.start()
