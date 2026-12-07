extends RefCounted
class_name RocoEdgeGuardianPetPresenter


## The 守护兽 drawing layer: the client's `initUI`, the null-data half of its `data` setter, and
## the reply picture. It reads no host, sends nothing and keeps no state; the window hands it the
## status snapshot `RocoEdgeRuntimeHost.guardian_pet_status_snapshot()` answers with.

var _view: RocoEdgeGuardianPetSceneBindings


func _init(view: RocoEdgeGuardianPetSceneBindings) -> void:
	_view = view


## What the window shows between opening and the first reply.
##
## The client's `open()` asks for the status and *then* sets `data = null`, whose setter clears the
## level and the five bonuses and unchecks the follow box; the constructor had already cleared the
## name and the progress text. This runs that whole picture, plus the progress bar's own empty
## frame -- the null branch leaves the bar where the last reply put it, which would be a stale
## number under cleared labels.
##
## The gift plate is the one field deliberately not reset. The client's null branch sets its
## `dailyGiftGot` flag without moving the plate, so a reopen after a claim keeps showing 已领取
## until the fresh reply confirms it. Flipping it back to 领取 here would offer a claim that the
## server answers with a refusal.
func reset() -> void:
	_view.pet_name.text = ""
	_view.level.text = ""
	_view.value.text = ""
	for label: Label in _view.bonus.labels():
		label.text = ""
	_view.onekey.visible = false
	_view.levelup.visible = false
	_view.onekey_count.text = ""
	_view.levelup_cost.text = ""
	_view.appearance.visible = false
	if _view.avatar != null:
		_view.avatar.show_local(null)
	_view.show_frame(_view.follow, RocoEdgeGuardianPetSceneBindings.FOLLOW_OFF)
	_view.show_frame(_view.bar, RocoEdgeGuardianPetSceneBindings.BAR_EMPTY)


## The client's `processData` and the `DATA_SRC_QUERY` half of `data`, minus what the host does
## not answer: there is no descriptor name and no highest-level flag in `GuardianPetStatusDto`, so
## the name field stays as `reset` left it and the bar always draws the current/next ratio rather
## than the client's full bar at the level cap.
func render(status: RefCounted) -> void:
	if status == null:
		return
	_view.level.text = "Lv%d" % status.level()
	_view.value.text = "%d/%d" % [status.current_experience(), status.next_level_experience()]
	_view.show_frame(_view.bar, _bar_frame(
		int(status.current_experience()), int(status.next_level_experience())))
	_view.bonus.energy.text = "+%d" % status.energy()
	_view.bonus.attack.text = "+%d" % status.attack()
	_view.bonus.defense.text = "+%d" % status.defense()
	_view.bonus.magic_attack.text = "+%d" % status.magic_attack()
	_view.bonus.magic_defense.text = "+%d" % status.magic_defense()
	_view.show_frame(_view.follow, RocoEdgeGuardianPetSceneBindings.FOLLOW_ON
		if status.following() else RocoEdgeGuardianPetSceneBindings.FOLLOW_OFF)
	_view.show_frame(_view.gift, RocoEdgeGuardianPetSceneBindings.GIFT_CLAIMED
		if status.daily_gift_claimed() else RocoEdgeGuardianPetSceneBindings.GIFT_READY)
	_view.onekey_count.text = "（当前拥有灵兽丹：%d）" % status.panacea_count()
	_view.levelup_cost.text = "经验已满，确认升级守护兽吗？"
	if _view.avatar != null:
		_view.avatar.load_guardian_pet_main(status.guardian_pet_id(), status.level())


## The appearance grid. The scene authors one card per slot and this fills the ones the reply's
## skin list covers, hiding the rest; a card's art is the H5 preview, so it is keyed rather than
## archived. Equip state is the label's whole branch: a card that is already worn offers the
## unequip command, the way the client's own chooser does.
func render_skins(skins: Array) -> void:  # dynamic: the skin records come from the host seam
	for index in range(_view.skin_cards.size()):
		var card := _view.skin_cards[index]
		if index >= skins.size():
			card.visible = false
			if _view.skin_previews[index] != null:
				_view.skin_previews[index].show_local(null)
			continue
		card.visible = true
		var skin: RefCounted = skins[index]
		_view.skin_names[index].text = str(skin.name())
		if bool(skin.equipped()):
			_view.skin_states[index].text = "已装备 · 点击卸下"
		elif int(skin.required_vip_level()) > 0:
			_view.skin_states[index].text = "需要 VIP%d" % int(skin.required_vip_level())
		else:
			_view.skin_states[index].text = "点击使用"
		if _view.skin_previews[index] != null:
			_view.skin_previews[index].load_guardian_pet_preview(
				int(skin.id()), int(skin.preview_level()))


## `CtlExpBar.setProgress` in frames: `uint(ratio * totalFrames)`, with the zero ratio the
## constructor draws as frame 1. A total of zero is the client's own zero-progress branch.
func _bar_frame(current: int, total: int) -> int:
	if total <= 0:
		return RocoEdgeGuardianPetSceneBindings.BAR_EMPTY
	var ratio := float(current) / float(total)
	return clampi(floori(ratio * RocoEdgeGuardianPetSceneBindings.BAR_FRAMES),
		RocoEdgeGuardianPetSceneBindings.BAR_EMPTY, RocoEdgeGuardianPetSceneBindings.BAR_FRAMES)
