extends RefCounted
class_name RocoEdgeCombatInspectorCommunity

## Merged community lookups for the desktop inspector's skill tooltip.
##
## The host owns the fixed GitCode request and the shared application service;
## this owner only remembers which species were asked for, merges concurrent
## hovers and resolves one skill name against the validated text. A lookup is a
## genuine name→readings map: the source may carry duplicate names, which stay
## ambiguous instead of picking one.

const SUCCESS_TTL_MSEC := 3600 * 1000
const FAILURE_TTL_MSEC := 30 * 1000
const MAX_PETS := 64

## Emitted when a lookup for `pet_id` settles, so an open skill tooltip can
## swap its text without polling.
signal changed(pet_id: int)
signal invalidated

enum State { NEW, QUEUED, WANTED, FOUND, MISSING, FAILED }

class Entry extends RefCounted:
	## `State.NEW`; only this owner writes the field.
	var state := 0
	var at := 0
	var readings: Dictionary[String, PackedStringArray] = {}
	var failure_detail := ""

	func _init(initial_state: int, created_at: int, detail: String) -> void:
		state = initial_state
		at = created_at
		failure_detail = detail


## One hovered skill's resolved text. An empty `text` keeps the official body.
class Resolution extends RefCounted:
	var text: String
	var notice: String

	func _init(resolution_text: String, resolution_notice: String) -> void:
		text = resolution_text
		notice = resolution_notice


var _host: Variant = null
var _binding := RocoEdgeHostBinding.new()
var _entries: Dictionary[int, Entry] = {}
var _order: Array[int] = []
var _waiting: Array[int] = []
var _epoch := -1
var _can_query := false


## Rebind to the runtime host. An older host without the community lookup keeps
## every tooltip official; nothing else in the inspector changes.
func bind(host: Variant) -> void:
	if not is_instance_valid(host): host = null
	if _host == host:
		_sync_epoch()
		return
	_binding.disconnect_all()
	_host = host
	_clear_entries()
	_can_query = false
	if host == null: return
	_sync_epoch()
	# dynamic: duck-typed runtime host seam; an older host has no community signals.
	if host.has_signal(&"community_descriptions_ready") and host.has_signal(&"community_descriptions_failed"):
		_can_query = host.has_method("query_community_skill_descriptions")
		_binding.connect_to(host, &"community_descriptions_ready", _on_ready)
		_binding.connect_to(host, &"community_descriptions_failed", _on_failed)
		if host.has_signal(&"account_state_changed"):
			_binding.connect_to(host, &"account_state_changed", _account_changed)
		if host.has_signal(&"request_capacity_available"):
			_binding.connect_to(host, &"request_capacity_available", _on_capacity)


func _clear_entries() -> void:
	_entries.clear()
	_order.clear()
	_waiting.clear()


## Native view requests retire silently at an epoch change. A host can also
## finish changing epoch before its next account notification reaches the UI.
func _sync_epoch() -> bool:
	var epoch := int(_host.presentation_epoch()) if is_instance_valid(_host) and _host.has_method("presentation_epoch") else -1
	if _epoch == epoch: return false
	_epoch = epoch
	_clear_entries()
	return true


func _account_changed() -> void:
	if _sync_epoch(): invalidated.emit()


func _on_capacity() -> void:
	if _waiting.is_empty() or _sync_epoch(): return
	# Each pet occupies at most one of MAX_PETS slots. The inspector redraws
	# only the current hover, so a closed tooltip never starts background work.
	var waiting := _waiting
	_waiting = []
	for pet_id: int in waiting:
		var entry := _entries.get(pet_id) as Entry
		if entry == null or entry.state != State.QUEUED: continue
		entry.state = State.NEW
		changed.emit(pet_id)


