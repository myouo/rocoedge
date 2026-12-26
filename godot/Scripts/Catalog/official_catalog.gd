extends RefCounted
class_name RocoEdgeOfficialCatalog

## RocoEdge 的只读资料门面。每种事实都直接问宿主上那份由 core 解析、校验并持有的
## 官方静态数据索引：这里不读归档、不缓存业务定义，也不在离线时拿旧表兜底。
##
## 宿主不可用、索引尚未就绪或 id 确实未收录时，查询会记下**按种类、槽位和编号区分**
## 的失败并返回显式的缺失记录；再次调用就是重试，只有本身份重新取得定义才会清掉本
## 身份的失败。别的定义成功不会掩盖这个失败。
##
## 种类和身份是闭集：`DefinitionKey` 用枚举加具名字段表达，不把 `"equipment:1"` 之类
## 的复合身份编码进字符串。

## 一条官方资料请求的完整身份。装备编号在不同槽位会重复，成就称号等级在不同称号下
## 也会重复，所以槽位/等级和编号一样是身份的一部分。
class DefinitionKey extends RefCounted:
	enum Kind {
		PET,
		DIRECTORY,
		SKILL,
		ITEM,
		EQUIPMENT,
		ROOM,
		ACHIEVEMENT_TITLE,
		BLOODLINE,
		TEMPERAMENT,
	}

	var kind: Kind
	var id: int
	var slot: int
	var level: int

	func _init(
		key_kind: Kind,
		definition_id: int,
		definition_slot: int = 0,
		definition_level: int = 0
	) -> void:
		kind = key_kind
		id = definition_id
		slot = definition_slot
		level = definition_level

	static func pet(definition_id: int) -> DefinitionKey:
		return DefinitionKey.new(Kind.PET, definition_id)

	static func directory() -> DefinitionKey:
		return DefinitionKey.new(Kind.DIRECTORY, 0)

	static func skill(definition_id: int) -> DefinitionKey:
		return DefinitionKey.new(Kind.SKILL, definition_id)

	static func item(definition_id: int) -> DefinitionKey:
		return DefinitionKey.new(Kind.ITEM, definition_id)

	static func equipment(equipment_slot: int, definition_id: int) -> DefinitionKey:
		return DefinitionKey.new(Kind.EQUIPMENT, definition_id, equipment_slot)

	static func room(definition_id: int) -> DefinitionKey:
		return DefinitionKey.new(Kind.ROOM, definition_id)

	static func achievement_title(title_id: int, title_level: int) -> DefinitionKey:
		return DefinitionKey.new(Kind.ACHIEVEMENT_TITLE, title_id, 0, title_level)

	static func bloodline(definition_id: int) -> DefinitionKey:
		return DefinitionKey.new(Kind.BLOODLINE, definition_id)

	static func temperament(definition_id: int) -> DefinitionKey:
		return DefinitionKey.new(Kind.TEMPERAMENT, definition_id)

	func description() -> String:
		match kind:
			Kind.PET: return "宠物 %d" % id
			Kind.DIRECTORY: return "宠物目录"
			Kind.SKILL: return "技能 %d" % id
			Kind.ITEM: return "道具 %d" % id
			Kind.EQUIPMENT: return "装备槽 %d 的 %d" % [slot, id]
			Kind.ROOM: return "服务器 %d" % id
			Kind.ACHIEVEMENT_TITLE: return "成就称号 %d-%d" % [id, level]
			Kind.BLOODLINE: return "血脉 %d" % id
			_: return "性格 %d" % id

	## The dictionary key for this identity. This is an internal encoding of typed
	## fields (kind, id, slot/level), never a user-visible composite string.
	func code() -> int:
		var secondary := (
			slot if kind == Kind.EQUIPMENT
			else level if kind == Kind.ACHIEVEMENT_TITLE
			else 0
		)
		return (int(kind) << 60) | ((secondary & 0x3fffffff) << 30) | (id & 0x3fffffff)


