extends RefCounted
class_name RocoEdgeGuardianPetSceneBindings


## The 守护兽 scene, projected into one record. Every node comes from
## `OfficialGuardianPet.tscn`; this module collects references at the authored paths and joins
## nothing. The window is the plugin's `ResMainUI` symbol, projected by
## `Tools/generate_official_guardian_pet.py`.
const ROOT := "Window/ResMainUI"

## The follow checkbox. It is not a button: the client's one window-wide `CLICK` listener reads
## `event.target.name`, which is why the generator keeps this clip's root interactive and the
## presenter joins `gui_input` instead of `pressed`. The frames are `CtlCheckBox`'s pair --
## 1 未选中, 2 选中.
const FOLLOW := ROOT + "/mcChkFollow"
const FOLLOW_OFF := 1
const FOLLOW_ON := 2

## The character line and the five bonus fields. `GuardianPetStatusDto` carries no descriptor
## name, so `txtName` -- the one field the constructor clears -- stays empty here.
const NAME := ROOT + "/txtName"
const LEVEL := ROOT + "/txtLv"
const BONUS_ENERGY := ROOT + "/txtEnergyBonus"
const BONUS_ATTACK := ROOT + "/txtAttackBonus"
const BONUS_DEFENSE := ROOT + "/txtDefendBonus"
const BONUS_MAGIC_ATTACK := ROOT + "/txtMagicAttack"
const BONUS_MAGIC_DEFENSE := ROOT + "/txtMagicDefend"

## The five bonus readouts, one field per stat. The presenter writes each by name, so a
## reordered or reshaped clip cannot silently shuffle the numbers.
class Bonuses:
	var energy: Label
	var attack: Label
	var defense: Label
	var magic_attack: Label
	var magic_defense: Label

	func labels() -> Array[Label]:
		return [energy, attack, defense, magic_attack, magic_defense]

## The experience plate. `mcBar` is the client's 30-frame `CtlExpBar`;
## `CtlExpBar.setProgress` stops it on `uint(ratio * totalFrames)`, and this port clamps that to
## frame 1 because frame 0 is not a frame -- `0%` and the constructor's empty bar are the same
## picture.
const PROGRESS := ROOT + "/mcProgressBar"
const BAR := PROGRESS + "/mcBar"
const VALUE := PROGRESS + "/txtValue"
const BAR_FRAMES := 30
const BAR_EMPTY := 1

## The daily gift plate. Frame 1 holds the claim button and frame 2 the 已领取 stamp; the client's
## `dailyGiftGot` setter is the only thing that moves it, and it only ever moves it to 2.
const GIFT := ROOT + "/getState"
const GIFT_READY := 1
const GIFT_CLAIMED := 2
const GIFT_BUTTON := GIFT + "/Frame1/btnOpenGetGift"

## The 喂养 button on the status plate. It opens the multi-feed dialog while the bar has room and
## the level-up prompt once the bar is full, which is the client's own branch in `btnOneKey`.
const FEED_BUTTON := ROOT + "/mcStatus/btnOneKey"

## The two dialogs `btnOneKey` opens. Both are authored hidden and own the pointer while they are up.
const ONEKEY := ROOT + "/onekey"
const ONEKEY_COUNT := ONEKEY + "/txtCount"
const ONEKEY_INPUT := ONEKEY + "/inputCount"
const ONEKEY_CONFIRM := ONEKEY + "/btnConfirm"
const ONEKEY_CANCEL := ONEKEY + "/btnClosePop"
const LEVELUP := ROOT + "/levelupConfirm"
const LEVELUP_COST := LEVELUP + "/txtCost"
const LEVELUP_CONFIRM := LEVELUP + "/btnConfirmLevelup"
const LEVELUP_CANCEL := LEVELUP + "/btnCloseConfirm"

## The 属性加成 hover plate and the appearance chooser's click target. Neither is a button: the
## client's one window-wide `CLICK` listener reads `event.target.name`.
const PROP_TIPS := ROOT + "/mcPropTips"
const LEVEL_TREE := ROOT + "/mcLvTree"

## The guardian's standing art. The generator replaced the archive's placeholder `c117` with the
## H5 download, so the slot is a remote image like the skin previews.
const AVATAR := ROOT + "/c120/c118/c117"

## The appearance chooser is authored by the guardian generator because scripts never build nodes.
## Its grid is fixed: the archive's chooser lives in a second SWF and the static catalogue's skin
## list is small, so eight slots cover it and the presenter hides any it does not fill.
const APPEARANCE := "Window/Appearance"
const APPEARANCE_PANEL := APPEARANCE + "/Panel"
const APPEARANCE_CLOSE := APPEARANCE_PANEL + "/Close"
const SKIN_CARD_COUNT := 8