func lookup(host: Variant, pet_id: int, skill: RocoEdgeCombatInspectorSkill) -> Resolution:
	bind(host)
	if pet_id <= 0: return Resolution.new("", "缺少宠物信息，显示官方描述")
	if skill == null: return Resolution.new("", "")
	if not _can_query: return Resolution.new("", "社区解析暂不可用，显示官方描述")
	var entry := _entry(pet_id)
	var now := Time.get_ticks_msec()
	if entry.state == State.NEW or (entry.state == State.FAILED and now - entry.at >= FAILURE_TTL_MSEC) or (entry.state in [State.FOUND, State.MISSING] and now - entry.at >= SUCCESS_TTL_MSEC):
		_request(pet_id, entry)
	match entry.state:
		State.QUEUED:
			if entry.readings.is_empty(): return Resolution.new("", "后台请求已满，暂时显示官方描述")
		State.WANTED:
			if entry.readings.is_empty(): return Resolution.new("", "正在读取社区解析，暂时显示官方描述")
		State.MISSING:
			return Resolution.new("", "社区暂未收录这只宠物，显示官方描述")
		State.FAILED:
			if not entry.failure_detail.is_empty():
				return Resolution.new("", "社区解析读取失败：%s，显示官方描述" % entry.failure_detail)
			return Resolution.new("", "社区解析读取失败，显示官方描述")
	# A successful document is refetched in the background after an hour; the
	# hover keeps the cached text until the replacement arrives.
	var readings: PackedStringArray = entry.readings.get(skill.display_name().strip_edges(), PackedStringArray())
	if readings.is_empty(): return Resolution.new("", "社区暂未收录此技能解析，显示官方描述")
	if readings.size() > 1: return Resolution.new("", "社区存在同名解析，显示官方描述")
	var text: String = str(readings[0]).strip_edges()
	if text.is_empty(): return Resolution.new("", "社区暂未收录此技能解析，显示官方描述")
	return Resolution.new(text, "来源：社区解析")


func _entry(pet_id: int) -> Entry:
	if _entries.has(pet_id): return _entries[pet_id]
	while _order.size() >= MAX_PETS:
		var retired: int = _order.pop_front()
		_entries.erase(retired)
		_waiting.erase(retired)
	var entry := Entry.new(State.NEW, 0, "")
	_entries[pet_id] = entry
	_order.append(pet_id)
	return entry


func _request(pet_id: int, entry: Entry) -> void:
	entry.state = State.WANTED
	entry.at = Time.get_ticks_msec()
	entry.failure_detail = ""
	# dynamic: duck-typed runtime host seam; the typed admission says whether the request was sent.
	var admission: RocoEdgeRequestAdmission = _host.query_community_skill_descriptions(pet_id)
	if admission != null and admission.is_accepted(): return
	if admission != null and admission.status() == RocoEdgeRequestAdmission.STATUS_CAPACITY and _host.has_signal(&"request_capacity_available"):
		entry.state = State.QUEUED
		_waiting.append(pet_id)
		return
	entry.state = State.FAILED
	entry.readings.clear()
	if admission != null:
		var failure := admission.error()
		if failure != null:
			entry.failure_detail = RocoEdgeRuntimeErrorText.detail(failure)
		if entry.failure_detail.is_empty():
			entry.failure_detail = str(admission.refusal_text()).strip_edges()


func _on_ready(pet_id: int, descriptions: RocoEdgeCommunityPetDescriptions) -> void:
	if _sync_epoch() or not _entries.has(pet_id): return
	var entry := _entries[pet_id]
	if entry.state != State.WANTED: return
	entry.at = Time.get_ticks_msec()
	entry.readings.clear()
	entry.failure_detail = ""
	if descriptions == null or not descriptions.found():
		entry.state = State.MISSING
		changed.emit(pet_id)
		return
	for skill: RocoEdgeCommunitySkillDescription in descriptions.skills():
		if skill == null: continue
		var name := skill.name().strip_edges()
		if name.is_empty(): continue
		var readings: PackedStringArray = entry.readings.get(name, PackedStringArray())
		readings.append(skill.description())
		entry.readings[name] = readings
	entry.state = State.FOUND
	changed.emit(pet_id)


func _on_failed(pet_id: int, error: RocoEdgeRuntimeError) -> void:
	if _sync_epoch() or not _entries.has(pet_id): return
	var entry := _entries[pet_id]
	if entry.state != State.WANTED and entry.state != State.FOUND: return
	entry.state = State.FAILED
	entry.readings.clear()
	entry.failure_detail = RocoEdgeRuntimeErrorText.detail(error)
	entry.at = Time.get_ticks_msec()
	changed.emit(pet_id)
