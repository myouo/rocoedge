extends RocoEdgeQuickActionsPort
class_name RocoEdgeQuickActionsHostAdapter

## The production side of the quick-actions port: the one place that connects the host's
## signals and maps the coordinator's queries onto it. The host stays duck-typed because
## the authored overlay binds the same adapter against fixture hosts in its checks; every
## call below still names the concrete command the runtime host implements.
##
## The connections go through `RocoEdgeHostBinding`, as every direct host seam does, so a
## reply that lands after the account or view moved on is dropped instead of drawn.
## `detach` is what a rebind or unbind calls.

var _host: Variant = null
var _binding := RocoEdgeHostBinding.new()


func _init(host: Variant) -> void:
	_host = host
	if _host == null:
		return
	_binding.connect_to(_host, &"account_state_changed", _on_account_state_changed)
	_binding.connect_to(_host, &"combat_state_changed", _on_combat_state_changed)
	_binding.connect_to(_host, &"quick_actions_changed", _on_quick_actions_changed)
	_binding.connect_to(_host, &"quick_actions_invalidated", _on_quick_actions_invalidated)
	_binding.connect_to(_host, &"quick_action_failed", _on_quick_action_failed)
	_binding.connect_to(_host, &"quick_action_completed", _on_quick_action_completed)
	_binding.connect_to(_host, &"session_command_failed", _on_session_command_failed)
	_binding.connect_to(_host, &"control_settings_changed", _on_control_settings_changed)
	_binding.connect_to(_host, &"control_settings_failed", _on_control_settings_failed)
	# The optional preference surface is a method-gated host capability, the same gate
	# the coordinator used to read directly.
	if _host.has_method("tool_preferences"):
		_binding.connect_to(_host, &"tool_preferences_changed", _on_tool_preferences_changed)


func detach() -> void:
	if _host == null:
		return
	_binding.disconnect_all()
	_host = null


func assets() -> Object:
	return _host


func control_settings() -> RocoEdgeControlSettings:
	return _host.control_settings() if _host != null else null


func account_session_online() -> bool:
	return _host != null and _host.account_session_online()


func account_authenticated() -> bool:
	return _host != null and _host.account_authenticated()


func account_uin() -> int:
	return int(_host.account_uin()) if _host != null else 0


func combat_snapshot() -> RocoEdgeCombatReadSnapshot:
	return _host.combat_snapshot() if _host != null else null


func pending_operation(operation: int) -> bool:
	return _host != null and _host.pending_operation(operation)


func quick_actions_snapshot() -> RocoEdgeQuickActionsSnapshot:
	return _host.quick_actions_snapshot() if _host != null else null


func quick_actions_pending() -> bool:
	return _host != null and _host.quick_actions_pending()


func quick_actions_running() -> bool:
	return _host != null and _host.quick_actions_running()


func quick_actions_can_cancel() -> bool:
	return _host != null and _host.quick_actions_can_cancel()


func quick_actions_query() -> bool:
	return _host != null and _host.quick_actions_query()


func quick_actions_cancel() -> bool:
	return _host != null and _host.quick_actions_cancel()


func quick_actions_set_recovery(method: int) -> bool:
	return _host != null and _host.quick_actions_set_recovery(method)


func quick_actions_enter_theatre() -> bool:
	return _host != null and _host.quick_actions_enter_theatre()


func quick_actions_toggle_theatre(scene_id: int) -> bool:
	return _host != null and _host.quick_actions_toggle_theatre(scene_id)


func quick_actions_move_to_scene(id: int) -> bool:
	return _host != null and _host.quick_actions_move_to_scene(id)


func quick_actions_drain_hp(pet: RocoEdgeQuickPet, potion: RocoEdgeQuickHpPotion, boss: RocoEdgeQuickHpDrainBoss) -> bool:
	return _host != null and _host.quick_actions_drain_hp(pet, potion, boss)


func quick_actions_drain_hp_pair(first: RocoEdgeQuickPet, second: RocoEdgeQuickPet, potion: RocoEdgeQuickHpPotion) -> bool:
	return _host != null and _host.quick_actions_drain_hp_pair(first, second, potion)


func quick_actions_drain_hp_many(pets: Array[RocoEdgeQuickPet], potion: RocoEdgeQuickHpPotion) -> bool:
	return _host != null and _host.quick_actions_drain_hp_many(pets, potion)


func quick_actions_maintain_pet_in_scene(pet: RocoEdgeQuickPet, skill_id: int, kind: int, target_pp: int, route: int) -> bool:
	return _host != null and _host.quick_actions_maintain_pet_in_scene(pet, skill_id, kind, target_pp, route)


func quick_actions_store_all() -> bool:
	return _host != null and _host.quick_actions_store_all()


func quick_actions_recover_all() -> bool:
	return _host != null and _host.quick_actions_recover_all().is_accepted()


func set_quick_actions_height(height: float) -> bool:
	return _host != null and _host.set_quick_actions_height(height)


func tool_preferences_available() -> bool:
	return _host != null and _host.has_method("tool_preferences")


func tool_preferences() -> RocoEdgeToolPreferences:
	return _host.tool_preferences() if tool_preferences_available() else null


func tool_preferences_ready() -> bool:
	return _host != null and _host.has_method("phase") and _host.phase() == RocoEdgeHostPhase.READY


func remember_tool_recovery(enabled: bool) -> bool:
	return _host.remember_tool_recovery(enabled) if _host != null and _host.has_method("remember_tool_recovery") else false


func remember_tool_replay_skill_click(enabled: bool) -> bool:
	return _host.remember_tool_replay_skill_click(enabled) if _host != null and _host.has_method("remember_tool_replay_skill_click") else false


func remember_tool_community_descriptions(enabled: bool) -> bool:
	return _host.remember_tool_community_descriptions(enabled) if _host != null and _host.has_method("remember_tool_community_descriptions") else false


func remember_pp_choice(pet: RocoEdgeQuickPet, skill_id: int, target_pp: int) -> bool:
	return _host.remember_pp_choice(pet, skill_id, target_pp) if _host != null and _host.has_method("remember_pp_choice") else false


func remember_hp_potion(potion: RocoEdgeQuickHpPotion) -> bool:
	return _host.remember_hp_potion(potion) if _host != null and _host.has_method("remember_hp_potion") else false


func remember_tool_map(id: int) -> bool:
	return _host.remember_tool_map(id) if _host != null and _host.has_method("remember_tool_map") else false


# --- replies -----------------------------------------------------------------


func _on_account_state_changed() -> void:
	account_state_changed.emit()


func _on_combat_state_changed() -> void:
	combat_state_changed.emit()


func _on_tool_preferences_changed() -> void:
	tool_preferences_changed.emit()


func _on_quick_actions_changed() -> void:
	quick_actions_changed.emit()


func _on_quick_actions_invalidated() -> void:
	quick_actions_invalidated.emit()


func _on_quick_action_failed(error: RocoEdgeRuntimeError) -> void:
	quick_action_failed.emit(error.code(), error.message())


func _on_quick_action_completed(message: String) -> void:
	quick_action_completed.emit(message)


func _on_session_command_failed(id: int, operation: int, error: RocoEdgeRuntimeError) -> void:
	session_command_failed.emit(id, operation, error)


func _on_control_settings_changed(settings: RocoEdgeControlSettings) -> void:
	control_settings_changed.emit(settings)


func _on_control_settings_failed(error: RocoEdgeRuntimeError) -> void:
	control_settings_failed.emit(error.message())