## 一次正式消费边界上的资料失败。`kind` 是失败性质，`definition` 是请求的身份；
## 两者共同构成失败的身份。
class DefinitionFailure extends RefCounted:
	enum Kind { MISSING, UNAVAILABLE }

	var kind: Kind
	var definition: DefinitionKey
	var detail: String

	func _init(
		failure_kind: Kind,
		definition_key: DefinitionKey,
		message: String
	) -> void:
		kind = failure_kind
		definition = definition_key
		detail = message


var _name_search := RocoEdgeNameSearch.new()
var _runtime_host: Object = null
var _failures: Dictionary[int, DefinitionFailure] = {}


## The GDExtension host is duck-typed by the checks, so the seam takes any object.
func bind_runtime(runtime_host: Object) -> void:
	_runtime_host = runtime_host
	_failures.clear()


## Every failure still open after the last read. An empty array means every definition
## requested since bind has been answered by the shared index.
func failures() -> Array[DefinitionFailure]:
	var values: Array[DefinitionFailure] = []
	values.assign(_failures.values())
	return values


## The failure for exactly this identity, or null when it was answered or never asked.
func failure(definition: DefinitionKey) -> DefinitionFailure:
	return _failures.get(definition.code())


func pet_name_matches(name: String, spirit_id: int, query: String) -> bool:
	return str(spirit_id).contains(query.strip_edges()) or _name_search.matches_name(name, query)


func pet(id: int) -> RocoEdgeCatalogPet:
	var key := DefinitionKey.pet(id)
	if _runtime_host == null:
		_record_failure(key, DefinitionFailure.Kind.UNAVAILABLE, "官方宠物资料未连接")
		return RocoEdgeCatalogPet.empty()
	var live: RocoEdgePetDefinition = _runtime_host.pet_definition(id)
	if not _definition_ready(key, live.status(), live.error_message()):
		return RocoEdgeCatalogPet.empty()
	var raw_features: Variant = live.features()
	if not (raw_features is PackedInt32Array):
		_record_failure(key, DefinitionFailure.Kind.UNAVAILABLE, "官方宠物资料缺少元素数据")
		return RocoEdgeCatalogPet.empty()
	var resource_value: Variant = live.resource_id()
	if typeof(resource_value) != TYPE_INT:
		_record_failure(key, DefinitionFailure.Kind.UNAVAILABLE, "官方宠物资料缺少资源编号")
		return RocoEdgeCatalogPet.empty()
	var elements: Array[int] = []
	elements.assign(raw_features)
	var base := RocoEdgeCatalogBaseStats.new(
		true,
		int(live.base_hp()),
		int(live.base_attack()),
		int(live.base_defense()),
		int(live.base_magic_attack()),
		int(live.base_magic_defense()),
		int(live.base_speed())
	)
	var details := RocoEdgeCatalogPetDetails.new(
		str(live.group_label()),
		str(live.height()),
		str(live.weight()),
		str(live.interest()),
		str(live.color()),
		str(live.description()),
		str(live.evolution_label()),
		base
	)
	return RocoEdgeCatalogPet.new(
		true,
		id,
		str(live.name()),
		int(resource_value),
		str(live.movie_source()),
		str(live.icon_source()),
		elements,
		int(live.experience_type()),
		details
	)


func pet_ids() -> Array[int]:
	var key := DefinitionKey.directory()
	if _runtime_host == null:
		_record_failure(key, DefinitionFailure.Kind.UNAVAILABLE, "官方宠物目录未连接")
		return []
	var directory: RocoEdgeSpiritDirectory = _runtime_host.official_spirit_ids()
	if not _definition_ready(key, directory.status(), directory.error_message()):
		return []
	var ids: Array[int] = []
	ids.assign(directory.ids())
	return ids


