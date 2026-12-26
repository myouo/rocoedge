extends Control
class_name RocoEdgeCombatStagePort

## Login-safe view of the battle stage. Session navigation and the recordings
## panel fit its canvases through this port, and the game module binds and
## switches it; the battle script extends it, so none of those owners names the
## battle graph in the login entry's compile graph.

signal view_layout_changed
signal result_dismissed
signal pk_wait_overtimed(message: String)
## Emitted once per bind when the stage first paints its own loading or battle
## view, so a pre-mount entry cover can retire without guessing at frame timing.
signal battle_view_painted
## Wake a deferred warmup to check whether the upload lane is now idle.
signal texture_upload_finished

## Set before the stage enters the tree; the authored battle resolves it in
## `_ready`.
@export var desktop_inspector_path: NodePath
## Which inspector layout the stage builds for its own view.
var inspector_presentation: int = RocoEdgeInspectorPlatform.Presentation.AUTO:
	set(value):
		inspector_presentation = value
		_presentation_changed()


## Hook for the concrete stage to rebuild its inspector after a presentation
## change; the port itself holds no layout.
func _presentation_changed() -> void:
	pass


func game_view_transform() -> Transform2D:
	return get_global_transform_with_canvas()


# dynamic: the runtime host is the shared duck-typed port seam, as on the shell.
func bind(_runtime_host: Variant, _combat_client: RocoEdgeCombatClient, _catalog: RocoEdgeOfficialCatalog = null) -> void:
	pass


# dynamic: the same duck-typed runtime host seam.
func bind_replay(_runtime_host: Variant, _replay_client: RocoEdgeReplayClient, _catalog: RocoEdgeOfficialCatalog = null) -> void:
	pass


## Hook for the game module to hand the root-owned deferred-image owner to the
## loading screen so its authored intro waits for real art; the port itself does
## not name that owner and stays inside the login compile graph.
# dynamic: root-owned deferred-image manager, as with the runtime host seam.
func attach_deferred_ui(_owner: Variant) -> void:
	pass


## Present the loading page's already-shown settled state instead of replaying
## its authored VS intro. The entry cover showed that exact state before the
## synchronous mount, so restarting the intro would visibly reset the screen.
func prime_loading_screen() -> void:
	pass


func can_warm_during_loading() -> bool:
	return false


func unbind() -> void:
	pass


func suspend() -> void:
	pass


func trim_memory_pressure() -> void:
	pass


func back() -> bool:
	return false


func has_pending_result() -> bool:
	return false


## Whether the stage already shows its own loading or battle view. The game
## module uses it as a non-signal fallback for retiring the entry cover.
func battle_view_visible() -> bool:
	return false


func set_mobile_dark_appearance(_dark: bool) -> void:
	pass


func quick_actions_priority_controls() -> Array[Control]:
	return []


## The game module refits the stage when the workspace layout changes.
func fit_canvas() -> void:
	pass


func replay_result_visible() -> bool:
	return false


func replay_view_transform() -> Transform2D:
	return Transform2D()
