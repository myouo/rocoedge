extends Control
class_name RocoEdgeOfficialStorageExchangePicker

signal confirmed(pet: RocoEdgeSpirit)
signal canceled

## One authored card and the spirit currently parked on it. The scene owns the nodes; this
## record only binds them together once so the picker never indexes a raw dictionary.
class Card extends RefCounted:
	var button: RocoEdgeOfficialTextureButton
	var border: TextureRect
	var portrait: RocoEdgeOfficialRemoteImage
	var name: Label
	var detail: Label
	var hp: TextureProgressBar
	var frames: Array[Texture2D] = []
	var pet: RocoEdgeSpirit = null

	func _init(
		card_button: RocoEdgeOfficialTextureButton,
		card_border: TextureRect,
		card_portrait: RocoEdgeOfficialRemoteImage,
		card_name: Label,
		card_detail: Label,
		card_hp: TextureProgressBar,
		card_frames: Array[Texture2D]
	) -> void:
		button = card_button
		border = card_border
		portrait = card_portrait
		name = card_name
		detail = card_detail
		hp = card_hp
		frames = card_frames

	static func from_button(source_button: RocoEdgeOfficialTextureButton) -> Card:
		var content := source_button.get_node("ButtonContent")
		var border := content.get_node("Border") as TextureRect
		var frames: Array[Texture2D] = []
		# dynamic: the scene authors the card's three frame drawings as metadata.
		frames.assign(border.get_meta("state_frames"))
		return Card.new(
			source_button,
			border,
			content.get_node("PortraitClip/Portrait") as RocoEdgeOfficialRemoteImage,
			content.get_node("Name") as Label,
			content.get_node("LevelHp") as Label,
			content.get_node("Hp") as TextureProgressBar,
			frames
		)

var _host: Variant = null
var _catalog: RocoEdgeOfficialCatalog
var _cards: Array[Card] = []
var _chosen: RocoEdgeSpirit
var _submitting := false

func _ready() -> void:
	$Close.pressed.connect(_cancel)
	$Confirm.pressed.connect(_confirm)
	for index in range(6):
		var button := get_node("Card%d" % index) as RocoEdgeOfficialTextureButton
		button.hit_uses_full_rect = true
		button.press_scale = 1.0
		button.dim_when_disabled = false
		button.pressed.connect(_select.bind(index))
		button.mouse_entered.connect(_hover.bind(index, true))
		button.mouse_exited.connect(_hover.bind(index, false))
		_cards.append(Card.from_button(button))
	close()

func bind(host: Variant, catalog: RocoEdgeOfficialCatalog) -> void:
	_host = host
	_catalog = catalog
	for card: Card in _cards: card.portrait.bind(host)

func _exit_tree() -> void:
	bind(null, _catalog)

func open(candidates: Array[RocoEdgeSpirit]) -> bool:
	close()
	for pet: RocoEdgeSpirit in candidates:
		var slot := int(pet.bag_index()) - 1
		if slot < 0 or slot >= 6: continue
		var card: Card = _cards[slot]
		card.pet = pet
		RocoEdgeOfficialTextureButton.set_disabled_state(card.button, false)
		card.name.text = _catalog.pet_name(pet.id())
		card.detail.text = "Lv.%d  %d/%d" % [pet.level(), pet.hp(), pet.max_hp()]
		card.hp.value = clampf(float(pet.hp()) / maxf(1, float(pet.max_hp())), 0, 1)
		card.portrait.load_key(RocoEdgeResourceKey.spirit_icon(pet.skin_id() if pet.skin_id() > 0 else pet.id()))
	for index in range(6):
		if _cards[index].pet != null:
			_select(index)
			break
	# The host appends this picker to the canvas after the exchange modal, which is
	# where the authored order of Scenes/OfficialStorage.tscn already puts it.
	visible = _chosen != null
	if visible:
		$Confirm.grab_focus()
	return visible

func close() -> void:
	visible = false
	_chosen = null
	_submitting = false
	for card: Card in _cards:
		card.pet = null
		RocoEdgeOfficialTextureButton.set_disabled_state(card.button, true)
		card.name.text = ""
		card.detail.text = ""
		card.hp.value = 0
		card.portrait.show_local(null)
		_set_frame(card, 0)
	RocoEdgeOfficialTextureButton.set_disabled_state($Confirm, true)

func _set_frame(card: Card, index: int) -> void:
	card.border.texture = card.frames[index]

func _select(index: int) -> void:
	if _submitting or index < 0 or index >= _cards.size() or _cards[index].pet == null: return
	_chosen = _cards[index].pet
	for card: Card in _cards: _set_frame(card, 2 if card.pet == _chosen else 0)
	RocoEdgeOfficialTextureButton.set_disabled_state($Confirm, false)

func _hover(index: int, entered: bool) -> void:
	var card: Card = _cards[index]
	if _submitting or card.pet == null or card.pet == _chosen: return
	_set_frame(card, 1 if entered else 0)

func _confirm() -> void:
	if not visible or _submitting or _chosen == null: return
	_submitting = true
	RocoEdgeOfficialTextureButton.set_disabled_state($Confirm, true)
	for card: Card in _cards: RocoEdgeOfficialTextureButton.set_disabled_state(card.button, true)
	confirmed.emit(_chosen)

func _cancel() -> void:
	if not visible: return
	close()
	canceled.emit()