func item(id: int) -> RocoEdgeCatalogItem:
	var key := DefinitionKey.item(id)
	if _runtime_host == null:
		_record_failure(key, DefinitionFailure.Kind.UNAVAILABLE, "官方道具资料未连接")
		return RocoEdgeCatalogItem.unavailable(id, "官方道具资料未连接")
	var live: RocoEdgeItemDefinition = _runtime_host.item_definition(id)
	match live.status():
		RocoEdgePetDefinition.FOUND:
			var use_route: Variant = live.use_route()
			if typeof(use_route) != TYPE_INT:
				_record_failure(key, DefinitionFailure.Kind.UNAVAILABLE, "官方道具资料缺少使用方式")
				return RocoEdgeCatalogItem.unavailable(id, "官方道具资料缺少使用方式")
			_clear_failure(key)
			return RocoEdgeCatalogItem.new(RocoEdgeCatalogItem.Status.FOUND, id, live.name(), live.description(), live.item_type(), live.subtype(), "", int(use_route))
		RocoEdgePetDefinition.MISSING:
			_record_failure(key, DefinitionFailure.Kind.MISSING, "官方未收录该道具")
			return RocoEdgeCatalogItem.missing(id)
		_:
			_record_failure(key, DefinitionFailure.Kind.UNAVAILABLE, str(live.error_message()))
			return RocoEdgeCatalogItem.unavailable(id, str(live.error_message()))


func equipment(slot: int, id: int) -> RocoEdgeCatalogEquipment:
	var key := DefinitionKey.equipment(slot, id)
	if _runtime_host == null:
		_record_failure(key, DefinitionFailure.Kind.UNAVAILABLE, "官方装备资料未连接")
		return RocoEdgeCatalogEquipment.unavailable(slot, id, "官方装备资料未连接")
	var live: RocoEdgeEquipmentDefinition = _runtime_host.equipment_definition(slot, id)
	match live.status():
		RocoEdgePetDefinition.FOUND:
			_clear_failure(key)
			return RocoEdgeCatalogEquipment.new(RocoEdgeCatalogEquipment.Status.FOUND, id, slot, live.name(), live.required_level())
		RocoEdgePetDefinition.MISSING:
			_record_failure(key, DefinitionFailure.Kind.MISSING, "官方未收录该装备")
			return RocoEdgeCatalogEquipment.missing(slot, id)
		_:
			_record_failure(key, DefinitionFailure.Kind.UNAVAILABLE, str(live.error_message()))
			return RocoEdgeCatalogEquipment.unavailable(slot, id, str(live.error_message()))


func pet_name(id: int) -> String:
	var key := DefinitionKey.pet(id)
	if _runtime_host == null:
		_record_failure(key, DefinitionFailure.Kind.UNAVAILABLE, "官方宠物资料未连接")
		return "宠物资料未就绪（编号%d）" % id
	var definition: RocoEdgePetDefinition = _runtime_host.pet_definition(id)
	match definition.status():
		RocoEdgePetDefinition.FOUND:
			_clear_failure(key)
			return str(definition.name())
		RocoEdgePetDefinition.MISSING:
			_record_failure(key, DefinitionFailure.Kind.MISSING, "官方未收录该宠物")
			return "官方未收录的宠物（编号%d）" % id
		_:
			_record_failure(key, DefinitionFailure.Kind.UNAVAILABLE, str(definition.error_message()))
			return "宠物资料未就绪（编号%d）" % id


## A server/room display name from the same official RoomList the shared layer parses.
func server_name(id: int) -> String:
	var key := DefinitionKey.room(id)
	if _runtime_host == null:
		_record_failure(key, DefinitionFailure.Kind.UNAVAILABLE, "官方服务器资料未连接")
		return "服务器名称资料未就绪（编号%d）" % id
	var live: RocoEdgeRoomInfo = _runtime_host.room_info(id)
	match live.status():
		RocoEdgePetDefinition.FOUND:
			_clear_failure(key)
			return live.name()
		RocoEdgePetDefinition.MISSING:
			_record_failure(key, DefinitionFailure.Kind.MISSING, "官方未收录该服务器")
			return "官方未收录的服务器（编号%d）" % id
		_:
			_record_failure(key, DefinitionFailure.Kind.UNAVAILABLE, str(live.error_message()))
			return "服务器名称资料未就绪（编号%d）" % id


