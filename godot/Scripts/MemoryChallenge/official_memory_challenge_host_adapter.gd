extends RocoEdgeMemoryChallengePort
class_name RocoEdgeMemoryChallengeHostAdapter

## 生产侧的端口实现：唯一连接扩展的回忆挑战赛信号、把窗口命令映射到宿主的 GDScript。
## 连接都走 `RocoEdgeHostBinding`，所以账号或视图已经换掉之后才落地的回复会被丢弃。

var _host: RocoEdgeRuntimeHost = null
var _binding := RocoEdgeHostBinding.new()
## 一键恢复走的是系别赛那条共享命令，所以它的完成/失败也落在系别赛的信号上。只有本端口
## 真的发过一次恢复、还没收到结果时才把失败算到自己头上；系别赛的其他失败与这里无关。
var _recovery_pending := false


func _init(host: RocoEdgeRuntimeHost) -> void:
	_host = host
	_binding.connect_to(host, &"beginner_memory_info_ready", _on_info)
	_binding.connect_to(host, &"beginner_memory_match_ready", _on_match)
	_binding.connect_to(host, &"beginner_memory_cancel_completed", _on_cancel_completed)
	_binding.connect_to(host, &"beginner_memory_battle_result_received", _on_battle_result)
	_binding.connect_to(host, &"beginner_memory_combat_finished", _on_combat_finished)
	_binding.connect_to(host, &"beginner_memory_request_failed", _on_failed)
	_binding.connect_to(host, &"type_ladder_recovery_completed", _on_recovery_completed)
	_binding.connect_to(host, &"type_ladder_request_failed", _on_type_ladder_failed)


## The shell owns this adapter for the whole host lifetime. A window that unbinds only drops
## its own connections; detaching here would leave the reopened window with nothing to call,
## which is how a close-then-open used to call through a null host.
func detach() -> void:
	_recovery_pending = false
	if _host == null:
		return
	_binding.disconnect_all()
	_host = null


func assets() -> Object:
	return _host


func query_info() -> RocoEdgeRequestAdmission:
	return _host.beginner_memory_query_info() if _host != null else null


func start_match() -> RocoEdgeRequestAdmission:
	return _host.beginner_memory_start_match() if _host != null else null


func cancel_match() -> RocoEdgeRequestAdmission:
	return _host.beginner_memory_cancel_match() if _host != null else null


func start_battle() -> RocoEdgeRequestAdmission:
	return _host.beginner_memory_start_battle() if _host != null else null


func take_battle_result() -> RocoEdgeRequestAdmission:
	return _host.beginner_memory_take_battle_result() if _host != null else null


func pending(operation: int) -> bool:
	return _host.pending_operation(operation) if _host != null else false


func recover_spirits() -> bool:
	if _host == null:
		return false
	_recovery_pending = _host.type_ladder_recover_spirits()
	return _recovery_pending


func account_vip() -> bool:
	if _host == null:
		return false
	if _host.account_role_detail_available():
		var detail := _host.account_role_detail()
		if detail != null:
			return bool(detail.is_vip())
	return bool(_host.pet_storage_capacity_vip())


func spirit_name(spirit_id: int) -> String:
	if _host == null:
		return ""
	var definition: RocoEdgePetDefinition = _host.pet_definition(spirit_id)
	if definition == null or int(definition.status()) != RocoEdgePetDefinition.FOUND:
		return ""
	var raw_name: Variant = definition.name()
	return str(raw_name) if raw_name is String else ""


func skill_name(skill_id: int) -> String:
	if _host == null:
		return ""
	var definition: RocoEdgeSkillDefinition = _host.skill_definition(skill_id)
	if definition == null or int(definition.status()) != RocoEdgePetDefinition.FOUND:
		return ""
	var raw_name: Variant = definition.name()
	return str(raw_name) if raw_name is String else ""


func _on_info(info: RefCounted) -> void:
	info_ready.emit(info)


func _on_match(matched: RefCounted) -> void:
	match_ready.emit(matched)


func _on_cancel_completed() -> void:
	cancel_completed.emit()


func _on_battle_result(result: RefCounted) -> void:
	battle_result_received.emit(result)


func _on_combat_finished() -> void:
	combat_finished.emit()


func _on_failed(operation: int, error: RocoEdgeRuntimeError) -> void:
	request_failed.emit(operation, error)


func _on_recovery_completed() -> void:
	if not _recovery_pending:
		return
	_recovery_pending = false
	recovery_completed.emit()


func _on_type_ladder_failed(failure: RocoEdgeTypeLadderFailure) -> void:
	if not _recovery_pending:
		return
	_recovery_pending = false
	recovery_failed.emit(String(failure.message()))
