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

enum State { NEW, WANTED, FOUND, MISSING, FAILED }

class Entry extends RefCounted:
	## `State.NEW`; only this owner writes the field.
	var state := 0
	var at := 0
	var readings: Dictionary[String, PackedStringArray] = {}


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


## Rebind to the runtime host. An older host without the community lookup keeps
## every tooltip official; nothing else in the inspector changes.
func bind(host: Variant) -> void:
	if _host == host: return
	_binding.disconnect_all()
	_host = host
	if host == null or not is_instance_valid(host): return
	# dynamic: duck-typed runtime host seam; an older host has no community signals.
	if host.has_signal(&"community_descriptions_ready") and host.has_signal(&"community_descriptions_failed"):
		_binding.connect_to(host, &"community_descriptions_ready", _on_ready)
		_binding.connect_to(host, &"community_descriptions_failed", _on_failed)


func lookup(host: Variant, pet_id: int, skill: RocoEdgeCombatInspectorSkill) -> Resolution:
	bind(host)
	if pet_id <= 0: return Resolution.new("", "缺少宠物信息，显示官方描述")
	if skill == null: return Resolution.new("", "")
	var entry := _entry(pet_id)
	var now := Time.get_ticks_msec()
	if entry.state == State.NEW:
		_request(host, pet_id, entry)
		return Resolution.new("", "正在读取社区解析，暂时显示官方描述")
	match entry.state:
		State.WANTED:
			if entry.readings.is_empty(): return Resolution.new("", "正在读取社区解析，暂时显示官方描述")
		State.MISSING:
			return Resolution.new("", "社区暂未收录这只宠物，显示官方描述")
		State.FAILED:
			if now - entry.at < FAILURE_TTL_MSEC: return Resolution.new("", "社区解析读取失败，显示官方描述")
			_request(host, pet_id, entry)
			return Resolution.new("", "正在读取社区解析，暂时显示官方描述")
	# A successful document is refetched in the background after an hour; the
	# hover keeps the cached text until the replacement arrives.
	if now - entry.at >= SUCCESS_TTL_MSEC: _request(host, pet_id, entry)
	var readings: PackedStringArray = entry.readings.get(skill.display_name().strip_edges(), PackedStringArray())
	if readings.is_empty(): return Resolution.new("", "社区暂未收录此技能解析，显示官方描述")
	if readings.size() > 1: return Resolution.new("", "社区存在同名解析，显示官方描述")
	var text: String = str(readings[0]).strip_edges()
	if text.is_empty(): return Resolution.new("", "社区暂未收录此技能解析，显示官方描述")
	return Resolution.new(text, "来源：社区解析")


func _entry(pet_id: int) -> Entry:
	if _entries.has(pet_id): return _entries[pet_id]
	while _order.size() >= MAX_PETS:
		_entries.erase(_order.pop_front())
	var entry := Entry.new()
	_entries[pet_id] = entry
	_order.append(pet_id)
	return entry


func _request(host: Variant, pet_id: int, entry: Entry) -> void:
	entry.state = State.WANTED
	entry.at = Time.get_ticks_msec()
	if host == null or not is_instance_valid(host) or not host.has_method("query_community_skill_descriptions"):
		entry.state = State.FAILED
		return
	# dynamic: duck-typed runtime host seam; the typed admission says whether the request was sent.
	var admission: RocoEdgeRequestAdmission = host.query_community_skill_descriptions(pet_id)
	if admission == null or not admission.is_accepted(): entry.state = State.FAILED


func _on_ready(pet_id: int, descriptions: RocoEdgeCommunityPetDescriptions) -> void:
	var entry := _entry(pet_id)
	entry.at = Time.get_ticks_msec()
	entry.readings.clear()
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


func _on_failed(pet_id: int, _error: RocoEdgeRuntimeError) -> void:
	var entry := _entry(pet_id)
	entry.state = State.FAILED
	entry.at = Time.get_ticks_msec()
	changed.emit(pet_id)
