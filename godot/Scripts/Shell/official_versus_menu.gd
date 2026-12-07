extends Control
class_name RocoEdgeOfficialVersusMenu

signal ladder_requested
signal series_requested
signal free_pvp_requested
signal memory_challenge_requested
signal back_requested

func _ready() -> void:
	$Card1.pressed.connect(func() -> void: ladder_requested.emit())
	$Card2.pressed.connect(func() -> void: series_requested.emit())
	$Card3.pressed.connect(func() -> void: free_pvp_requested.emit())
	$Card4.pressed.connect(func() -> void: memory_challenge_requested.emit())
	$Back.pressed.connect(func() -> void: back_requested.emit())

## 回忆挑战赛不在活动目录里也能查询（`0x0B066D` 在活动缺省时仍返回），所以入口只看在线与
## 角色就绪；未登录/未就绪时卡片置灰并把原因交给 tooltip，而不是静默不可点。
func set_memory_available(available: bool, reason: String) -> void:
	var card := $Card4 as RocoEdgeOfficialTextureButton
	RocoEdgeOfficialTextureButton.set_disabled_state(card, not available)
	card.tooltip_text = reason
