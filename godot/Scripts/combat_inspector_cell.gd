extends Panel
class_name RocoEdgeCombatInspectorCell

enum Hover { NONE, PET, SKILL, EQUIPMENT, BLOODLINE, INTIMACY, ABILITY, STATE, MARK }
enum CellLayout { TWO_COLUMN, SINGLE_COLUMN }
signal tooltip_requested(title: String, description: String, anchor: Rect2)
signal tooltip_hidden

const STATE_ICONS = RocoEdgeCombatInspectorContent.STATE_ICONS
# Official skill names run from two to ten characters. The theme carries the
# comfortable four-character size; longer names step down to fit the row rather
# than truncating, and only past this floor does the label fall back to ellipsis.
const SKILL_NAME_MIN_SIZE := 22
# The theme's approved PP size leaves room for a two-digit ratio in the 70px
# value column. PP maxima are a wire u8, so the fit floor also accommodates a
# three-digit ratio instead of spilling it out of the cell.
const SKILL_PP_MIN_SIZE := 18
const PP_BAR_CORNER_RADIUS := 8.0

var _pet: RocoEdgeCombatInspectorPet
# Replay paints the stage's committed simulated-click PP on its own active pet
# before the next recorded snapshot exists. This display state never mutates the
# typed snapshot; the stage republishes it on every presentation and clears it
# when replay retires.
var _pp_overrides: Dictionary[int, int] = {}
var _painted := false
var _active := false
var _fainted := false
var _skill_pp_bar := false
var _cell_layout := CellLayout.SINGLE_COLUMN
var _marks_marker: Control
var _layout_generation := 0
var _hover_kind := Hover.NONE
var _hover_index := 0
var _hover_control: Control
## Touch chrome opens the tapped region on press; desktop stays hover-only.
var _touch_details := false
var _skill_panels: Array[Panel] = []
var _skill_name_labels: Array[Label] = []
var _skill_pp_labels: Array[Label] = []
var _skill_pp_bars: Array[ColorRect] = []
var _equipment_icons: Array[RocoEdgeOfficialRemoteImage] = []
var _cached_skill_names: Array[String] = ["", "", "", ""]
var _cached_skill_pps: Array[String] = ["", "", "", ""]
var _cached_skill_exhausted: Array[int] = [-1, -1, -1, -1]
var _cached_skill_layout_gen := -1
@onready var _portrait: RocoEdgeOfficialRemoteImage = $Content/Portrait/Icon
@onready var _bloodline: RocoEdgeOfficialRemoteImage = $Content/Portrait/Bloodline/Icon
@onready var _cell_material: ShaderMaterial = material as ShaderMaterial
@onready var _bloodline_material: ShaderMaterial = _bloodline.material as ShaderMaterial


func _ready() -> void:
	_bind_state_material(self)
	_bind_hover($Content/Portrait, Hover.PET, 0)
	_bind_hover($Content/Portrait/Bloodline, Hover.BLOODLINE, 0)
	_bind_hover($Content/Portrait/BloodlineHover, Hover.BLOODLINE, 0)
	_bind_hover($Content/Name, Hover.INTIMACY, 0)
	_bind_hover($Content/State, Hover.STATE, 0)
	for index in range($Content/Buffs/Ability.get_child_count()):
		_bind_hover($Content/Buffs/Ability.get_child(index), Hover.ABILITY, index)
		($Content/Buffs/Ability.get_child(index).get_node("Icon") as TextureRect).texture = RocoEdgeCombatInspectorContent.ARTWORK.ABILITY_ICONS[index]
	for index in range(3):
		var eq := get_node("Content/Equipment%d" % index) as Control
		_bind_hover(eq, Hover.EQUIPMENT, index)
		_equipment_icons.append(eq.get_node("Icon") as RocoEdgeOfficialRemoteImage)
	for index in range(4):
		var tile := get_node("Content/Skills/Skill%d" % index) as Panel
		_bind_hover(tile, Hover.SKILL, index)
		_skill_panels.append(tile)
		_skill_name_labels.append(tile.get_node("Name") as Label)
		_skill_pp_labels.append(tile.get_node("Pp") as Label)
		_skill_pp_bars.append(tile.get_node("PpBar") as ColorRect)
	for index in range($Content/Marks.get_child_count()):
		_bind_hover($Content/Marks.get_child(index), Hover.MARK, index)
	if _cell_layout != CellLayout.TWO_COLUMN: _apply_cell_layout()
	else: _apply_skill_bar_geometry()
	clear()


