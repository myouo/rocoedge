extends Node
class_name RocoEdgeGameRuntimeContract

## The login-side view of the lazily mounted game module. The persistent root
## holds this base and never the game runtime script, so the entry's compile
## graph stays out of the battle, inspector, bag, storage, recordings and quick
## action views. Every member is typed with login-safe classes only.

## Closed sets owned by the game module, declared on the login-side contract so
## the root, the module and the authored checks share one authority.
enum PetPage { NONE, BAG, STORAGE_FROM_SHELL, STORAGE_FROM_BAG }
enum Surface { SHELL, BAG, STORAGE, COMBAT, REPLAY }


func bind(_context: RocoEdgeGameRuntimeContext) -> void:
	pass


func unbind() -> void:
	pass


func is_bound() -> bool:
	return false


func ensure_desktop_inspector() -> Node:
	return null


func desktop_inspector() -> Node:
	return null


func ensure_combat_stage() -> Node:
	return null


func ensure_official_bag() -> Node:
	return null


func ensure_official_storage() -> Node:
	return null


func ensure_recordings() -> Node:
	return null


func ensure_quick_actions() -> Node:
	return null


func unmount_idle_views() -> void:
	pass


func cancel_quick_interaction() -> void:
	pass


func on_shell_page_changed() -> void:
	pass


func on_account_state_changed() -> void:
	pass


func on_host_state_changed(_phase: int) -> void:
	pass


func set_warmup_suspended(_suspended: bool) -> void:
	pass


## The window is closing. Stop presenting new session state while the host
## publishes its terminal phases; teardown-owned cleanup still runs. The budget
## bounds the in-flight inspector preload and defaults to the module's window.
func begin_quit(_drain_budget_msec: int = 8000) -> void:
	pass


## Restore presentation updates if an update-restart shutdown failed.
func cancel_quit() -> void:
	pass


## Advance the teardown cleanup that cannot run inside `_exit_tree` without
## parking the main thread, and report whether it has settled. The root keeps
## one frame loop alive after the host stops until this returns true or its own
## bounded window expires.
func quit_cleanup_ready() -> bool:
	return true


func set_overlay_input_blocked(_blocked: bool) -> void:
	pass


func set_desktop_input_blocked(_blocked: bool) -> void:
	pass


func append_input_blockers(_gate: RocoEdgeInputGate) -> void:
	pass


func append_priority_controls(_priorities: Array[Control]) -> void:
	pass


func set_priority_context(
	_priorities: Array[Control],
	_shortcut_settings: RocoEdgeControlSettingsPanel
) -> void:
	pass


## A shell-owned modal (the free-PvP invitation) changed visibility. Re-apply the
## current surface's shell visibility without waiting for a new surface plan.
func refresh_shell_visibility() -> void:
	pass


func back() -> bool:
	return false


func request_bag() -> void:
	pass


func request_storage() -> void:
	pass


func request_recordings() -> void:
	pass


func request_recording(_id: String) -> void:
	pass


func request_local_recordings() -> void:
	pass


func request_open_local_file(_path: String) -> void:
	pass


func is_combat_active() -> bool:
	return false


## Leave a retained disconnected battle (and any pet page) for the shell
## surface so its HOME page can show the local battle records.
func show_shell_home() -> void:
	pass


func is_shell_surface() -> bool:
	return true


## Surface operations the persistent root forwards instead of calling the
## module's private methods. Setters stage a surface in the authored tests; the
## production flow changes it only through `sync_surface`.
func sync_surface(_already_open := false) -> void:
	pass


func handoff_stage(_replay_visible: bool) -> void:
	pass


func shown_surface() -> int:
	return -1


func set_shown_surface(_surface: int) -> void:
	pass


func stage_is_replay() -> bool:
	return false


func set_stage_is_replay(_replay: bool) -> void:
	pass


func active_pet_page() -> int:
	return 0


func set_active_pet_page(_page: int) -> void:
	pass


func combat_stage() -> Node:
	return null


func official_bag() -> Node:
	return null


func official_storage() -> Node:
	return null


func recordings() -> Node:
	return null


func quick_actions() -> Node:
	return null
