extends RefCounted
class_name RocoEdgeMemoryChallengeRules

## 回忆挑战赛里不依赖场景节点的规则：官方文案、槽位的 `canfight` 表、禁赛名单与计数格式。
##
## 文案逐条取自活动 `Config.as` 与 `SpiritItem.as`，不是这一版另写的说法；`canfight` 的六个
## 取值就是官方 `if/else` 的六条分支，服务端给不认识的值时按「不可上阵」处理而不是当作正常。

## 活动配置在运行时不经过端口：归档副本已连同来源与摘要锁进仓库，由生成器投影成表。
const CONDITIONS := preload("res://Scripts/MemoryChallenge/conditions.gd")

const TITLE := "回忆挑战赛"

## `Config.WORDS_*`，键是服务端的 `canfight`。
const CANFIGHT_TEXT := {
	1: "重伤宠物不能上阵！",
	2: "仅可携带编号为1~1700的宠物参赛。",
	3: "禁用的宠物不能上阵！",
	4: "宠物携带禁用的技能不能上阵！",
	5: "需要6只100宠物方可参与！",
}
## 窗口外四周的端口暗底权重。窗口自己的 `panel_0/c1` 已经是 60% 黑；四个浮层（禁赛、规则、
## 商店、匹配）也各自带一整片 60% 黑，官方客户端在 960×560 上等于整屏再压暗一层。端口的
## 边缘环因此跟着当前最上层浮层切换权重，两层 60% 叠起来是 `1 - 0.4² = 0.84`。
const DIM_WEIGHT := 0.6
const DIM_MODAL_WEIGHT := 0.84

const READY := 0
const WORDS_SPIRIT_REPEAT := "相同的宠物不能一起上阵！"
const WORDS_NONE := "无"
const WORDS_START_SHORT := "上阵宠物数量不足，需要携带6只宠物"

## 作者值：`MatchingPopUp.show` 把 `txtTime_0` 写成 `MATCHING_TIME`，它不递减；
## `txtTime_1` 从 0 每秒 +1。计时器的重复次数是 999。
const MATCHING_LIMIT := 30
const MATCH_TIMER_CAP := 999

## 兑换商店的 CGI 当前 404，没有成功回包可建模，只有它保持禁用。tooltip 是这一侧的说明，
## 不是官方文案。
const SHOP_TIP := "兑换商店暂未开放"

## `UIMain.as` 的 `btnLink` 打开官方问卷；地址是客户端里写死的，不由活动配置给出。
const SURVEY_URL := "https://wj.qq.com/s2/26082004/dxdj/"

## `UserInfoPanel.as` 的恢复分支：非 VIP 的第 2 帧只有图，tooltip 是官方字符串；成功提示与
## `T_RECOVERY_SPIRIT` 的回包文案一致。提交失败是这一侧的说明。
const RECOVERY_NON_VIP_TIP := "非VIP玩家无法一键恢复所有宠物的HP和PP"
const RECOVERY_DONE := "成功恢复所有宠物的HP和PP"
const RECOVERY_BUSY_TIP := "一键恢复请求未能提交，请稍后重试。"

## 六个槽位是 `CtlList02(res.list, 6)` 的固定数量。
const SLOT_COUNT := 6

## 一条没有官方名字的禁赛名单项。查不到静态资料时显示 id，不猜名字。
static func unnamed(id: int) -> String:
	return "#%d" % id


static func eligibility_tip(code: int) -> String:
	return String(CANFIGHT_TEXT.get(code, "该宠物不能上阵！"))


static func ready(code: int) -> bool:
	return code == READY


## `resp.winTimes + "/" + resp.times`。
static func win_count(win_times: int, times: int) -> String:
	return "%d/%d" % [win_times, times]


## 空列表是「无」，否则顿号分隔并以换行收尾 —— 与 `processFunc` 的两段拼接一致。
static func ban_list(names: PackedStringArray) -> String:
	if names.is_empty():
		return WORDS_NONE
	return "、".join(names) + "\n"


## 官方 `UserInfoPanel.processFunc`：按活动配置自身的顺序，把 `buffList` 命中的条目拼成
## `Name:Des`（每条以换行结尾）。`buffList` 是服务端对「这局真的生效了哪些羁绊」的认证，
## 所以有回复就展示真实名称与效果；配置里查不到的编号不能安静吞掉，单独列出并告警，
## 不编造效果、也不拿占位说明掩盖已生效的羁绊。
static func fetters_text(buff_ids: Array[int]) -> String:
	var wanted: Dictionary[int, bool] = {}
	for id: int in buff_ids:
		wanted[id] = true
	var known: Dictionary[int, bool] = {}
	var text := ""
	for entry in CONDITIONS.entries():
		if not wanted.has(entry.id):
			continue
		known[entry.id] = true
		text += "%s:%s\n" % [entry.name, entry.description]
	for id: int in buff_ids:
		if known.has(id):
			continue
		push_warning("回忆挑战赛：服务端返回的羁绊 #%d 不在活动配置里" % id)
		text += "#%d：活动配置未收录这条羁绊的说明。\n" % id
	return text