func skill(id: int) -> RocoEdgeCatalogSkill:
	var key := DefinitionKey.skill(id)
	if _runtime_host == null:
		_record_failure(key, DefinitionFailure.Kind.UNAVAILABLE, "官方技能资料未连接")
		return RocoEdgeCatalogSkill.empty()
	var live: RocoEdgeSkillDefinition = _runtime_host.skill_definition(id)
	if not _definition_ready(key, live.status(), live.error_message()):
		return RocoEdgeCatalogSkill.empty()
	var resource_value: Variant = live.resource_id()
	var resource_id := 0
	if typeof(resource_value) == TYPE_INT:
		resource_id = int(resource_value)
	elif typeof(resource_value) != TYPE_NIL:
		_record_failure(key, DefinitionFailure.Kind.UNAVAILABLE, "官方技能资料资源编号无效")
		return RocoEdgeCatalogSkill.empty()
	var description := str(live.description())
	var description2 := str(live.description2())
	if not description2.is_empty():
		description += "\n" + description2
	var power := str(live.power())
	return RocoEdgeCatalogSkill.new(
		true,
		id,
		str(live.name()),
		resource_id,
		int(live.damage_type()),
		int(live.attack_type()),
		true,
		int(live.speed()),
		int(live.pp_max()),
		description,
		int(live.property()),
		power
	)


func bloodline(id: int) -> RocoEdgeCatalogTrait:
	var key := DefinitionKey.bloodline(id)
	if _runtime_host == null:
		_record_failure(key, DefinitionFailure.Kind.UNAVAILABLE, "官方血统资料未连接")
		return RocoEdgeCatalogTrait.empty()
	var live: RocoEdgeTalentDefinition = _runtime_host.talent_definition(id)
	if not _definition_ready(key, live.status(), live.error_message()):
		return RocoEdgeCatalogTrait.empty()
	return RocoEdgeCatalogTrait.new(true, id, str(live.name()), str(live.description()))


func skill_name(id: int) -> String:
	var definition := skill(id)
	if definition.found: return definition.name
	var failure: DefinitionFailure = failure(DefinitionKey.skill(id))
	return "官方未收录的技能（编号%d）" % id if failure != null and failure.kind == DefinitionFailure.Kind.MISSING else "技能资料未就绪（编号%d）" % id


func temperament(id: int) -> String:
	var key := DefinitionKey.temperament(id)
	if _runtime_host == null:
		_record_failure(key, DefinitionFailure.Kind.UNAVAILABLE, "官方性格资料未连接")
		return "性格资料未就绪"
	var label: String = _runtime_host.temperament_name(id)
	if not label.is_empty():
		_clear_failure(key)
		return label
	_record_failure(key, DefinitionFailure.Kind.MISSING, "官方未收录该性格")
	return "官方未收录的性格"


func has_temperament(id: int) -> bool:
	if _runtime_host == null:
		return false
	return not str(_runtime_host.temperament_name(id)).is_empty()


func temperament_label(id: int) -> String:
	var key := DefinitionKey.temperament(id)
	if _runtime_host == null:
		_record_failure(key, DefinitionFailure.Kind.UNAVAILABLE, "官方性格资料未连接")
		return "性格资料未就绪"
	var label: String = _runtime_host.temperament_label(id)
	if not label.is_empty():
		_clear_failure(key)
		return label
	_record_failure(key, DefinitionFailure.Kind.MISSING, "官方未收录该性格")
	return "官方未收录的性格"


## Experience required to advance out of `level`, or `-1` when the pet definition is
## unavailable/unknown or the level is outside the shared ladder. Callers must not treat
## `-1` as zero experience.
func experience_for_level(pet_id: int, level: int) -> int:
	var key := DefinitionKey.pet(pet_id)
	if _runtime_host == null:
		_record_failure(key, DefinitionFailure.Kind.UNAVAILABLE, "官方宠物资料未连接")
		return -1
	var live: RocoEdgePetDefinition = _runtime_host.pet_definition(pet_id)
	if not _definition_ready(key, live.status(), live.error_message()):
		return -1
	if level < 1:
		return -1
	var value: Variant = live.experience_for_level(level)
	if typeof(value) != TYPE_INT:
		_record_failure(key, DefinitionFailure.Kind.UNAVAILABLE, "官方宠物资料缺少经验曲线")
		return -1
	return int(value)


