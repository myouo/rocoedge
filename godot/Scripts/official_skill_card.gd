extends RocoEdgeOfficialTextureButton
class_name RocoEdgeOfficialSkillCard

const NAME_RIGHT_DEFAULT := 237.0
const NAME_RIGHT_WITH_BADGE := 208.0
const DIMMED_MODULATE := Color(0.86, 0.90, 0.96, 0.68)
const ORDER_BADGE_NORMAL_COLOR := Color(1.0, 1.0, 1.0, 1.0)
const ORDER_BADGE_NORMAL_OUTLINE := Color(0.05, 0.16, 0.44, 1.0)
const ORDER_BADGE_LOCKED_COLOR := Color(0.45, 0.14, 0.0, 1.0)
const ORDER_BADGE_LOCKED_OUTLINE := Color(1.0, 0.96, 0.82, 1.0)

func _ready() -> void:
	super._ready()
	hit_uses_full_rect = true
	press_scale = 1.0
	dim_when_disabled = false
	set_chosen(false)
	set_order_badge(0)
	set_dimmed(false)

## Returns the title the card actually shows, so a companion tooltip reads the
## same fallback instead of formatting a second, subtly different label.
func show_skill(skill_id: int, pp: int, definition: RocoEdgeCatalogSkill) -> String:
	$ButtonContent/Name.text = definition.name if definition.found else "技能资料未就绪（%d）" % skill_id
	$ButtonContent/Speed.text = RocoEdgeBagSkillCards.integer_stat(definition.has_speed, definition.speed)
	$ButtonContent/Power.text = definition.power_label()
	var maximum := definition.pp_max
	$ButtonContent/PpText.text = "%d/%d" % [pp, maximum] if maximum > 0 else "%d/—" % pp
	$ButtonContent/Pp.value = clampf(float(pp) / maxf(1,maximum),0,1)
	var kind := definition.damage_type
	var frames: Array[Texture2D] = []
	frames.assign($ButtonContent/Damage.get_meta("state_frames"))
	$ButtonContent/Damage.visible = kind in [1,2]
	if kind in [1,2]: $ButtonContent/Damage.texture = frames[kind-1]
	var element := definition.element_id
	var texture: Texture2D = RocoEdgeOfficialCatalog.element_icon(element)
	$ButtonContent/Element.texture = texture
	if texture != null:
		$ButtonContent/Element.size = texture.get_size()
		$ButtonContent/Element.position = Vector2(39,42) - texture.get_size()/2
	return $ButtonContent/Name.text

func set_chosen(value: bool, golden_frame: bool = false) -> void:
	var use_gold := value and golden_frame
	$ButtonContent/GoldSelected.visible = use_gold
	$ButtonContent/Selected.visible = value and not use_gold
	$ButtonContent/Normal.visible = not (value and not use_gold)

func set_order_badge(slot_number: int, locked: bool = false) -> void:
	var badge := $ButtonContent/OrderBadge as Control
	var name_label := $ButtonContent/Name as Label
	var active := slot_number > 0
	badge.visible = active
	name_label.offset_right = NAME_RIGHT_WITH_BADGE if active else NAME_RIGHT_DEFAULT
	if not active:
		return
	var plate := $ButtonContent/OrderBadge/Plate as TextureRect
	var number := $ButtonContent/OrderBadge/Number as Label
	var frames: Array[Texture2D] = []
	frames.assign(plate.get_meta("state_frames"))
	var frame_index := 1 if locked else 0
	if frame_index < frames.size():
		plate.texture = frames[frame_index]
	number.text = str(slot_number)
	number.add_theme_color_override(
		"font_color",
		ORDER_BADGE_LOCKED_COLOR if locked else ORDER_BADGE_NORMAL_COLOR,
	)
	number.add_theme_color_override(
		"font_outline_color",
		ORDER_BADGE_LOCKED_OUTLINE if locked else ORDER_BADGE_NORMAL_OUTLINE,
	)

func set_dimmed(value: bool) -> void:
	modulate = DIMMED_MODULATE if value else Color.WHITE