## Bind the scene-owned state material once. It preserves texture/font alpha
## and needs no offscreen card texture; nested authored mark pieces share it.
func _bind_state_material(node: Node) -> void:
	if node is CanvasItem:
		var item := node as CanvasItem
		if item.material == null: item.material = _cell_material
	for child: Node in node.get_children(): _bind_state_material(child)


func _bind_hover(control: Control, kind: Hover, index: int) -> void:
	control.mouse_entered.connect(_enter_hover.bind(control, kind, index))
	control.mouse_exited.connect(_leave_hover.bind(control))
	control.gui_input.connect(_touch_region.bind(control, kind, index))


## The host seam is duck-typed: fixtures provide only the members this view reads.
func bind(runtime_host: Variant) -> void:
	_painted = false
	_pp_overrides.clear()
	clear_interaction()
	_portrait.bind(runtime_host)
	_bloodline.bind(runtime_host)
	for index in range(3):
		(get_node("Content/Equipment%d/Icon" % index) as RocoEdgeOfficialRemoteImage).bind(runtime_host)


func apply_appearance(value: Theme) -> void:
	theme = value
	_invalidate_skill_cache()
	var style := "fainted" if _fainted else "active" if _active else "normal"
	add_theme_stylebox_override("panel",get_theme_stylebox(style,"InspectorCell"))
	if _pet != null: _show_name()


func cell_layout() -> CellLayout:
	return _cell_layout


func set_cell_layout(value: int) -> void:
	var target := CellLayout.SINGLE_COLUMN if value == CellLayout.SINGLE_COLUMN else CellLayout.TWO_COLUMN
	if _cell_layout == target: return
	_cell_layout = target
	clear_interaction()
	if is_node_ready(): _apply_cell_layout()


func _cell_layout_name() -> String:
	if _touch_details:
		return "SingleColumnMobile" if _cell_layout == CellLayout.SINGLE_COLUMN else "TwoColumnMobile"
	return "SingleColumn" if _cell_layout == CellLayout.SINGLE_COLUMN else "TwoColumn"


