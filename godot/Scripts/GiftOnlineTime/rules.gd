extends RefCounted
class_name RocoEdgeGiftOnlineTimeRules


## 在线时长礼包里不依赖场景节点的规则：本地时钟的字面量、时长格式化和领奖动画的档位。

## The alert's title. The client has none: what it opens here is the shell's reward panel, whose box
## carries only the list.
const TITLE := "在线时长礼包"

const TIME_PREFIX := "今天已累计在线时长："

## How often the local clock asks the server to correct it. The client's own `time % 300 == 0`.
const RECHECK_SECONDS := 300

## The nine `playMc` frames that are tier animations, which `xml.index + 1` indexes and Flash clamps
## to: an index past the end lands on the last of them rather than off the plate.
const PLAY_TIERS := 9


## `ActivityAPI.timeFormat(...).timeStr`, and its omission rule is the whole of it: 天 is dropped
## when it is zero, 时 is dropped when 天 and 时 are both zero, 分 is dropped only when 时 was dropped
## and 分 is zero, and 秒 is always written. So the same zero reads `0秒` here and `0时0分0秒` in the
## authored string, which is why `_render` only calls this once a reply has landed.
static func format_duration(seconds: int) -> String:
	var days := seconds / 86400
	var hours := seconds % 86400 / 3600
	var minutes := seconds % 3600 / 60
	var day_text := "" if days <= 0 else "%d天" % days
	var hour_text := "" if days <= 0 and hours <= 0 else "%d时" % hours
	var minute_text := "" if hour_text == "" and minutes <= 0 else "%d分" % minutes
	return day_text + hour_text + minute_text + "%d秒" % (seconds % 60)


## Which of `playMc`'s nine tier animations the receipt names, or 0 for one that names none. It is
## the client's `int(xml.index) + 1` clamped into the plate, which is what Flash's own `gotoAndStop`
## does with an index past the end. `index` is read off the receipt and never off the slot: the click
## is what asked, the reply is what answers.
static func tier_stop(claim: RefCounted) -> int:
	if claim == null or not claim.has_reward_index():
		return 0
	return clampi(int(claim.reward_index()) + 1, 1, PLAY_TIERS)
