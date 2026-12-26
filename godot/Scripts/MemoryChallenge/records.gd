extends RefCounted
class_name RocoEdgeMemoryChallengeSlot

## 一个上阵槽位在一次查询里的读数。六个槽位固定存在；服务端给几只就填几只，其余是空槽。
##
## 资格、资格原因与重复标记都来自共享应用层的 `BeginnerMemoryInfoDto` 投影；槽位记录只保存
## 本格要显示的读数，不再按 `canfight` 原始码或同队名单自行判定。

var spirit_id: int
var level: int
var skin: int
var eligibility: int
var eligible: bool
var eligibility_reason: String
var repeated: bool
var occupied: bool


func _init(
		p_spirit_id: int = 0,
		p_level: int = 0,
		p_skin: int = 0,
		p_eligibility: int = RocoEdgeBeginnerMemoryEligibility.READY,
		p_eligible: bool = true,
		p_eligibility_reason: String = "",
		p_repeated: bool = false,
		p_occupied: bool = false) -> void:
	spirit_id = p_spirit_id
	level = p_level
	skin = p_skin
	eligibility = p_eligibility
	eligible = p_eligible
	eligibility_reason = p_eligibility_reason
	repeated = p_repeated
	occupied = p_occupied


static func absent() -> RocoEdgeMemoryChallengeSlot:
	return RocoEdgeMemoryChallengeSlot.new()


static func from_info(spirit: RefCounted) -> RocoEdgeMemoryChallengeSlot:
	return RocoEdgeMemoryChallengeSlot.new(
		int(spirit.spirit_id),
		int(spirit.level),
		int(spirit.skin),
		int(spirit.eligibility),
		bool(spirit.eligible),
		str(spirit.eligibility_reason),
		bool(spirit.repeated),
		true)


## 共享资格原因优先；否则才看共享的重复标记。两者都没有时是空串。
func tip() -> String:
	if not eligible:
		return eligibility_reason
	if repeated:
		return RocoEdgeMemoryChallengeRules.WORDS_SPIRIT_REPEAT
	return ""


func shows_cross() -> bool:
	return occupied and (not eligible or repeated)
