extends Control
class_name RocoEdgeLadderFailurePanel

enum Recovery { NONE, REFRESH, MATCH, CANCEL, RECONNECT, RANK, REWARDS, EXCHANGE_SHOP, SCORE_PREVIEW }
signal retry_requested
signal dismissed
var _recovery := Recovery.NONE

func _ready() -> void:
	$Close.pressed.connect(_dismiss)
	$Back.pressed.connect(_back)
	$Retry.pressed.connect(_retry)
	$Message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	$Message.clip_text = false

func show_failure(failure: RocoEdgeLadderFailure) -> void:
	show_message(str(failure.message()), int(failure.recovery()) as Recovery)

func show_message(message: String, recovery: Recovery) -> void:
	_recovery = recovery
	$Message.text = message
	var font: Font = $Message.get_theme_font("font")
	var font_size: int = $Message.get_theme_font_size("font_size")
	var height := clampf(font.get_multiline_string_size(message, HORIZONTAL_ALIGNMENT_CENTER, 600, font_size).y,60,210)
	$Message.size.y = height
	$Message.position.y = 391.606 - height/2
	$Retry.visible = recovery == Recovery.MATCH
	# Scenes/OfficialShell.tscn instances this overlay after every page and below the
	# ladder notice, which is the pointer priority it used to take with move_to_front().
	visible = true
	if $Retry.visible: $Retry.grab_focus()
	else: $Close.grab_focus()

func close() -> void:
	visible = false
	_recovery = Recovery.NONE

func _dismiss() -> void:
	if not visible: return
	close()
	dismissed.emit()

func _back() -> void:
	# The official asset says "稍后再来"; it closes the notice without issuing
	# another cancellation or starting another match.
	_dismiss()

func _retry() -> void:
	if not visible or _recovery != Recovery.MATCH: return
	close()
	retry_requested.emit()
