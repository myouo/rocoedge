extends Control
class_name RocoEdgeOfficialCommonAlert

signal confirmed
signal cancelled

## Every notification shares one layout rule: an optional title heads a body block
## that centres as a whole between the title and the button row. Centring the block
## — not its first line — keeps one short sentence and a three-line explanation in
## the same place, instead of leaving the text hanging at the top of the artwork.
## The body area grows upward when the title is empty, so title-less prompts keep
## their full space.
const TITLE_TOP := 332.0
const TITLE_GROUP_TOP := 344.0
const BODY_LEFT := 540.0
const BODY_WIDTH := 520.0
const BODY_TOP_WITH_TITLE := 386.0
const BODY_TOP_WITHOUT_TITLE := 340.0
const BODY_BOTTOM := 470.0
const BODY_FONT_SIZE := 22

func _ready() -> void:
	$Okay.pressed.connect(_confirm)
	$Cancel.pressed.connect(_cancel)
	hide()

func open_message(title: String, message: String, confirmation := false) -> void:
	$Title.text = title
	$Title.position.y = TITLE_TOP if title.is_empty() else TITLE_GROUP_TOP
	$Message.text = message
	var body_top := BODY_TOP_WITHOUT_TITLE if title.is_empty() else BODY_TOP_WITH_TITLE
	$Message.position = Vector2(BODY_LEFT, body_top)
	$Message.size = Vector2(BODY_WIDTH, BODY_BOTTOM - body_top)
	$Message.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	$Message.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	$Message.add_theme_font_size_override("font_size", BODY_FONT_SIZE)
	$Cancel.visible = confirmation
	$Okay.position = $ConfirmPosition.position if confirmation else $AcknowledgePosition.position
	show()

func close() -> void:
	hide()
	$Title.text = ""
	$Message.text = ""


func _can_handle_input() -> bool:
	return true


func back() -> bool:
	if not is_visible_in_tree() or not _can_handle_input():
		return false
	_cancel()
	return true


func _confirm() -> void:
	close()
	confirmed.emit()

func _cancel() -> void:
	close()
	cancelled.emit()

func _unhandled_key_input(event: InputEvent) -> void:
	if is_visible_in_tree() and _can_handle_input() and event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		_cancel()
		get_viewport().set_input_as_handled()