var close: BaseButton
var follow: Control
var pet_name: Label
var level: Label
var bonus: Bonuses
var bar: Control
var value: Label
var gift: Control
var gift_button: BaseButton
var feed_button: BaseButton
var onekey: Control
var onekey_count: Label
var onekey_input: LineEdit
var onekey_confirm: BaseButton
var onekey_cancel: BaseButton
var levelup: Control
var levelup_cost: Label
var levelup_confirm: BaseButton
var levelup_cancel: BaseButton
var prop_tips: Control
var level_tree: Control
var avatar: RocoEdgeOfficialRemoteImage
var appearance: Control
var appearance_close: BaseButton
var skin_cards: Array[Control] = []
var skin_previews: Array[RocoEdgeOfficialRemoteImage] = []
var skin_names: Array[Label] = []
var skin_states: Array[Label] = []
var skin_buttons: Array[BaseButton] = []

var _root: Control


static func bind(root: Control) -> RocoEdgeGuardianPetSceneBindings:
	var view := RocoEdgeGuardianPetSceneBindings.new()
	view._root = root
	view.close = root.get_node_or_null(ROOT + "/btnClose") as BaseButton
	view.follow = root.get_node_or_null(FOLLOW) as Control
	view.pet_name = root.get_node_or_null(NAME) as Label
	view.level = root.get_node_or_null(LEVEL) as Label
	view.bonus = Bonuses.new()
	view.bonus.energy = root.get_node_or_null(BONUS_ENERGY) as Label
	view.bonus.attack = root.get_node_or_null(BONUS_ATTACK) as Label
	view.bonus.defense = root.get_node_or_null(BONUS_DEFENSE) as Label
	view.bonus.magic_attack = root.get_node_or_null(BONUS_MAGIC_ATTACK) as Label
	view.bonus.magic_defense = root.get_node_or_null(BONUS_MAGIC_DEFENSE) as Label
	view.bar = root.get_node_or_null(BAR) as Control
	view.value = root.get_node_or_null(VALUE) as Label
	view.gift = root.get_node_or_null(GIFT) as Control
	view.gift_button = root.get_node_or_null(GIFT_BUTTON) as BaseButton
	view.feed_button = root.get_node_or_null(FEED_BUTTON) as BaseButton
	view.onekey = root.get_node_or_null(ONEKEY) as Control
	view.onekey_count = root.get_node_or_null(ONEKEY_COUNT) as Label
	view.onekey_input = root.get_node_or_null(ONEKEY_INPUT) as LineEdit
	view.onekey_confirm = root.get_node_or_null(ONEKEY_CONFIRM) as BaseButton
	view.onekey_cancel = root.get_node_or_null(ONEKEY_CANCEL) as BaseButton
	view.levelup = root.get_node_or_null(LEVELUP) as Control
	view.levelup_cost = root.get_node_or_null(LEVELUP_COST) as Label
	view.levelup_confirm = root.get_node_or_null(LEVELUP_CONFIRM) as BaseButton
	view.levelup_cancel = root.get_node_or_null(LEVELUP_CANCEL) as BaseButton
	view.prop_tips = root.get_node_or_null(PROP_TIPS) as Control
	view.level_tree = root.get_node_or_null(LEVEL_TREE) as Control
	view.avatar = root.get_node_or_null(AVATAR) as RocoEdgeOfficialRemoteImage
	view.appearance = root.get_node_or_null(APPEARANCE) as Control
	view.appearance_close = root.get_node_or_null(APPEARANCE_CLOSE) as BaseButton
	for index in range(SKIN_CARD_COUNT):
		var card_path := "%s/Skin%d" % [APPEARANCE_PANEL, index]
		view.skin_cards.append(root.get_node_or_null(card_path) as Control)
		view.skin_previews.append(
			root.get_node_or_null(card_path + "/Preview") as RocoEdgeOfficialRemoteImage)
		view.skin_names.append(root.get_node_or_null(card_path + "/Name") as Label)
		view.skin_states.append(root.get_node_or_null(card_path + "/State") as Label)
		view.skin_buttons.append(root.get_node_or_null(card_path + "/Action") as BaseButton)
	return view


func show_frame(plate: Control, frame: int) -> void:
	RocoEdgeOfficialNodes.show_frame(_root, plate, frame)
