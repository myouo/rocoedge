extends RefCounted
class_name RocoEdgeQuickActionsPort

## The quick-actions family's typed seam. The coordinator asks this port for every host
## query, command and reply; `RocoEdgeQuickActionsHostAdapter` is the only GDScript that
## reads the runtime host's surface. The authored facets still receive the asset host
## through `assets()` -- they migrate to their own ports in a later step.
##
## Null is the host-less mode the authored overlay and fixture scenes still run in;
## every default below is that mode's answer.

signal account_state_changed
signal combat_state_changed
signal tool_preferences_changed
signal quick_actions_changed
signal quick_actions_invalidated
signal quick_action_failed(error: RocoEdgeRuntimeError)
signal quick_action_completed(message: String)
signal session_command_failed(id: int, operation: int, error: RocoEdgeRuntimeError)
signal control_settings_changed(settings: RocoEdgeControlSettings)
signal control_settings_failed(error: RocoEdgeRuntimeError)


## The asset surface the background picker, remote preview and authored facets bind to.
## Asset work stays on the host; the port only carries it, the way the other ports do.
func assets() -> Object:
	return null


## Drop the adapter's own connections to the host. The window calls this before it lets
## go of the port, because the host would otherwise keep the adapter alive through its
## signals. An adapter is single-bind: a rebind gets a fresh one.
func detach() -> void:
	pass


func control_settings() -> RocoEdgeControlSettings:
	return null


func account_session_online() -> bool:
	return false


func account_authenticated() -> bool:
	return false


func account_uin() -> int:
	return 0


func combat_snapshot() -> RocoEdgeCombatReadSnapshot:
	return null


func pending_operation(_operation: int) -> bool:
	return false


func quick_actions_snapshot() -> RocoEdgeQuickActionsSnapshot:
	return null


func quick_actions_pending() -> bool:
	return false


func quick_actions_running() -> bool:
	return false


func quick_actions_can_cancel() -> bool:
	return false


func quick_actions_query() -> bool:
	return false


func quick_actions_cancel() -> bool:
	return false


func quick_actions_set_recovery(_method: int) -> bool:
	return false


func quick_actions_enter_theatre() -> bool:
	return false


func quick_actions_toggle_theatre(_scene_id: int) -> bool:
	return false


func quick_actions_move_to_scene(_id: int) -> bool:
	return false


func quick_actions_drain_hp(_pet: RocoEdgeQuickPet, _potion: RocoEdgeQuickHpPotion, _boss: RocoEdgeQuickHpDrainBoss) -> bool:
	return false


func quick_actions_drain_hp_pair(_first: RocoEdgeQuickPet, _second: RocoEdgeQuickPet, _potion: RocoEdgeQuickHpPotion) -> bool:
	return false


func quick_actions_drain_hp_many(_pets: Array[RocoEdgeQuickPet], _potion: RocoEdgeQuickHpPotion) -> bool:
	return false


func quick_actions_maintain_pet_in_scene(_pet: RocoEdgeQuickPet, _skill_id: int, _kind: int, _target_pp: int, _route: int) -> bool:
	return false


func quick_actions_store_all() -> bool:
	return false


func quick_actions_recover_all() -> RocoEdgeRequestAdmission:
	return null


func set_quick_actions_height(_height: float) -> bool:
	return false


## Whether the host carries the optional tool-preference surface at all. A fixture host
## that implements only the commands its check drives answers `false` here, and the
## coordinator neither subscribes nor restores choices instead of calling a method that
## is not there.
func tool_preferences_available() -> bool:
	return false


func tool_preferences() -> RocoEdgeToolPreferences:
	return null


func tool_preferences_ready() -> bool:
	return false


func remember_tool_recovery(_enabled: bool) -> bool:
	return false


func remember_tool_replay_skill_click(_enabled: bool) -> bool:
	return false


func remember_tool_community_descriptions(_enabled: bool) -> bool:
	return false


func remember_pp_choice(_pet: RocoEdgeQuickPet, _skill_id: int, _target_pp: int) -> bool:
	return false


func remember_hp_potion(_potion: RocoEdgeQuickHpPotion) -> bool:
	return false


func remember_tool_map(_id: int) -> bool:
	return false
