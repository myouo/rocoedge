extends Control
class_name RocoEdgeOfficialItemTooltip

# H5 ItemCell assigns COMBAT_ITEMS: orange title, white description, official bubble.
# Scenes/OfficialItemTooltip.tscn owns the bubble and the delay: this only drives them.
@onready var _panel: RocoEdgeTooltipBubble = $SkillTooltip
@onready var _delay: Timer = $TipDelay
var _pending: Control
var _target: Control
@export var maximum_height := 700.0
@export var maximum_width := 360.0
@export var anchor_to_cell := false


## The title and body assigned to one hover target. Keeping them in one value means a
## reader cannot take the body for the title, and a rebind can tell whether anything
## changed without depending on two parallel slots staying aligned.
class TipContent:
	var title: String
	var body: String

	func _init(headline := "", description := "") -> void:
		title = headline
		body = description

	func is_empty() -> bool:
		return title.is_empty() and body.is_empty()

	func matches(other: Variant) -> bool:
		return other is TipContent and other.title == title and other.body == body

func _ready() -> void:
	_delay.timeout.connect(_show_pending)
	visibility_changed.connect(func() -> void:
		if not is_visible_in_tree(): hide_tip()
	)

func set_item(target: Control, title: String, description: String) -> void:
	var value := TipContent.new(title, description)
	var has_previous := target.has_meta("official_item_tip")
	var refresh_current := false
	if not has_previous:
		target.mouse_entered.connect(_enter.bind(target))
		target.mouse_exited.connect(_leave.bind(target))
		target.tree_exiting.connect(_retire_target.bind(target))
		target.gui_input.connect(_input_target.bind(target))
	elif not value.matches(target.get_meta("official_item_tip")):
		if target == _target or target == _pending:
			if title.is_empty() and description.is_empty():
				hide_tip()
			elif target == _target:
				refresh_current = true
	target.tooltip_text = ""
	target.set_meta("official_item_tip", value)
	if refresh_current:
		_show_target(target)

func _enter(target: Control, delay := 0.15) -> void:
	hide_tip()
	var content := target.get_meta("official_item_tip", null) as TipContent
	if content == null or content.is_empty(): return
	_pending = target
	_delay.start(delay)

func _leave(target: Control) -> void:
	if target == _pending:
		hide_tip()
	elif target == _target:
		_panel.request_hide()

func _retire_target(target: Control) -> void:
	if target in [_pending, _target]: hide_tip()

func _input_target(event: InputEvent, target: Control) -> void:
	if _panel.is_for(target) and _panel.scroll_from(event):
		target.accept_event()
		return
	if event is InputEventMouseButton and event.pressed: hide_tip()
	elif event is InputEventScreenTouch:
		if event.pressed: _enter(target, 0.75)
		else: _leave(target)
	elif event is InputEventMouseMotion:
		# A refresh or selection can dismiss the bubble while the pointer stays
		# inside its card. Resume that hover without requiring another entry.
		if event.button_mask == 0 and not _panel.is_for(target) and _pending != target:
			_enter(target)
		elif _panel.visible and not anchor_to_cell:
			_place()

func hide_tip() -> void:
	if _delay != null: _delay.stop()
	_pending = null
	_target = null
	if _panel != null: _panel.close()

func _plain(text: String) -> String:
	return RocoEdgeTooltipBubble.plain_text(text)

func _show_pending() -> void:
	var target := _pending
	if not is_instance_valid(target) or not target.is_visible_in_tree() or not is_visible_in_tree():
		hide_tip()
		return
	_show_target(target)


func _show_target(target: Control) -> void:
	if not is_instance_valid(target) or not target.is_visible_in_tree() or not is_visible_in_tree():
		hide_tip()
		return
	_target = target
	_pending = null
	var content := target.get_meta("official_item_tip", null) as TipContent
	if content == null:
		hide_tip()
		return
	var title := _plain(content.title)
	var body := _plain(content.body)
	var markup := ("[color=#FF7A22]%s[/color]\n" % title.replace("[","[lb]") if not title.is_empty() else "") + "[color=#FFFFFF]%s[/color]" % body.replace("[","[lb]")
	_panel.show_tip(target, markup, maximum_width, maximum_height, 0.0, _placement_mode(), 120.0)

func _placement_mode() -> RocoEdgeTooltipBubble.Placement:
	return RocoEdgeTooltipBubble.Placement.SIDE if anchor_to_cell else RocoEdgeTooltipBubble.Placement.FOLLOW_MOUSE

func _place() -> void:
	_panel.place()

func _exit_tree() -> void:
	if _delay != null: _delay.stop()