## The generated icon for one element id, or `null` for "no element" and for an id
## the art projection has no icon for. `Tools/generate_official_*` writes exactly one
## file per element under `Assets/Official/Elements/`, so the template is a generator
## contract; naming it once here keeps each caller from re-deriving it.
static func element_icon(element_id: int) -> Texture2D:
	if element_id <= 0:
		return null
	var path := "res://Assets/Official/Elements/ICON_%d.png" % element_id
	return load(path) if ResourceLoader.exists(path) else null


func achieve_title_label(title_id: int, title_level: int) -> String:
	# No selected title is genuine absence, not a failed official lookup.
	if title_id <= 0 or title_level <= 0:
		return ""
	var key := DefinitionKey.achievement_title(title_id, title_level)
	if _runtime_host == null:
		_record_failure(key, DefinitionFailure.Kind.UNAVAILABLE, "官方成就称号资料未连接")
		return "成就称号资料未就绪（编号%d-%d）" % [title_id, title_level]
	var live: RocoEdgeAchievementTitleLevel = _runtime_host.achievement_title_level(title_id, title_level)
	match live.status():
		RocoEdgePetDefinition.FOUND:
			_clear_failure(key)
			return live.label()
		RocoEdgePetDefinition.MISSING:
			_record_failure(key, DefinitionFailure.Kind.MISSING, "官方未收录该成就称号等级")
			return "官方未收录的成就称号（编号%d-%d）" % [title_id, title_level]
		_:
			_record_failure(key, DefinitionFailure.Kind.UNAVAILABLE, str(live.error_message()))
			return "成就称号资料未就绪（编号%d-%d）" % [title_id, title_level]


func _definition_ready(key: DefinitionKey, status: int, message: String) -> bool:
	if status == RocoEdgePetDefinition.FOUND:
		_clear_failure(key)
		return true
	var detail := "官方配置未收录%s" % key.description() if status == RocoEdgePetDefinition.MISSING else message
	if status == RocoEdgePetDefinition.MISSING:
		_record_failure(key, DefinitionFailure.Kind.MISSING, detail)
	else:
		_record_failure(key, DefinitionFailure.Kind.UNAVAILABLE, detail)
	return false


func _record_failure(
	key: DefinitionKey,
	kind: DefinitionFailure.Kind,
	detail: String
) -> void:
	# Repaints from departing views ask for definitions while the host is already
	# leaving. The answered "unavailable" is that teardown, not a missing official
	# configuration, so it must not warn. Every query records through here, so no
	# definition kind can bypass the rule.
	if _host_is_leaving():
		return
	var code := key.code()
	var previous: DefinitionFailure = _failures.get(code)
	if previous == null or previous.kind != kind or previous.detail != detail:
		push_warning("官方资料：%s %s" % [key.description(), detail])
	_failures[code] = DefinitionFailure.new(kind, key, detail)


func _clear_failure(key: DefinitionKey) -> void:
	_failures.erase(key.code())


## The authored scene retires `Runtime` before `Overlays` and `Screens`, and its
## clients forward STOPPING while the tree is still alive; both later leave the
## host unable to answer. Phase is optional at the duck-typed test seam.
func _host_is_leaving() -> bool:
	if not (_runtime_host is Node):
		return false
	# Generic Object/Node operations, not host seam methods: the duck-typed test
	# stand-ins share only the authored queries.
	var node := _runtime_host as Node
	if not node.is_inside_tree():
		return true
	if not node.has_method(&"phase"):
		return false
	var phase := int(node.call(&"phase"))
	return phase in [
		RocoEdgeHostPhase.STOPPING,
		RocoEdgeHostPhase.STOPPED,
		RocoEdgeHostPhase.SHUTDOWN_FAILED,
	]