func _apply_cell_layout() -> void:
	_layout_generation += 1
	var generation := _layout_generation
	var single := _cell_layout == CellLayout.SINGLE_COLUMN
	var layout_root := get_node("CellLayouts/%s" % _cell_layout_name()) as Control
	var skills_marker := layout_root.get_node("Skills") as Control
	var skills := $Content/Skills as GridContainer
	var tile_size := skills_marker.get_meta("tile_size") as Vector2
	var name_rect := skills_marker.get_meta("name_rect") as Rect2
	var pp_rect := skills_marker.get_meta("pp_rect") as Rect2
	var v_align := VERTICAL_ALIGNMENT_CENTER if _touch_details else VERTICAL_ALIGNMENT_BOTTOM
	for index: int in range(4):
		var tile := skills.get_node("Skill%d" % index) as Control
		tile.custom_minimum_size = tile_size
		tile.size = tile_size
		var title := tile.get_node("Name") as Label
		title.position = name_rect.position
		title.size = name_rect.size
		title.vertical_alignment = v_align
		var pp := tile.get_node("Pp") as Label
		pp.position = pp_rect.position
		pp.size = pp_rect.size
		pp.vertical_alignment = v_align
		_fit_skill_name(title)
		_fit_skill_pp(pp)
	_apply_skill_bar_geometry()
	skills.columns = int(skills_marker.get_meta("columns"))
	skills.add_theme_constant_override("v_separation", int(skills_marker.get_meta("v_separation")))
	skills.position = skills_marker.position
	skills.size = skills_marker.size
	skills.queue_sort()
	var buffs_marker := layout_root.get_node("Buffs") as Control
	var buffs := $Content/Buffs as HBoxContainer
	var ability := $Content/Buffs/Ability as HFlowContainer
	var reverse_fill := bool(buffs_marker.get_meta("reverse_fill"))
	ability.reverse_fill = reverse_fill
	ability.size_flags_vertical = Control.SIZE_SHRINK_END if reverse_fill else Control.SIZE_SHRINK_BEGIN
	ability.add_theme_constant_override("h_separation", int(buffs_marker.get_meta("h_separation")))
	ability.add_theme_constant_override("v_separation", int(buffs_marker.get_meta("v_separation")))
	var item_size := buffs_marker.get_meta("item_size") as Vector2
	var icon_px := float(buffs_marker.get_meta("icon_size"))
	var icon_y := floorf((item_size.y - icon_px) * 0.5)
	var val_font := int(buffs_marker.get_meta("value_font_size"))
	for child: Node in ability.get_children():
		var item := child as Control
		item.custom_minimum_size = item_size
		item.size = item_size
		var icon := item.get_node("Icon") as Control
		icon.position = Vector2(0.0, icon_y)
		icon.size = Vector2(icon_px, icon_px)
		var value_label := item.get_node("Value") as Label
		value_label.position = Vector2(icon_px, 0.0)
		value_label.size = Vector2(item_size.x - icon_px, item_size.y)
		value_label.add_theme_font_size_override("font_size", val_font)
	buffs.position = buffs_marker.position
	buffs.size = buffs_marker.size
	ability.queue_sort()
	buffs.queue_sort()
	# The flow container's minimum height depends on its width. Defer the final
	# HBox size until after that sort so switching a populated single-column
	# cell back to two columns does not keep the taller minimum.
	call_deferred("_settle_buffs_size", buffs_marker.size, generation)
	var marks_marker := layout_root.get_node("Marks") as Control
	_marks_marker = marks_marker
	var marks := $Content/Marks as RocoEdgeCombatMarkStrip
	marks.set_icon_size(float(marks_marker.get_meta("icon_size")))
	marks.position = marks_marker.position
	marks.size = marks_marker.size
	marks.add_theme_constant_override("h_separation", int(marks_marker.get_meta("h_separation")))
	marks.add_theme_constant_override("v_separation", int(marks_marker.get_meta("v_separation")))
	if _pet != null: marks.show_marks(_pet.marks())
	_fit_mark_icon_size(marks)
	marks.queue_sort()
	($Content/BuffDivider as Control).visible = not single
	($Content/MarkDivider as Control).visible = not single
	($Content/SkillsBlock as Control).visible = single
	($Content/MarksBlock as Control).visible = single
	($Content/BuffsBlock as Control).visible = single
	if _pet != null:
		_show_skills()
	else:
		var normal_skill := _normal_skill_variation()
		for index: int in range(4):
			(skills.get_node("Skill%d" % index) as Panel).theme_type_variation = normal_skill
	_show_abilities()


func _settle_buffs_size(marker_size: Vector2, generation: int) -> void:
	if generation != _layout_generation: return
	var buffs := $Content/Buffs as Control
	buffs.size = marker_size


## The single-column mark block fits six 52px icons in three columns. Only the
## seventh and eighth marks need the authored dense size, so common rows keep
## the approved desktop artwork instead of being permanently shrunk for a
## capacity case that needs the full authored slot count.
func _fit_mark_icon_size(marks: RocoEdgeCombatMarkStrip) -> void:
	if _marks_marker == null: return
	var base := float(_marks_marker.get_meta("icon_size"))
	if not _marks_marker.has_meta("dense_at"):
		marks.set_icon_size(base)
		return
	var visible := 0
	for child: Node in marks.get_children():
		if (child as Control).visible: visible += 1
	var dense_at := int(_marks_marker.get_meta("dense_at"))
	var dense := float(_marks_marker.get_meta("dense_icon_size"))
	marks.set_icon_size(dense if visible >= dense_at else base)


func _normal_skill_variation() -> StringName:
	return &"InspectorCellSkillFlat" if _cell_layout == CellLayout.SINGLE_COLUMN else &"InspectorCellSkill"


