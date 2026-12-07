extends RocoEdgeOfficialTextureButton
class_name RocoEdgeOfficialSkillCard

func _ready() -> void:
	super._ready()
	hit_uses_full_rect = true
	press_scale = 1.0
	dim_when_disabled = false
	set_chosen(false)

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

func set_chosen(value: bool) -> void:
	$ButtonContent/Normal.visible = not value
	$ButtonContent/Selected.visible = value
