extends Control
class_name RocoEdgeToolNotification

var _hovered := false
var _remaining := 0.0
var _duration := 0.0
var _fit_queued := false
var _paused := false

func _ready() -> void:
	_duration = $Dismiss.wait_time
	$Panel/Margin/Content/Header/Close.pressed.connect(close)
	$Panel/Margin/Content/Header/Copy.pressed.connect(_copy_message)
	$Dismiss.timeout.connect(close)
	for control: Control in [$Panel, $Panel/Margin/Content/Header/Copy, $Panel/Margin/Content/Header/Close, $Panel/Margin/Content/Body, $Panel/Margin/Content/Body.get_v_scroll_bar()]:
		control.mouse_entered.connect(_sync_pointer.call_deferred)
		control.mouse_exited.connect(_sync_pointer.call_deferred)
		control.focus_entered.connect(_sync_reading)
		control.focus_exited.connect(_sync_reading.call_deferred)
	$Panel/Margin/Content/Body.resized.connect(_schedule_fit)
	visibility_changed.connect(_visibility_changed)

func show_message(message: String) -> void:
	if message.is_empty(): return
	var body: RichTextLabel = $Panel/Margin/Content/Body
	if $Panel.visible and body.text == message: return
	body.deselect()
	body.text = message
	$Panel/Margin/Content/Header/Copy.text = "复制"
	body.scroll_to_line(0)
	_schedule_fit()
	$Panel.show()
	$Entrance.play(&"Enter")
	_remaining = _duration
	_paused = false
	$Panel/Margin/Content/Progress.value = 100.0
	$Lifetime.play(&"Remaining")
	$Dismiss.start(_remaining)
	_sync_reading()

func _schedule_fit() -> void:
	if _fit_queued: return
	_fit_queued = true
	call_deferred("_fit_body")

func _fit_body() -> void:
	_fit_queued = false
	if not is_inside_tree(): return
	var body: RichTextLabel = $Panel/Margin/Content/Body
	var height := minf(body.get_content_height(), float(body.get_meta("maximum_height")))
	if not is_equal_approx(body.custom_minimum_size.y, height):
		body.custom_minimum_size.y = height
	# Containers own the card height. Keep only the body scrollable after the
	# authored text-height budget is reached, instead of reserving empty rows.
	body.scroll_active = body.get_content_height() > height

func _sync_pointer() -> void:
	if not is_inside_tree(): return
	var hovered := get_viewport().gui_get_hovered_control()
	_hovered = hovered == $Panel or (hovered != null and $Panel.is_ancestor_of(hovered))
	_sync_reading()

func _sync_reading() -> void:
	if not is_inside_tree() or not $Panel.is_visible_in_tree(): return
	var focus := get_viewport().gui_get_focus_owner()
	var reading := _hovered or (focus != null and $Panel.is_ancestor_of(focus))
	if reading == _paused: return
	_paused = reading
	if reading:
		if not $Dismiss.is_stopped(): _remaining = $Dismiss.time_left
		$Dismiss.stop()
		$Lifetime.pause()
	else:
		$Dismiss.start(maxf(_remaining, 0.1))
		$Lifetime.play()

func _copy_message() -> void:
	DisplayServer.clipboard_set($Panel/Margin/Content/Body.text)
	$Panel/Margin/Content/Header/Copy.text = "已复制"

func _visibility_changed() -> void:
	if not is_visible_in_tree(): close()

func close() -> void:
	var focus := get_viewport().gui_get_focus_owner()
	if focus != null and $Panel.is_ancestor_of(focus): focus.release_focus()
	$Dismiss.stop()
	$Entrance.stop()
	$Lifetime.stop()
	_hovered = false
	_paused = false
	$Panel.hide()
