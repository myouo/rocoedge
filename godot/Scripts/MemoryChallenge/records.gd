extends RefCounted
class_name RocoEdgeMemoryChallengeSlot

## 一个上阵槽位在一次查询里的读数。六个槽位固定存在；服务端给几只就填几只，其余是空槽。
##
## `reviewed_duplicate` 不在服务端字段里：`CtlList02.isRepeatSpirit` 在客户端比较同队 petId，
## 重复的那只挂「相同的宠物不能一起上阵！」。这是对已返回名单的显示判定，不改变可参赛结论
## （是否可开战只看槽位数量），所以它落在这个记录上而不是共享 DTO 上。

var spirit_id: int
var level: int
var skin: int
var eligibility_code: int
var occupied: bool


func _init(
		p_spirit_id: int = 0,
		p_level: int = 0,
		p_skin: int = 0,
		p_eligibility_code: int = 0,
		p_occupied: bool = false) -> void:
	spirit_id = p_spirit_id
	level = p_level
	skin = p_skin
	eligibility_code = p_eligibility_code
	occupied = p_occupied


static func absent() -> RocoEdgeMemoryChallengeSlot:
	return RocoEdgeMemoryChallengeSlot.new()


static func from_info(spirit: RefCounted) -> RocoEdgeMemoryChallengeSlot:
	return RocoEdgeMemoryChallengeSlot.new(
		int(spirit.spirit_id),
		int(spirit.level),
		int(spirit.skin),
		int(spirit.eligibility_code),
		true)


## 服务端已经给了结论（非 0）优先；否则才看同队重复。两者都没有时是空串。
func tip(repeated: bool) -> String:
	if eligibility_code != RocoEdgeMemoryChallengeRules.READY:
		return RocoEdgeMemoryChallengeRules.eligibility_tip(eligibility_code)
	if repeated:
		return RocoEdgeMemoryChallengeRules.WORDS_SPIRIT_REPEAT
	return ""


func shows_cross(repeated: bool) -> bool:
	return occupied and (eligibility_code != RocoEdgeMemoryChallengeRules.READY or repeated)