func show_slot(slot: RocoEdgeCombatInspectorSlot) -> void:
	var pet := slot.pet() if slot != null else null
	if pet == null:
		clear()
		return
	var previous := _pet if _painted else null
	var active := slot.is_active()
	var fainted := pet.current_hp() == 0
	if not _painted or active != _active or fainted != _fainted:
		var style := "fainted" if fainted else ("active" if active else "normal")
		add_theme_stylebox_override("panel", get_theme_stylebox(style, "InspectorCell"))
		_cell_material.set_shader_parameter("grayscale", fainted)
	var fainted_changed := not _painted or fainted != _fainted
	_active = active
	_fainted = fainted
	_painted = true
	_pet = pet
	if fainted_changed:
		_update_ability_grayscale()
		_update_skill_pp_bar_grayscale()
	if previous != null and pet.same_content(previous): return
	if previous == null or previous.spirit_id() != pet.spirit_id():
		clear_interaction()
		previous = null
	# Compare typed facts natively; no serialized signatures or duplicate metadata.
	var identity := previous == null or not pet.same_section(previous, RocoEdgeCombatInspectorPet.IDENTITY)
	var health := previous == null or not pet.same_section(previous, RocoEdgeCombatInspectorPet.HEALTH)
	var skills := previous == null or not pet.same_section(previous, RocoEdgeCombatInspectorPet.SKILLS)
	var states := previous == null or not pet.same_section(previous, RocoEdgeCombatInspectorPet.STATES)
	var abilities := previous == null or not pet.same_section(previous, RocoEdgeCombatInspectorPet.ABILITIES)
	var bloodline := previous == null or not pet.same_section(previous, RocoEdgeCombatInspectorPet.BLOODLINE)
	var equipment := previous == null or not pet.same_section(previous, RocoEdgeCombatInspectorPet.EQUIPMENT)
	var marks := previous == null or not pet.same_section(previous, RocoEdgeCombatInspectorPet.MARKS)
	if identity: _show_identity()
	if health: _show_health()
	if skills: _show_skills()
	if states: _show_states()
	if abilities: _show_abilities()
	if bloodline: _show_bloodline()
	if equipment: _show_equipment()
	if marks:
		var strip := $Content/Marks as RocoEdgeCombatMarkStrip
		strip.show_marks(pet.marks())
		_fit_mark_icon_size(strip)
	if _hover_control != null:
		var changed := identity
		match _hover_kind:
			Hover.PET: changed = changed or health or skills or states or abilities
			Hover.SKILL: changed = changed or skills
			Hover.EQUIPMENT: changed = changed or equipment
			Hover.BLOODLINE: changed = changed or bloodline
			Hover.ABILITY: changed = changed or abilities
			Hover.STATE: changed = changed or states
			Hover.MARK: changed = changed or marks
		if changed: _emit_hover()


## Replay-only display state for the own active pet: the stage already committed
## these skill PP values for its simulated click, so the cell paints them until
## the next recorded snapshot replaces the source.
func show_replay_skill_pp(overrides: Dictionary[int, int]) -> void:
	if _same_pp(overrides, _pp_overrides): return
	var copy: Dictionary[int, int] = {}
	copy.assign(overrides)
	_pp_overrides = copy
	if _pet == null: return
	_show_skills()
	if _hover_control != null and (_hover_kind == Hover.SKILL or _hover_kind == Hover.PET):
		_emit_hover()


static func _same_pp(left: Dictionary[int, int], right: Dictionary[int, int]) -> bool:
	if left.size() != right.size(): return false
	for slot: int in left:
		if not right.has(slot) or right[slot] != left[slot]: return false
	return true


func _effective_pp_left(index: int, skill: RocoEdgeCombatInspectorSkill) -> int:
	if skill == null: return 0
	return _pp_overrides[index] if _pp_overrides.has(index) else skill.pp_left()


## Mirror the native PP totals over the overridden values. Any unknown maximum
## keeps the native absence instead of inventing a ratio.
func _pp_ratio(skills: Array[RocoEdgeCombatInspectorSkill]) -> float:
	if _pp_overrides.is_empty() or not _pet.has_pp_ratio(): return _pet.pp_ratio()
	var left := 0
	var maximum := 0
	for index in range(skills.size()):
		var skill := skills[index]
		if skill == null or skill.pp_max() <= 0: return _pet.pp_ratio()
		left += _effective_pp_left(index, skill)
		maximum += skill.pp_max()
	return float(left) / float(maximum) if maximum > 0 else _pet.pp_ratio()


## The pet tooltip carries the same total as the header. An empty string means
## the overrides do not change it, so the native summary stays authoritative.
func _pp_summary(skills: Array[RocoEdgeCombatInspectorSkill]) -> String:
	if _pp_overrides.is_empty(): return ""
	var left := 0
	var maximum := 0
	for index in range(skills.size()):
		var skill := skills[index]
		if skill == null or skill.pp_max() <= 0: return ""
		left += _effective_pp_left(index, skill)
		maximum += skill.pp_max()
	if maximum <= 0: return ""
	return "PP %d/%d · %.0f%%" % [left, maximum, float(left) * 100.0 / maximum]


func _show_identity() -> void:
	_show_name()
	_portrait.load_spirit_icon(_pet.portrait_id())


