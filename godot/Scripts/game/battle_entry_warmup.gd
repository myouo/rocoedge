extends Node

## Only the game's idle timer can start speculative scene work. Keep these as
## paths: compiling combat scripts from the login graph or a loader thread
## defeats the startup split or leaks script instances on the pinned engine.
const ShaderSurface = preload("res://Scripts/gaf_shader_warmup.gd")
const PARTS: Array[String] = [
	"res://Scripts/combat_gaf_resources.gd",
	"res://Scenes/CombatGafPresenter.tscn",
	"res://Scenes/OfficialBattleWeather.tscn",
	"res://Scenes/OfficialBattleSpiritChoices.tscn",
	"res://Scenes/OfficialBattleResult.tscn",
	"res://Scenes/OfficialBattleItemChoices.tscn",
	"res://Scripts/combat_stage.gd",
]

signal step_requested

## Let the player finish interacting before the next indivisible parse or draw.
const INPUT_GRACE_SEC := 0.4

@onready var _next: Timer = $NextStep
@onready var _shader_slot: RocoEdgeViewSlot = $Shaders
@onready var _number_slot: RocoEdgeViewSlot = $Numbers
var _step_interval := 0.0
var _scheduled_frame := -1
var _draw_started_usec := 0
var _not_before_usec := 0
var _parts: Array[Resource] = []
var _shader_count := 0
var _numbers_drawn := false


func _ready() -> void:
	_step_interval = _next.wait_time
	set_process_input(false)
	_next.timeout.connect(_on_timeout)


func _input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and event.button_mask == 0:
		return
	# Do not consume input or delay a real entry. Only this background job
	# uses the grace interval. A burst of input replaces the same timer.
	if event is InputEventMouse or event is InputEventScreenTouch or event is InputEventScreenDrag or event is InputEventKey:
		_not_before_usec = Time.get_ticks_usec() + int(INPUT_GRACE_SEC * 1000000)
		_next.start(INPUT_GRACE_SEC)


func _exit_tree() -> void:
	cancel()


## A slow parse or driver compile can take several display intervals.
## Leave at least its measured cost for input and normal rendering before
## the next optional step, capped at the existing interaction grace interval.
func schedule(cost_usec := 0) -> void:
	if not _next.is_stopped(): return
	var gap := clampf(float(cost_usec) / 1000000.0, _step_interval, INPUT_GRACE_SEC)
	_scheduled_frame = Engine.get_process_frames()
	_not_before_usec = Time.get_ticks_usec() + int(gap * 1000000)
	_next.start(gap)
	set_process_input(true)


func _on_timeout() -> void:
	# Godot's next delta can include the preceding compile. It must not
	# consume the rest interval before the player has had a normal frame.
	var remaining := _not_before_usec - Time.get_ticks_usec()
	if remaining > 0 or Engine.get_process_frames() <= _scheduled_frame + 1:
		_next.start(maxf(_step_interval, float(remaining) / 1000000.0))
		return
	set_process_input(false)
	step_requested.emit()


func cancel() -> void:
	set_process_input(false)
	if is_instance_valid(_next):
		_next.stop()
	if RenderingServer.frame_post_draw.is_connected(_drawn):
		RenderingServer.frame_post_draw.disconnect(_drawn)
	if is_instance_valid(_number_slot):
		_number_slot.unmount()
	if is_instance_valid(_shader_slot) and _shader_slot.is_mounted():
		var surface := _shader_slot.view() as ShaderSurface
		surface.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_parts.clear()


func reset() -> void:
	cancel()
	_shader_slot.unmount()
	_shader_count = 0
	_numbers_drawn = false


## Hold each dependency only until the slot owns the complete PackedScene.
## A real entry can take over immediately, even halfway through this list.
func prepare_scene(slot: RocoEdgeViewSlot) -> bool:
	if slot.has_prepared_scene() or slot.is_mounted():
		return true
	var started := Time.get_ticks_usec()
	if _parts.size() < PARTS.size():
		var path := PARTS[_parts.size()]
		var part := ResourceLoader.load(path)
		if part != null:
			_parts.append(part)
			schedule(Time.get_ticks_usec() - started)
			return false
		push_warning("Battle idle warm could not load %s, resolving the authored scene directly" % path)
	slot.warm_sync()
	_parts.clear()
	if slot.has_prepared_scene() and needs_draw():
		schedule(Time.get_ticks_usec() - started)
	return false


func needs_draw() -> bool:
	return DisplayServer.get_name() != "headless" and (not _numbers_drawn or _shader_count < ShaderSurface.SHADER_PATHS.size())


## A game-owned stage uses this module's paced targets. Disable the two
## standalone passes before their _ready, including early and repeat entries.
func prepare_stage(stage: RocoEdgeCombatStagePort) -> void:
	var presenter := stage.get_node("OfficialBattleCanvas/CombatGafPresenter")
	_disable_auto_draw(presenter.get_node("GafShaderWarmup"))
	_disable_auto_draw(presenter.get_node("SourceNumberFontOwner/CombatNumberWarmup"))


func _disable_auto_draw(node: Node) -> void:
	(node as SubViewport).render_target_update_mode = SubViewport.UPDATE_DISABLED


## A single offscreen pass per real frame. Keep the tiny shader surface alive
## so its materials keep the compiled shaders, but release the number target
## immediately after its single draw. Never draw under the dummy driver.
func draw_next() -> void:
	if not needs_draw() or RenderingServer.frame_post_draw.is_connected(_drawn):
		return
	_draw_started_usec = Time.get_ticks_usec()
	if not _numbers_drawn and _shader_count > 0:
		if _number_slot.ensure_mounted() == null:
			return
	else:
		var surface := _shader_slot.ensure_mounted(_disable_auto_draw) as ShaderSurface
		if surface == null or not surface.draw_one(_shader_count):
			return
	RenderingServer.frame_post_draw.connect(_drawn, CONNECT_ONE_SHOT)


func _drawn() -> void:
	if _number_slot.is_mounted():
		_numbers_drawn = true
		_number_slot.unmount()
	else:
		_shader_count += 1
	if needs_draw():
		schedule(Time.get_ticks_usec() - _draw_started_usec)