func _show_name() -> void:
	var name_text := "[%s]%s" % [_pet.intimacy_label(), _pet.display_name()] if not _pet.intimacy_label().is_empty() else _pet.display_name()
	var male := _pet.sex() == RocoEdgeCombatInspectorPet.MALE
	var sex_text := "♂" if male else "♀"
	var name_label := $Content/Name as RichTextLabel
	var font := name_label.get_theme_font("normal_font")
	var font_size := name_label.get_theme_font_size("normal_font_size")
	var budget := name_label.size.x - font.get_string_size(" " + sex_text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	# Shorten optional identity chrome before the pet name. Keep the gender on
	# the same shaped line even for long player-supplied names; hover stays full.
	if font.get_string_size(name_text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x > budget:
		name_text = _pet.display_name()
	if font.get_string_size(name_text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x > budget:
		while not name_text.is_empty() and font.get_string_size(name_text + "…", HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x > budget:
			name_text = name_text.left(name_text.length() - 1)
		name_text += "…"
	var sex_color := get_theme_color("font_color", "InspectorMale" if male else "InspectorFemale")
	name_label.text = "%s [color=#%s]%s[/color]" % [name_text.replace("[", "[lb]"), sex_color.to_html(false), sex_text]


func _show_health() -> void:
	$Content/Hp.value = float(_pet.current_hp()) / _pet.max_hp() * 100.0 if _pet.max_hp() > 0 else 0.0
	$Content/Hp.visible = _pet.max_hp() > 0
	$Content/HpText.text = "%d/%d · %.0f%%" % [_pet.current_hp(), _pet.max_hp(), $Content/Hp.value] if _pet.max_hp() > 0 else "%d/—" % _pet.current_hp()
	_update_bloodline_color()


func _update_bloodline_color() -> void:
	var bloodline := _pet.bloodline() if _pet != null else null
	_bloodline_material.set_shader_parameter("grayscale", _fainted or bloodline == null or bloodline.activation() != RocoEdgeCombatInspectorBloodline.ACTIVE)


func _show_bloodline() -> void:
	var bloodline := _pet.bloodline()
	$Content/Portrait/Bloodline.visible = bloodline != null
	$Content/Portrait/BloodlineHover.visible = bloodline != null
	if bloodline != null:
		_bloodline.load_bloodline_icon(bloodline.id())
	else:
		_bloodline.show_local(null)
	_update_bloodline_color()


func _show_equipment() -> void:
	for index in range(3):
		var icon := _equipment_icons[index]
		var equipment := _pet.equipment(index)
		icon.visible = equipment != null
		if equipment != null: icon.load_equipment_icon(equipment.id())
		else: icon.show_local(null)


func _invalidate_skill_cache() -> void:
	_cached_skill_layout_gen = -1
	for index in range(4):
		_cached_skill_names[index] = ""
		_cached_skill_pps[index] = ""
		_cached_skill_exhausted[index] = -1


func _show_skills() -> void:
	var skills := _pet.skills()
	$Content/Pp/Value.text = "%.0f%%" % (_pp_ratio(skills) * 100.0) if _pet.has_pp_ratio() else "—"
	var layout_changed := _cached_skill_layout_gen != _layout_generation
	_cached_skill_layout_gen = _layout_generation
	var normal_var := _normal_skill_variation()
	for index in range(4):
		var skill: RocoEdgeCombatInspectorSkill = skills[index] if index < skills.size() else null
		var pp_left := _effective_pp_left(index, skill)
		var exhausted := skill != null and pp_left == 0
		var exhausted_code := 1 if exhausted else 0
		var name_text := skill.display_name() if skill != null else "未提供"
		var pp_text := "%d/%s" % [pp_left, str(skill.pp_max()) if skill.pp_max() > 0 else "—"] if skill != null else "—/—"
		var region := _skill_panels[index]
		var name_label := _skill_name_labels[index]
		var pp_label := _skill_pp_labels[index]
		var state_changed := layout_changed or _cached_skill_exhausted[index] != exhausted_code
		var name_changed := layout_changed or _cached_skill_names[index] != name_text
		var pp_changed := layout_changed or _cached_skill_pps[index] != pp_text
		if state_changed:
			region.theme_type_variation = &"InspectorSkillEmpty" if exhausted else normal_var
			pp_label.theme_type_variation = &"InspectorSkillPpExhausted" if exhausted else &"InspectorSkillPp"
			name_label.theme_type_variation = &"InspectorSkillExhausted" if exhausted else &"InspectorSkillName"
			_cached_skill_exhausted[index] = exhausted_code
		if name_changed:
			name_label.text = name_text
			_cached_skill_names[index] = name_text
		if name_changed or state_changed:
			_fit_skill_name(name_label)
		if pp_changed:
			pp_label.text = pp_text
			_cached_skill_pps[index] = pp_text
		if pp_changed or state_changed:
			_fit_skill_pp(pp_label)
	_show_skill_pp_bars(skills)


func skill_pp_bar() -> bool:
	return _skill_pp_bar


func set_skill_pp_bar(enabled: bool) -> void:
	if _skill_pp_bar == enabled: return
	_skill_pp_bar = enabled
	if not is_node_ready(): return
	if _pet == null: _hide_skill_pp_bars()
	else: _show_skill_pp_bars(_pet.skills())


## The PP bar is a light backdrop behind the skill row. Its fill is anchored on
## the right, so the visible gradient ends in red as PP drains; unknown maxima
## keep the bar hidden instead of inventing a ratio.
func _show_skill_pp_bars(skills: Array[RocoEdgeCombatInspectorSkill]) -> void:
	if not _skill_pp_bar:
		_hide_skill_pp_bars()
		return
	for index in range(4):
		var bar := _skill_pp_bars[index]
		var material := bar.material as ShaderMaterial
		var skill: RocoEdgeCombatInspectorSkill = skills[index] if index < skills.size() else null
		var known := material != null and skill != null and skill.pp_max() > 0
		if bar.visible != known:
			bar.visible = known
		if not known: continue
		var ratio := clampf(float(_effective_pp_left(index, skill)) / float(skill.pp_max()), 0.0, 1.0)
		material.set_shader_parameter("ratio", ratio)


func _hide_skill_pp_bars() -> void:
	for index in range(4):
		var bar := _skill_pp_bars[index]
		if bar.visible:
			bar.visible = false


func _update_skill_pp_bar_grayscale() -> void:
	for index in range(4):
		var bar := _skill_pp_bars[index]
		var material := bar.material as ShaderMaterial
		if material != null: material.set_shader_parameter("grayscale", _fainted)


## The bar rect and its shader's pixel-space uniforms follow the cell layout.
func _apply_skill_bar_geometry() -> void:
	var marker := get_node("CellLayouts/%s/Skills" % _cell_layout_name()) as Control
	var bar_rect := marker.get_meta("pp_bar_rect") as Rect2
	for index in range(4):
		var bar := get_node("Content/Skills/Skill%d/PpBar" % index) as ColorRect
		bar.position = bar_rect.position
		bar.size = bar_rect.size
		var material := bar.material as ShaderMaterial
		if material == null: continue
		material.set_shader_parameter("rect_size", bar_rect.size)
		material.set_shader_parameter("corner_radius", PP_BAR_CORNER_RADIUS)
		material.set_shader_parameter("grayscale", _fainted)


func _fit_skill_name(label: Label) -> void:
	label.remove_theme_font_size_override("font_size")
	var marker := get_node_or_null("CellLayouts/%s/Skills" % _cell_layout_name()) as Control
	var size := int(marker.get_meta("name_font_size")) if marker != null and marker.has_meta("name_font_size") else label.get_theme_font_size("font_size")
	var floor_size := int(marker.get_meta("name_min_font_size")) if marker != null and marker.has_meta("name_min_font_size") else SKILL_NAME_MIN_SIZE
	var font := label.get_theme_font("font")
	while size > floor_size and font.get_string_size(
			label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x > label.size.x:
		size -= 1
	label.add_theme_font_size_override("font_size", size)


func _fit_skill_pp(label: Label) -> void:
	label.remove_theme_font_size_override("font_size")
	var marker := get_node_or_null("CellLayouts/%s/Skills" % _cell_layout_name()) as Control
	var size := int(marker.get_meta("pp_font_size")) if marker != null and marker.has_meta("pp_font_size") else label.get_theme_font_size("font_size")
	var floor_size := int(marker.get_meta("pp_min_font_size")) if marker != null and marker.has_meta("pp_min_font_size") else SKILL_PP_MIN_SIZE
	var font := label.get_theme_font("font")
	while size > floor_size and font.get_string_size(
			label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x > label.size.x:
		size -= 1
	label.add_theme_font_size_override("font_size", size)


func clear() -> void:
	clear_interaction()
	_pp_overrides.clear()
	if _painted and _pet == null: return
	_pet = null
	_painted = true
	_active = false
	_fainted = false
	_cell_material.set_shader_parameter("grayscale", false)
	add_theme_stylebox_override("panel", get_theme_stylebox("normal", "InspectorCell"))
	$Content/Name.text = "未获取"
	_portrait.show_local(null)
	_bloodline.show_local(null)
	$Content/Portrait/Bloodline.hide()
	$Content/Portrait/BloodlineHover.hide()
	$Content/Hp.visible = false
	$Content/HpText.text = "—/—"
	$Content/Pp/Value.text = "—"
	$Content/Marks.clear()
	_show_states()
	_show_abilities()
	_invalidate_skill_cache()
	for index in range(3):
		_equipment_icons[index].show_local(null)
	for index in range(4):
		var region := _skill_panels[index]
		var name_label := _skill_name_labels[index]
		var pp_label := _skill_pp_labels[index]
		name_label.text = "未获取"
		pp_label.text = "—/—"
		pp_label.theme_type_variation = &"InspectorSkillPp"
		name_label.theme_type_variation = &"InspectorSkillName"
		region.theme_type_variation = _normal_skill_variation()
		_fit_skill_name(name_label)
		_fit_skill_pp(pp_label)
	_hide_skill_pp_bars()
	_update_skill_pp_bar_grayscale()


func _show_states() -> void:
	var states: Array[RocoEdgeCombatReadStatus] = []
	if _pet != null:
		states.assign(_pet.abnormal_states())
	for index in range(4):
		var icon := get_node("Content/State/Icon%d" % index) as TextureRect
		icon.visible = index < states.size()
		icon.texture = STATE_ICONS[states[index].kind().kind()] if index < states.size() else null
	# The compact row exposes every additional state through its explicit count
	# and the complete, scrollable hover description.
	$Content/State/More.visible = states.size() > 4
	$Content/State/More.text = "+%d" % (states.size() - 4) if states.size() > 4 else ""
	$Content/State.visible = not states.is_empty()
	if not $Content/State.visible and _hover_control == $Content/State: clear_interaction()


func _ability_values() -> Array[int]:
	var stages := _pet.property_stages() if _pet != null else null
	if stages == null: return []
	return RocoEdgeCombatInspectorContent.property_stage_values(stages)


func _update_ability_grayscale() -> void:
	var values := _ability_values()
	var compact := _cell_layout == CellLayout.SINGLE_COLUMN
	for index in range($Content/Buffs/Ability.get_child_count()):
		var region := $Content/Buffs/Ability.get_child(index) as Control
		var value: int = values[index] if index < values.size() else 0
		var icon_mat := (region.get_node("Icon") as CanvasItem).material as ShaderMaterial
		if icon_mat != null:
			icon_mat.set_shader_parameter("grayscale", _fainted or (compact and value < 0))


func _show_abilities() -> void:
	var values := _ability_values()
	var compact := _cell_layout == CellLayout.SINGLE_COLUMN
	for index in range($Content/Buffs/Ability.get_child_count()):
		var region := $Content/Buffs/Ability.get_child(index) as Control
		var known := index < values.size()
		var value: int = values[index] if known else 0
		region.visible = known and value != 0
		var value_label := region.get_node("Value") as Label
		if known and value != 0:
			value_label.text = str(absi(value)) if compact else RocoEdgeCombatInspectorContent.signed(value)
		else:
			value_label.text = ""
		region.theme_type_variation = &"InspectorBuff" if value >= 0 else &"InspectorDebuff"
		value_label.theme_type_variation = &"InspectorBuffValue" if value >= 0 else &"InspectorDebuffValue"
		if not region.visible and _hover_control == region: clear_interaction()
	_update_ability_grayscale()


func clear_interaction() -> void:
	var was_active := _hover_control != null
	_hover_kind = Hover.NONE
	_hover_control = null
	if was_active: tooltip_hidden.emit()


## Mobile chrome swaps hover for tap: a pressed touch enters the region and is
## consumed so the same tap cannot reach a battle control behind the card.
func set_touch_details(enabled: bool) -> void:
	if _touch_details == enabled: return
	_touch_details = enabled
	if not enabled: clear_interaction()
	if is_node_ready():
		_invalidate_skill_cache()
		_apply_cell_layout()


func _touch_region(event: InputEvent, control: Control, kind: Hover, index: int) -> void:
	if not _touch_details or not (event is InputEventScreenTouch): return
	if not (event as InputEventScreenTouch).pressed: return
	_enter_hover(control, kind, index)
	get_viewport().set_input_as_handled()


## Read-only hover context for the desktop tooltip owner; it adds no signal or
## interaction of its own.
func hover_kind() -> Hover:
	return _hover_kind


func current_pet() -> RocoEdgeCombatInspectorPet:
	return _pet


## The hovered skill, if any. The desktop tooltip owner uses it to key the
## community lookup from typed facts instead of re-parsing the tooltip body.
func current_skill() -> RocoEdgeCombatInspectorSkill:
	if _hover_kind != Hover.SKILL or _pet == null: return null
	var skills := _pet.skills()
	return skills[_hover_index] if _hover_index >= 0 and _hover_index < skills.size() else null


## The hovered custom mark, if any. Its typed property set supplies the
## tooltip's absorbed icons without re-deriving the mechanic in the view.
func current_mark() -> RocoEdgeCombatReadMark:
	if _hover_kind != Hover.MARK or _hover_control == null: return null
	var icon := _hover_control as RocoEdgeCombatMarkIcon
	return icon.mark if icon != null else null


## Rebuild the skill body with a source override. The PP is the same effective
## value the hover used, including a replay click's committed overrides.
func skill_tooltip_body(description := "", notice := "") -> String:
	var skill := current_skill()
	if skill == null: return ""
	return RocoEdgeCombatInspectorContent.skill_description_with_pp(skill, _effective_pp_left(_hover_index, skill), description, notice)


func _enter_hover(control: Control, kind: Hover, index: int) -> void:
	_hover_control = control
	_hover_kind = kind
	_hover_index = index
	_emit_hover()


func _leave_hover(control: Control) -> void:
	# Android touch can synthesize a mouse exit while the finger is still on the
	# card. A pinned touch detail stays open until an explicit dismissal.
	if _touch_details: return
	if _hover_control == control: clear_interaction()


func _emit_hover() -> void:
	if _pet == null or _hover_control == null or not _hover_control.is_visible_in_tree():
		clear_interaction()
		return
	var kind := _hover_kind
	var index := _hover_index
	var control := _hover_control
	var title := ""
	var description := ""
	match kind:
		Hover.PET:
			title = RocoEdgeCombatInspectorContent.pet_title(_pet)
			description = RocoEdgeCombatInspectorContent.pet_description(
				_pet, _pet.current_hp(), _pp_summary(_pet.skills()))
		Hover.SKILL:
			var skills := _pet.skills()
			if index >= skills.size():
				clear_interaction()
				return
			var skill: RocoEdgeCombatInspectorSkill = skills[index]
			title = skill.display_name()
			description = RocoEdgeCombatInspectorContent.skill_description_with_pp(
				skill, _effective_pp_left(index, skill))
		Hover.EQUIPMENT:
			var equipment := _pet.equipment(index)
			title = equipment.display_name() if equipment != null else "无%s" % ["武器", "防具", "饰品"][index]
			description = equipment.effect_summary() if equipment != null else "当前装备位为空。"
		Hover.BLOODLINE:
			var bloodline := _pet.bloodline()
			if bloodline == null: return
			title = "血脉：%s" % bloodline.display_name()
			description = "%s\n%s" % ["已觉醒" if bloodline.activation() == RocoEdgeCombatInspectorBloodline.ACTIVE else "未觉醒", bloodline.description()]
		Hover.INTIMACY:
			title = "亲密度：%s" % _pet.intimacy_label()
			description = _pet.intimacy_allocation_description()
		Hover.ABILITY:
			title = str(control.get_meta("title"))
			var values := _ability_values()
			description = "%s %d 级" % ["强化" if values[index] > 0 else "削弱", absi(values[index])] if index < values.size() else "能力等级未获取"
		Hover.STATE:
			title = "异常状态"
			description = "、".join(_pet.abnormal_state_names())
		Hover.MARK:
			var icon := control as RocoEdgeCombatMarkIcon
			if icon.mark == null:
				clear_interaction()
				return
			title = icon.mark.name()
			description = RocoEdgeCombatInspectorContent.mark_description(icon.mark)
		_: return
	tooltip_requested.emit(title, description, control.get_global_rect())
