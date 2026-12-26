extends Panel
class_name RocoEdgeCombatInspectorCell

enum Hover { NONE, PET, SKILL, EQUIPMENT, BLOODLINE, INTIMACY, ABILITY, STATE, MARK, HEALER, SHIELD }
enum CellLayout { TWO_COLUMN, SINGLE_COLUMN }
enum SkillFontWeight { REGULAR = 0, MEDIUM = 1, BOLD = 2 }
enum TextScale { COMPACT = 0, STANDARD = 1, LARGE = 2 }
signal tooltip_requested(title: String, description: String, anchor: Rect2)
signal detail_clicked(title: String, description: String, anchor: Rect2, kind: int, index: int, control: Control)
signal tooltip_hidden
signal portrait_loaded(cell: RocoEdgeCombatInspectorCell)

const STATE_ICONS = RocoEdgeCombatInspectorContent.STATE_ICONS
const STATE_MATERIAL_NORMAL: ShaderMaterial = preload("res://Assets/Shaders/combat_inspector_cell_state_normal.tres")
const STATE_MATERIAL_GRAY: ShaderMaterial = preload("res://Assets/Shaders/combat_inspector_cell_state_gray.tres")
const BLOODLINE_MATERIAL_NORMAL: ShaderMaterial = preload("res://Assets/Shaders/combat_inspector_bloodline_state_normal.tres")
const BLOODLINE_MATERIAL_GRAY: ShaderMaterial = preload("res://Assets/Shaders/combat_inspector_bloodline_state_gray.tres")
const SKILL_FONT_REGULAR: FontFile = preload("res://Assets/UI/CombatInspector/InspectorSans.otf")
const SKILL_FONT_MEDIUM: FontFile = preload("res://Assets/UI/CombatInspector/PreparationSansMedium.otf")
const SKILL_FONT_BOLD: FontFile = preload("res://Assets/UI/CombatInspector/InspectorSkillSans.otf")
const HealerView = preload("res://Scripts/combat_inspector_healer_view.gd")
const ShieldView = preload("res://Scripts/combat_inspector_shield_view.gd")


static func _shared_state_material(grayscale: bool, rounded: bool) -> ShaderMaterial:
	if rounded:
		return BLOODLINE_MATERIAL_GRAY if grayscale else BLOODLINE_MATERIAL_NORMAL
	return STATE_MATERIAL_GRAY if grayscale else STATE_MATERIAL_NORMAL
# Official skill names run from two to ten characters. The theme carries the
# comfortable four-character size; longer names step down to fit the row rather
# than truncating, and only past this floor does the label fall back to ellipsis.
const SKILL_NAME_MIN_SIZE := 22
# The theme's approved PP size leaves room for a two-digit ratio in the 70px
# value column. PP maxima are a wire u8, so the fit floor also accommodates a
# three-digit ratio instead of spilling it out of the cell.
const SKILL_PP_MIN_SIZE := 18
const PP_BAR_CORNER_RADIUS := 8.0
## Mobile forgiving tap halo (in canvas pixels) around small region controls
## such as equipment, bloodline, ability buffs and custom marks.
const TOUCH_HIT_SLOP := 10.0


class TouchTarget:
	var control: Control
	var kind: Hover
	var index: int

	func _init(next_control: Control, next_kind: Hover, next_index: int) -> void:
		control = next_control
		kind = next_kind
		index = next_index

var _pet: RocoEdgeCombatInspectorPet
# Replay paints the stage's committed simulated-click PP on its own active pet
# before the next recorded snapshot exists. This display state never mutates the
# typed snapshot; the stage republishes it on every presentation and clears it
# when replay retires.
var _pp_overrides: Dictionary[int, int] = {}
var _painted := false
var _active := false
var _fainted := false
var _own_side := true
var _skill_pp_bar := false
var _marks_visible := true
var _cell_layout := CellLayout.SINGLE_COLUMN
var _marks_marker: Control
var _skills_marker: Control
var _layout_generation := 0
var _hover_kind := Hover.NONE
var _hover_index := 0
var _hover_control: Control
## Touch chrome opens the tapped region on press; desktop stays hover-only
## unless a docked companion detail panel is visible (`_click_details`).
var _touch_details := false
var _click_details := false
var _touch_targets: Array[TouchTarget] = []
var _state_children: Array[CanvasItem] = []
var _children_fainted_material := false
var _ability_regions: Array[Control] = []
var _ability_icons: Array[CanvasItem] = []
var _ability_value_labels: Array[Label] = []
var _skill_panels: Array[Panel] = []
var _skill_name_labels: Array[Label] = []
var _skill_pp_labels: Array[Label] = []
var _skill_pp_bars: Array[ColorRect] = []
var _equipment_icons: Array[RocoEdgeOfficialRemoteImage] = []
var _cached_skill_names: Array[String] = ["", "", "", ""]
var _cached_skill_pps: Array[String] = ["", "", "", ""]
var _cached_skill_exhausted: Array[int] = [-1, -1, -1, -1]
var _cached_skill_layout_gen := -1
var _small_skill_rows := false
var _pixel_scale := 1.0
var _pixel_origin := Vector2(-1.0, -1.0)
var _skill_font_weight := SkillFontWeight.MEDIUM
var _text_scale := TextScale.STANDARD
var _crisp_pixel_text := true
var _name_ref_rect := Rect2()
var _name_ref_font := 34
var _hp_ref_rect := Rect2()
var _hp_ref_font := 30
var _pp_ref_rect := Rect2()
var _pp_ref_font := 31
@onready var _portrait: RocoEdgeOfficialRemoteImage = $Content/Portrait/Icon
@onready var _bloodline: RocoEdgeOfficialRemoteImage = $Content/Portrait/Bloodline/Icon
@onready var _cell_material: ShaderMaterial = material as ShaderMaterial
var _healer: HealerView = HealerView.new()
var _shield: ShieldView = ShieldView.new()


func _ready() -> void:
	_portrait.load_finished.connect(_on_portrait_load_finished)
	_bloodline.material = _shared_state_material(true, true)
	for index in range($Content/Buffs/Ability.get_child_count()):
		var region := $Content/Buffs/Ability.get_child(index) as Control
		var icon := region.get_node("Icon") as TextureRect
		var value_label := region.get_node("Value") as Label
		icon.texture = RocoEdgeCombatInspectorContent.ARTWORK.ABILITY_ICONS[index]
		icon.material = _shared_state_material(false, false)
		_ability_regions.append(region)
		_ability_icons.append(icon)
		_ability_value_labels.append(value_label)
		_bind_hover(region, Hover.ABILITY, index)
	_collect_state_children(self)
	gui_input.connect(_on_cell_touch_input)
	_bind_hover($Content/Portrait, Hover.PET, 0)
	_bind_hover($Content/Portrait/Bloodline, Hover.BLOODLINE, 0)
	_bind_hover($Content/Portrait/BloodlineHover, Hover.BLOODLINE, 0)
	_bind_hover($Content/Name, Hover.INTIMACY, 0)
	_bind_hover($Content/State, Hover.STATE, 0)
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
	var initial_marks := $Content/Marks as RocoEdgeCombatMarkStrip
	initial_marks.set_inspector_dark(_is_dark_theme())
	initial_marks.set_inspector_single_column(_cell_layout == CellLayout.SINGLE_COLUMN)
	initial_marks.apply_display_preferences(RocoEdgeCombatMarkStrip.DisplayMode.INSPECTOR_COMPACT_TAG, PackedStringArray())
	_healer.attach(self)
	if _healer.badges_control() != null:
		_bind_hover(_healer.badges_control(), Hover.HEALER, 0)
	_shield.attach(self)
	if _shield.shield_control() != null:
		_bind_hover(_shield.shield_control(), Hover.SHIELD, 0)
	var name_node := $Content/Name as RichTextLabel
	_name_ref_rect = name_node.get_rect()
	_name_ref_font = name_node.get_theme_font_size("normal_font_size")
	var hp_node := $Content/HpText as Label
	_hp_ref_rect = hp_node.get_rect()
	_hp_ref_font = hp_node.get_theme_font_size("font_size")
	var pp_node := $Content/Pp/Value as Label
	_pp_ref_rect = pp_node.get_rect()
	_pp_ref_font = pp_node.get_theme_font_size("font_size")
	_skills_marker = get_node_or_null("CellLayouts/%s/Skills" % _cell_layout_name()) as Control
	# These containers reposition children without changing the cell transform.
	$Content/Skills.sort_children.connect(_align_skill_text)
	$Content/Buffs/Ability.sort_children.connect(_align_ability_text)
	$Content/Buffs.sort_children.connect(_align_ability_text)
	$Content/Marks.sort_children.connect(_align_marks_text)
	set_notify_transform(true)
	if _cell_layout != CellLayout.TWO_COLUMN: _apply_cell_layout()
	else: _apply_skill_bar_geometry()
	clear()
	sync_pixel_text(true)


func _notification(what: int) -> void:
	if not is_node_ready(): return
	if what == NOTIFICATION_TRANSFORM_CHANGED:
		sync_pixel_text()
	elif what == NOTIFICATION_VISIBILITY_CHANGED and is_visible_in_tree():
		sync_pixel_text()


## Current physical-pixel scale at `$Content` (including viewport stretch and
## nested inspector scales). Snaps near-identity scales to 1.0 so the 515x435
## native typography reference stays exact.
func _content_physical_scale() -> float:
	if not _crisp_pixel_text or not is_inside_tree(): return 1.0
	var vp := get_viewport()
	if vp == null: return 1.0
	var phys := vp.get_final_transform() * ($Content as Control).get_global_transform_with_canvas()
	var s := phys.get_scale().x
	if s <= 0.05 or is_equal_approx(s, 1.0): return 1.0
	return s


func _content_physical_origin() -> Vector2:
	if not _crisp_pixel_text or not is_inside_tree(): return Vector2.ZERO
	var vp := get_viewport()
	if vp == null: return Vector2.ZERO
	return (vp.get_final_transform() * ($Content as Control).get_global_transform_with_canvas()).origin


static func _scaled_font_size(ref_size: int, s: float) -> int:
	if is_equal_approx(s, 1.0): return ref_size
	return maxi(7, floori(float(ref_size) * s + 0.35))


func _text_scale_factor() -> float:
	match _text_scale:
		TextScale.COMPACT: return 0.9
		TextScale.LARGE: return 1.1
		_: return 1.0


func _adjusted_ref_font(ref_size: int) -> int:
	var factor := _text_scale_factor()
	if is_equal_approx(factor, 1.0): return ref_size
	return maxi(10, roundi(float(ref_size) * factor))


func _apply_skill_font_weight() -> void:
	for title: Label in _skill_name_labels:
		match _skill_font_weight:
			SkillFontWeight.REGULAR:
				title.add_theme_font_override("font", SKILL_FONT_REGULAR)
			SkillFontWeight.BOLD:
				title.add_theme_font_override("font", SKILL_FONT_BOLD)
			_:
				title.remove_theme_font_override("font")


func skill_font_weight() -> int:
	return _skill_font_weight


func text_scale() -> int:
	return _text_scale


func crisp_pixel_text() -> bool:
	return _crisp_pixel_text


func set_display_clarity(weight: int, scale_choice: int, crisp: bool) -> void:
	var next_weight := clampi(weight, SkillFontWeight.REGULAR, SkillFontWeight.BOLD)
	var next_scale := clampi(scale_choice, TextScale.COMPACT, TextScale.LARGE)
	if _skill_font_weight == next_weight and _text_scale == next_scale and _crisp_pixel_text == crisp:
		return
	_skill_font_weight = next_weight
	_text_scale = next_scale
	_crisp_pixel_text = crisp
	if not is_node_ready(): return
	_apply_skill_font_weight()
	sync_pixel_text(true)


## Counter-scales a text control so its net physical transform is exactly 1.0
## and its origin lands on an integer physical pixel, eliminating per-character
## fractional advance drift and downsampling blur at every desktop resolution.
func _apply_pixel_control(target: Control, ref_rect: Rect2, s: float) -> void:
	# The glyph atlas already contains antialiased coverage at the final size.
	# A second linear sample blurs that coverage when GUI snapping rounds an
	# ancestor in local coordinates. Keep normal filtering for scaled text.
	target.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST if _crisp_pixel_text else CanvasItem.TEXTURE_FILTER_PARENT_NODE
	target.oversampling_with_scale = CanvasItem.OVERSAMPLING_WITH_SCALE_ENABLED
	if not _crisp_pixel_text:
		target.scale = Vector2.ONE
		target.position = ref_rect.position
		target.size = ref_rect.size
		return
	var inv := 1.0 / s
	target.scale = Vector2(inv, inv)
	var target_size := Vector2(maxf(1.0, roundf(ref_rect.size.x * s)), maxf(1.0, roundf(ref_rect.size.y * s)))
	target.size = target_size
	# A Label's minimum height can exceed `target_size.y` (for example HpText's
	# bold font ascender/descender padding or LARGE text scale). Read back the
	# post-clamp size and center vertically around the authored rect so text
	# never sags downward or differs between cells at fractional Y origins.
	var placed_size := target.size
	var vp := get_viewport()
	var parent := target.get_parent() as Control
	if vp != null and parent != null and is_inside_tree():
		var parent_phys := vp.get_final_transform() * parent.get_global_transform_with_canvas()
		if absf(parent_phys.get_scale().x) > 0.05:
			var p0 := (parent_phys * ref_rect.position).round()
			if placed_size.y > target_size.y + 0.5:
				var center_y := (parent_phys * ref_rect.get_center()).y
				p0.y = roundf(center_y - placed_size.y * 0.5)
			target.position = parent_phys.affine_inverse() * p0
			return
	target.position = Vector2(
		ref_rect.position.x,
		ref_rect.get_center().y - placed_size.y * inv * 0.5 if placed_size.y > target_size.y + 0.5 else ref_rect.position.y
	)


func sync_pixel_text(force := false) -> void:
	if not is_node_ready(): return
	var s := _content_physical_scale()
	var origin := _content_physical_origin()
	if not force and is_equal_approx(s, _pixel_scale) and origin.distance_to(_pixel_origin) < 0.0005:
		return
	_pixel_scale = s
	_pixel_origin = origin
	_apply_skill_font_weight()
	var name_node := $Content/Name as RichTextLabel
	name_node.add_theme_font_size_override("normal_font_size", _scaled_font_size(_adjusted_ref_font(_name_ref_font), s))
	_apply_pixel_control(name_node, _name_ref_rect, s)
	if _pet != null: _show_name()
	_sync_hp_and_shield_text(s)
	var pp_node := $Content/Pp/Value as Label
	pp_node.add_theme_font_size_override("font_size", _scaled_font_size(_adjusted_ref_font(_pp_ref_font), s))
	_apply_pixel_control(pp_node, _pp_ref_rect, s)
	_small_skill_rows = _needs_small_skill_rows()
	_align_skill_text(true)
	_align_ability_text(true)
	_align_marks_text()


func _sync_hp_and_shield_text(s: float) -> void:
	if not is_node_ready() or s <= 0.0:
		return
	var hp_node := $Content/HpText as Label
	var hp_rect := _shield.hp_ref_rect(_hp_ref_rect)
	var hp_px := _scaled_font_size(_adjusted_ref_font(_hp_ref_font), s)
	hp_node.add_theme_font_size_override("font_size", hp_px)
	_apply_pixel_control(hp_node, hp_rect, s)
	if _shield.has_shield():
		var hp_font := hp_node.get_theme_font("font")
		var hp_budget := maxf(1.0, hp_node.size.x - 8.0)
		while hp_px > 10 and hp_font.get_string_size(hp_node.text, HORIZONTAL_ALIGNMENT_LEFT, -1, hp_px).x > hp_budget:
			hp_px -= 1
		if hp_node.get_theme_font_size("font_size") != hp_px:
			hp_node.add_theme_font_size_override("font_size", hp_px)
			_apply_pixel_control(hp_node, hp_rect, s)
	var shield_label := _shield.value_label()
	if shield_label != null and _shield.has_shield():
		var sh_px := _scaled_font_size(_adjusted_ref_font(_shield.ref_font()), s)
		shield_label.add_theme_font_size_override("font_size", sh_px)
		_apply_pixel_control(shield_label, _shield.ref_rect(), s)
		var sh_font := shield_label.get_theme_font("font")
		var sh_budget := maxf(1.0, shield_label.size.x - 4.0)
		while sh_px > 10 and sh_font.get_string_size(shield_label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, sh_px).x > sh_budget:
			sh_px -= 1
		if shield_label.get_theme_font_size("font_size") != sh_px:
			shield_label.add_theme_font_size_override("font_size", sh_px)
			_apply_pixel_control(shield_label, _shield.ref_rect(), s)


# Choose once per layout/scale, not on every PP change. A two-digit ratio
# must fit even in the narrowest rounded column anywhere in the roster.
func _needs_small_skill_rows() -> bool:
	if not _crisp_pixel_text or not _skills_marker.has_meta("small_text_rect"): return false
	var pp_rect := _skills_marker.get_meta("pp_rect") as Rect2
	var small_pp := roundi(float(_skills_marker.get_meta("small_pp_px")) * _text_scale_factor())
	var font := _skill_pp_labels[0].get_theme_font("font")
	var ratio_width := font.get_string_size("20/20", HORIZONTAL_ALIGNMENT_LEFT, -1, small_pp).x
	var ref_pp := _adjusted_ref_font(int(_skills_marker.get_meta("pp_font_size", 28)))
	return _scaled_font_size(ref_pp, _pixel_scale) < small_pp or floori(pp_rect.size.x * _pixel_scale) < ratio_width


func _align_skill_text(refresh_fonts := false) -> void:
	if not refresh_fonts and (not _crisp_pixel_text or not is_node_ready()): return
	for index: int in range(4):
		_fit_skill_row(index, refresh_fonts)


# The small desktop layout keeps the same tile and anchors. Reserve the
# measured PP width first so short ratios give space back to long titles.
func _fit_skill_row(index: int, refresh_fonts := true) -> void:
	var title := _skill_name_labels[index]
	var pp := _skill_pp_labels[index]
	var name_rect := _skills_marker.get_meta("name_rect") as Rect2
	var pp_rect := _skills_marker.get_meta("pp_rect") as Rect2
	var title_px := _scaled_font_size(_adjusted_ref_font(int(_skills_marker.get_meta("name_font_size", 32))), _pixel_scale)
	var pp_px := _scaled_font_size(_adjusted_ref_font(int(_skills_marker.get_meta("pp_font_size", 28))), _pixel_scale)
	var name_min := int(_skills_marker.get_meta("name_min_font_size", SKILL_NAME_MIN_SIZE))
	var pp_min := int(_skills_marker.get_meta("pp_min_font_size", SKILL_PP_MIN_SIZE))
	var title_width := title.size.x
	var pp_width := pp.size.x
	if _small_skill_rows:
		var small_title := roundi(float(_skills_marker.get_meta("small_name_px")) * _text_scale_factor())
		var small_pp := roundi(float(_skills_marker.get_meta("small_pp_px")) * _text_scale_factor())
		var bounds := _skills_marker.get_meta("small_text_rect") as Rect2
		var gap := int(_skills_marker.get_meta("small_gap_px"))
		var height := floori(bounds.size.y * _pixel_scale)
		# Leave room for four full-width characters at the base size.
		var name_budget := mini(4 * title_px, floori(name_rect.size.x * _pixel_scale))
		title_px = _fit_line_height(title, small_title, title_px, height)
		pp_px = _fit_line_height(pp, small_pp, pp_px, height)
		var available := floori(bounds.size.x * _pixel_scale) - gap
		var pp_budget := maxi(1, available - name_budget)
		var wanted := maxi(1, ceili(pp.get_theme_font("font").get_string_size(pp.text, HORIZONTAL_ALIGNMENT_LEFT, -1, pp_px).x))
		pp_rect = bounds
		pp_rect.size.x = mini(wanted, pp_budget) / _pixel_scale
		pp_rect.position.x = bounds.end.x - pp_rect.size.x
		name_rect = bounds
		name_rect.size.x -= pp_rect.size.x + gap / _pixel_scale
	if refresh_fonts:
		# Set the font before resizing to release the previous line minimum.
		if title.get_theme_font_size("font_size") != title_px:
			title.add_theme_font_size_override("font_size", title_px)
		if pp.get_theme_font_size("font_size") != pp_px:
			pp.add_theme_font_size_override("font_size", pp_px)
	_apply_pixel_control(title, name_rect, _pixel_scale)
	_apply_pixel_control(pp, pp_rect, _pixel_scale)
	if refresh_fonts or title_width != title.size.x:
		_fit_row_label(title, title_px, name_min)
	if refresh_fonts or pp_width != pp.size.x:
		_fit_row_label(pp, pp_px, pp_min)


static func _fit_line_height(label: Label, target: int, base: int, height: int) -> int:
	var font := label.get_theme_font("font")
	while target > base and font.get_height(target) > height:
		target -= 1
	return maxi(base, target)


func _fit_row_label(label: Label, target: int, minimum: int) -> void:
	var floor_px := maxi(6, floori(float(minimum) * _pixel_scale))
	var font := label.get_theme_font("font")
	while target > floor_px and font.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, target).x > label.size.x:
		target -= 1
	if label.get_theme_font_size("font_size") != target:
		label.add_theme_font_size_override("font_size", target)


func _align_ability_text(refresh_fonts := false) -> void:
	if not refresh_fonts and (not _crisp_pixel_text or not is_node_ready()): return
	var buffs_marker := get_node("CellLayouts/%s/Buffs" % _cell_layout_name()) as Control
	var item_size := buffs_marker.get_meta("item_size") as Vector2
	var icon_px := float(buffs_marker.get_meta("icon_size"))
	var value_rect := Rect2(icon_px, 0.0, item_size.x - icon_px, item_size.y)
	var val_font := _adjusted_ref_font(int(buffs_marker.get_meta("value_font_size")))
	for value_label: Label in _ability_value_labels:
		if refresh_fonts:
			value_label.add_theme_font_size_override("font_size", _scaled_font_size(val_font, _pixel_scale))
		_apply_pixel_control(value_label, value_rect, _pixel_scale)


func _align_marks_text() -> void:
	if not is_node_ready(): return
	var marks := $Content/Marks as RocoEdgeCombatMarkStrip
	if marks != null:
		marks.sync_inspector_pixel_text(_pixel_scale, _crisp_pixel_text)


## Collect every descendant CanvasItem that inherits the whole-card grayscale
## state. While the pet is alive they keep `material = null` (Godot's default
## 2D pipeline); on faint they bind `_cell_material` in one flat pass.
func _collect_state_children(node: Node) -> void:
	for child: Node in node.get_children():
		if child is CanvasItem:
			var item := child as CanvasItem
			if item.material == null:
				_state_children.append(item)
		_collect_state_children(child)


func _apply_cell_state_material(fainted: bool) -> void:
	if _children_fainted_material == fainted:
		return
	_children_fainted_material = fainted
	var target: Material = _cell_material if fainted else null
	for item: CanvasItem in _state_children:
		item.material = target


func _bind_hover(control: Control, kind: Hover, index: int) -> void:
	_touch_targets.append(TouchTarget.new(control, kind, index))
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
	_healer.bind(runtime_host)
	for index in range(3):
		(get_node("Content/Equipment%d/Icon" % index) as RocoEdgeOfficialRemoteImage).bind(runtime_host)


func _panel_style_for(active: bool, fainted: bool) -> StringName:
	if fainted: return &"fainted"
	if active: return &"active" if _own_side else &"active_rival"
	return &"normal"


func _paint_surface() -> void:
	add_theme_stylebox_override("panel", get_theme_stylebox(_panel_style_for(_active, _fainted), "InspectorCell"))
	_healer.apply_theme(_own_side, self)
	_shield.apply_theme(self)


func set_own_side(own_side: bool) -> void:
	if _own_side == own_side: return
	_own_side = own_side
	if _painted: _paint_surface()


func _is_dark_theme() -> bool:
	var panel_style := get_theme_stylebox("panel", "InspectorCell") as StyleBoxFlat
	return panel_style != null and panel_style.bg_color.get_luminance() < 0.5


func apply_appearance(value: Theme) -> void:
	theme = value
	_invalidate_skill_cache()
	_paint_surface()
	if is_node_ready():
		var strip := $Content/Marks as RocoEdgeCombatMarkStrip
		strip.set_inspector_dark(_is_dark_theme())
		if _marks_visible and _pet != null:
			strip.show_marks(_pet.marks())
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
	_skills_marker = skills_marker
	var skills := $Content/Skills as GridContainer
	var tile_size := skills_marker.get_meta("tile_size") as Vector2
	var v_align := VERTICAL_ALIGNMENT_CENTER if (_touch_details or single) else VERTICAL_ALIGNMENT_BOTTOM
	for index: int in range(4):
		var tile := _skill_panels[index]
		tile.custom_minimum_size = tile_size
		tile.size = tile_size
		_skill_name_labels[index].vertical_alignment = v_align
		_skill_pp_labels[index].vertical_alignment = v_align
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
	for child: Node in ability.get_children():
		var item := child as Control
		item.custom_minimum_size = item_size
		item.size = item_size
		var icon := item.get_node("Icon") as Control
		icon.position = Vector2(0.0, icon_y)
		icon.size = Vector2(icon_px, icon_px)
	buffs.position = buffs_marker.position
	buffs.size = buffs_marker.size
	sync_pixel_text(true)
	ability.queue_sort()
	buffs.queue_sort()
	# The flow container's minimum height depends on its width. Defer the final
	# HBox size until after that sort so switching a populated single-column
	# cell back to two columns does not keep the taller minimum.
	call_deferred("_settle_buffs_size", buffs_marker.size, generation)
	var marks_marker := layout_root.get_node("Marks") as Control
	_marks_marker = marks_marker
	var marks := $Content/Marks as RocoEdgeCombatMarkStrip
	marks.set_inspector_single_column(single)
	marks.set_inspector_dark(_is_dark_theme())
	marks.set_layout_bounds(marks_marker.size)
	marks.set_icon_size(float(marks_marker.get_meta("icon_size")))
	marks.position = marks_marker.position
	marks.size = marks_marker.size
	marks.add_theme_constant_override("h_separation", int(marks_marker.get_meta("h_separation")))
	marks.add_theme_constant_override("v_separation", int(marks_marker.get_meta("v_separation")))
	if _pet != null:
		if _marks_visible:
			marks.show_marks(_pet.marks())
		else:
			var empty_marks: Array[RocoEdgeCombatReadMark] = []
			marks.show_marks(empty_marks)
	_fit_mark_icon_size(marks)
	marks.size = marks_marker.size
	marks.queue_sort()
	call_deferred("_settle_marks_size", marks_marker.size, generation)
	($Content/BuffDivider as Control).visible = not single
	($Content/MarkDivider as Control).visible = not single and _marks_visible
	($Content/SkillsBlock as Control).visible = single
	($Content/MarksBlock as Control).visible = single and _marks_visible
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


func _settle_marks_size(marker_size: Vector2, generation: int) -> void:
	if generation != _layout_generation: return
	var marks := $Content/Marks as Control
	marks.size = marker_size


## The single-column mark block fits six 52px icons in three columns and each
## two-column row fits eight. The seventh and eighth marks take the authored
## dense size, and a ninth mark takes the tighter compact size (or the 49px
## dense size in a two-column row), so every authored slot stays visible while
## common rows keep the approved desktop artwork.
func _fit_mark_icon_size(marks: RocoEdgeCombatMarkStrip) -> void:
	if marks.display_mode() == RocoEdgeCombatMarkStrip.DisplayMode.INSPECTOR_COMPACT_TAG:
		return
	if _marks_marker == null: return
	var size := float(_marks_marker.get_meta("icon_size"))
	var visible := 0
	for child: Node in marks.get_children():
		if (child as Control).visible: visible += 1
	if _marks_marker.has_meta("dense_at") and visible >= int(_marks_marker.get_meta("dense_at")):
		size = float(_marks_marker.get_meta("dense_icon_size"))
	if _marks_marker.has_meta("compact_at") and visible >= int(_marks_marker.get_meta("compact_at")):
		size = float(_marks_marker.get_meta("compact_icon_size"))
	marks.set_icon_size(size)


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
		add_theme_stylebox_override("panel", get_theme_stylebox(_panel_style_for(active, fainted), "InspectorCell"))
		_cell_material.set_shader_parameter("grayscale", fainted)
		_apply_cell_state_material(fainted)
	var fainted_changed := not _painted or fainted != _fainted
	_active = active
	_fainted = fainted
	_painted = true
	_pet = pet
	if fainted_changed:
		_update_ability_grayscale()
		_update_skill_pp_bar_grayscale()
	var healer_changed := _healer.apply_slot(slot, active, fainted, _own_side, self)
	if healer_changed:
		_show_name()
		if _hover_kind == Hover.HEALER and not _healer.has_incoming_healers():
			clear_interaction()
	var shield_changed := _shield.apply_slot(slot, fainted, self)
	if shield_changed:
		_sync_hp_and_shield_text(_pixel_scale)
		if _hover_kind == Hover.SHIELD and not _shield.has_shield():
			clear_interaction()
	if previous != null and pet.same_content(previous):
		if ((_hover_kind == Hover.HEALER and healer_changed) or (_hover_kind == Hover.SHIELD and shield_changed)) and _hover_control != null:
			_emit_hover()
		return
	if previous == null or previous.spirit_id() != pet.spirit_id():
		clear_interaction()
		_pp_overrides.clear()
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
		if _marks_visible:
			strip.show_marks(pet.marks())
		else:
			var empty_marks: Array[RocoEdgeCombatReadMark] = []
			strip.show_marks(empty_marks)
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
			Hover.HEALER: changed = changed or healer_changed
			Hover.SHIELD: changed = changed or shield_changed
		if changed: _emit_hover()


## Replay-only display state for the own active pet: the stage already committed
## these skill PP values for its simulated click, so the cell paints them until
## the next recorded snapshot replaces the source.
func set_marks_visible(shown: bool) -> void:
	if _marks_visible == shown:
		return
	_marks_visible = shown
	if not is_node_ready():
		return
	var single := _cell_layout == CellLayout.SINGLE_COLUMN
	($Content/MarkDivider as Control).visible = not single and _marks_visible
	($Content/MarksBlock as Control).visible = single and _marks_visible
	var strip := $Content/Marks as RocoEdgeCombatMarkStrip
	if _marks_visible and _pet != null:
		strip.show_marks(_pet.marks())
		_fit_mark_icon_size(strip)
	else:
		var empty_marks: Array[RocoEdgeCombatReadMark] = []
		strip.show_marks(empty_marks)


func set_mark_display_preferences(hidden_ids: PackedStringArray) -> void:
	if not is_node_ready():
		return
	var strip := $Content/Marks as RocoEdgeCombatMarkStrip
	if strip == null:
		return
	strip.apply_display_preferences(RocoEdgeCombatMarkStrip.DisplayMode.INSPECTOR_COMPACT_TAG, hidden_ids)
	if _marks_visible and _pet != null:
		strip.show_marks(_pet.marks())
		_fit_mark_icon_size(strip)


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


static func _skill_in_slot(
	skills: Array[RocoEdgeCombatInspectorSkill], slot: int
) -> RocoEdgeCombatInspectorSkill:
	for skill: RocoEdgeCombatInspectorSkill in skills:
		if skill != null and int(skill.slot()) == slot:
			return skill
	return null


## The shared Rust projection owns effective slot PP, totals, ratios and wording
## for both recorded and replay-overridden values.
func _pp_projection() -> RocoEdgeCombatPpProjection:
	if _pet == null: return RocoEdgeCombatPpProjection.empty()
	var overrides: Array[RocoEdgeCombatPpOverride] = []
	for slot: int in _pp_overrides:
		var entry := RocoEdgeCombatPpOverride.create(slot, _pp_overrides[slot])
		if not entry.is_valid():
			push_error(entry.error_message())
			continue
		overrides.append(entry)
	return _pet.pp_projection(overrides)


func _pp_skill_pair(skill: RocoEdgeCombatInspectorSkill) -> String:
	var entry := _pp_projection().slot(int(skill.slot()))
	return entry.pp_pair() if entry != null and entry.present() else skill.pp_pair()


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
	var budget := maxf(80.0, name_label.size.x - font.get_string_size(" " + sex_text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x - _healer.name_right_reserve(($Content as Control).scale.x))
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
	$Content/HpText.text = "%d/%d · %d%%" % [_pet.current_hp(), _pet.max_hp(), maxi(1, roundi($Content/Hp.value)) if _pet.current_hp() > 0 else 0] if _pet.max_hp() > 0 else "%d/—" % _pet.current_hp()
	if _shield.has_shield():
		_sync_hp_and_shield_text(_pixel_scale)
	_update_bloodline_color()


func _update_bloodline_color() -> void:
	var bloodline := _pet.bloodline() if _pet != null else null
	var gray := _fainted or bloodline == null or bloodline.activation() != RocoEdgeCombatInspectorBloodline.ACTIVE
	var target := _shared_state_material(gray, true)
	if _bloodline.material != target:
		_bloodline.material = target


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
		if equipment != null: icon.load_equipment_icon(equipment.equipment_type(), equipment.id())
		else: icon.show_local(null)


func _invalidate_skill_cache() -> void:
	_cached_skill_layout_gen = -1
	for index in range(4):
		_cached_skill_names[index] = ""
		_cached_skill_pps[index] = ""
		_cached_skill_exhausted[index] = -1


func _show_skills() -> void:
	var skills := _pet.skills()
	var projection := _pp_projection()
	$Content/Pp/Value.text = projection.percent_text()
	var layout_changed := _cached_skill_layout_gen != _layout_generation
	_cached_skill_layout_gen = _layout_generation
	var normal_var := _normal_skill_variation()
	for index in range(4):
		var skill := _skill_in_slot(skills, index)
		var entry := projection.slot(index)
		var exhausted := entry != null and entry.depleted()
		var exhausted_code := 1 if exhausted else 0
		var name_text := skill.display_name() if skill != null else "未提供"
		var pp_text := entry.pp_pair() if entry != null else "—/—"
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
		if pp_changed:
			pp_label.text = pp_text
			_cached_skill_pps[index] = pp_text
		if name_changed or pp_changed or state_changed:
			_fit_skill_row(index)
	_show_skill_pp_bars(skills, projection)


func skill_pp_bar() -> bool:
	return _skill_pp_bar


func set_skill_pp_bar(enabled: bool) -> void:
	if _skill_pp_bar == enabled: return
	_skill_pp_bar = enabled
	if not is_node_ready(): return
	if _pet == null: _hide_skill_pp_bars()
	else: _show_skill_pp_bars(_pet.skills(), _pp_projection())


## The PP bar is a light backdrop behind the skill row. Its fill is anchored on
## the right, so the visible gradient ends in red as PP drains; unknown maxima
## keep the bar hidden instead of inventing a ratio.
func _show_skill_pp_bars(
	skills: Array[RocoEdgeCombatInspectorSkill], projection: RocoEdgeCombatPpProjection
) -> void:
	if not _skill_pp_bar:
		_hide_skill_pp_bars()
		return
	for index in range(4):
		var bar := _skill_pp_bars[index]
		var material := bar.material as ShaderMaterial
		var entry := projection.slot(index)
		var known := material != null and _skill_in_slot(skills, index) != null and entry != null and entry.has_ratio()
		if bar.visible != known:
			bar.visible = known
		if not known: continue
		material.set_shader_parameter("ratio", entry.ratio())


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


func clear() -> void:
	clear_interaction()
	_pp_overrides.clear()
	if _painted and _pet == null: return
	_pet = null
	_painted = true
	_active = false
	_fainted = false
	_cell_material.set_shader_parameter("grayscale", false)
	_apply_cell_state_material(false)
	_healer.clear()
	if _shield.clear(self):
		_sync_hp_and_shield_text(_pixel_scale)
	_paint_surface()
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
		_fit_skill_row(index)
	_hide_skill_pp_bars()
	_update_skill_pp_bar_grayscale()


func _show_states() -> void:
	var states: Array[RocoEdgeCombatReadStatus] = []
	if _pet != null:
		states.assign(_pet.abnormal_states())
	for index in range(4):
		var icon := get_node("Content/State/Icon%d" % index) as TextureRect
		icon.visible = index < states.size()
		if index < states.size():
			var kind := states[index].kind().kind()
			var tex: Texture2D = STATE_ICONS.get(kind, null)
			if tex == null:
				push_warning("RocoEdgeCombatInspectorCell: missing icon for abnormal state kind %d" % kind)
			icon.texture = tex
		else:
			icon.texture = null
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
	for index in range(_ability_icons.size()):
		var value: int = values[index] if index < values.size() else 0
		var target := _shared_state_material(_fainted or (compact and value < 0), false)
		var icon := _ability_icons[index]
		if icon.material != target:
			icon.material = target


func _show_abilities() -> void:
	var values := _ability_values()
	var compact := _cell_layout == CellLayout.SINGLE_COLUMN
	for index in range(_ability_regions.size()):
		var region := _ability_regions[index]
		var known := index < values.size()
		var value: int = values[index] if known else 0
		var shown := known and value != 0
		if region.visible != shown:
			region.visible = shown
		var value_label := _ability_value_labels[index]
		var next_text := (str(absi(value)) if compact else RocoEdgeCombatInspectorContent.signed(value)) if shown else ""
		if value_label.text != next_text:
			value_label.text = next_text
		var next_region_var := &"InspectorBuff" if value >= 0 else &"InspectorDebuff"
		if region.theme_type_variation != next_region_var:
			region.theme_type_variation = next_region_var
		var next_value_var := &"InspectorBuffValue" if value >= 0 else &"InspectorDebuffValue"
		if value_label.theme_type_variation != next_value_var:
			value_label.theme_type_variation = next_value_var
		if not shown and _hover_control == region: clear_interaction()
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


## Desktop companion layouts (`ULTRA_WIDE`, `THREE_COLUMN`) allow clicking a
## card region to pin its details in the docked CompanionPanel without changing
## the desktop cell layout or hover-exit behavior.
func set_click_details(enabled: bool) -> void:
	_click_details = enabled


func _touch_region(event: InputEvent, control: Control, kind: Hover, index: int) -> void:
	if not _touch_details and event is InputEventMouseMotion:
		var motion := event as InputEventMouseMotion
		if motion.button_mask == 0 and _hover_control != control:
			_enter_hover(control, kind, index)
		return
	if _touch_details and event is InputEventScreenTouch:
		if not (event as InputEventScreenTouch).pressed: return
		_enter_hover(control, kind, index)
		get_viewport().set_input_as_handled()
		return
	if _click_details and event is InputEventMouseButton:
		var mouse := event as InputEventMouseButton
		if not mouse.pressed or mouse.button_index != MOUSE_BUTTON_LEFT: return
		if _emit_click_detail(control, kind, index):
			get_viewport().set_input_as_handled()


## Forgiving hit resolution when a touch tap (mobile) or left click (desktop
## companion mode) lands in the gutter next to a small icon or on the card body.
func _on_cell_touch_input(event: InputEvent) -> void:
	if _pet == null: return
	if _touch_details and event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if not touch.pressed: return
		var point := get_global_transform_with_canvas() * touch.position
		var best := _find_nearest_touch_target(point, TOUCH_HIT_SLOP)
		if best != null:
			_enter_hover(best.control, best.kind, best.index)
			get_viewport().set_input_as_handled()
		return
	if _click_details and event is InputEventMouseButton:
		var mouse := event as InputEventMouseButton
		if not mouse.pressed or mouse.button_index != MOUSE_BUTTON_LEFT: return
		var point := get_global_transform_with_canvas() * mouse.position
		var best := _find_nearest_touch_target(point, 4.0)
		if best != null:
			if _emit_click_detail(best.control, best.kind, best.index):
				get_viewport().set_input_as_handled()
				return
		var portrait := $Content/Portrait as Control
		if portrait != null and portrait.is_visible_in_tree():
			if _emit_click_detail(portrait, Hover.PET, 0):
				get_viewport().set_input_as_handled()


func _find_nearest_touch_target(point: Vector2, slop: float) -> TouchTarget:
	var best: TouchTarget = null
	var best_distance := INF
	for target: TouchTarget in _touch_targets:
		if not is_instance_valid(target.control) or not target.control.is_visible_in_tree(): continue
		var rect := target.control.get_global_rect()
		if not rect.has_area() or not rect.grow(slop).has_point(point): continue
		var clamped := Vector2(clampf(point.x, rect.position.x, rect.end.x), clampf(point.y, rect.position.y, rect.end.y))
		var dist := point.distance_squared_to(clamped)
		if dist < best_distance:
			best_distance = dist
			best = target
	return best


## Read-only hover context for the desktop tooltip owner; it adds no signal or
## interaction of its own.
func hover_kind() -> Hover:
	return _hover_kind


func hover_index() -> int:
	return _hover_index


func current_pet() -> RocoEdgeCombatInspectorPet:
	return _pet


## Read-only view of the cell's loaded portrait texture so the combat digest
## shares the exact GPU texture owned by the inspector instead of duplicating it.
func portrait_texture() -> Texture2D:
	return _portrait.texture if _portrait != null and _portrait.has_loaded_artwork() else null


func _on_portrait_load_finished() -> void:
	portrait_loaded.emit(self)


## The hovered skill, if any. The desktop tooltip owner uses it to key the
## community lookup from typed facts instead of re-parsing the tooltip body.
func current_skill() -> RocoEdgeCombatInspectorSkill:
	if _hover_kind != Hover.SKILL or _pet == null: return null
	return skill_at(_hover_index)


func skill_at(index: int) -> RocoEdgeCombatInspectorSkill:
	if _pet == null: return null
	return _skill_in_slot(_pet.skills(), index)


## The hovered custom mark, if any. Its typed property set supplies the
## tooltip's absorbed icons without re-deriving the mechanic in the view.
func current_mark() -> RocoEdgeCombatReadMark:
	if _hover_kind != Hover.MARK or _hover_control == null: return null
	var icon := _hover_control as RocoEdgeCombatMarkIcon
	return icon.mark if icon != null else null


## Rebuild the skill body with a source override. The PP is the same effective
## value the hover used, including a replay click's committed overrides.
func skill_tooltip_body(description := "", notice := "") -> String:
	return skill_tooltip_body_for(_hover_index, description, notice)


func skill_tooltip_body_for(index: int, description := "", notice := "") -> String:
	var skill := skill_at(index)
	if skill == null: return ""
	return RocoEdgeCombatInspectorContent.skill_description_with_pp(skill, _pp_skill_pair(skill), description, notice)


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


## Rebuild the same title/body payload used for hover/click details from the
## cell's current live facts. The docked detail owner calls this after roster
## or replay updates so a pinned detail never stays on click-time values.
func detail_payload(control: Control, kind: int, index: int) -> PackedStringArray:
	return _build_detail_text(control, kind, index)


func _build_detail_text(control: Control, kind: int, index: int) -> PackedStringArray:
	if _pet == null or control == null or not control.is_visible_in_tree():
		return PackedStringArray()
	var title := ""
	var description := ""
	match kind:
		Hover.PET:
			title = RocoEdgeCombatInspectorContent.pet_title(_pet)
			description = RocoEdgeCombatInspectorContent.pet_description(
				_pet, _pet.current_hp(), _pp_projection())
		Hover.SKILL:
			var skill := skill_at(index)
			if skill == null:
				return PackedStringArray()
			title = skill.display_name()
			description = RocoEdgeCombatInspectorContent.skill_description_with_pp(
				skill, _pp_skill_pair(skill))
		Hover.EQUIPMENT:
			var equipment := _pet.equipment(index)
			title = equipment.display_name() if equipment != null else "无%s" % ["武器", "防具", "饰品"][index]
			description = equipment.effect_summary() if equipment != null else "当前装备位为空。"
		Hover.BLOODLINE:
			var bloodline := _pet.bloodline()
			if bloodline == null: return PackedStringArray()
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
			if icon == null:
				return PackedStringArray()
			if icon.is_overflow_badge():
				title = "全部标记（共 %d 项）" % icon.overflow_marks.size()
				description = RocoEdgeCombatInspectorContent.mark_overflow_summary(icon.overflow_marks)
			elif icon.mark != null:
				title = icon.mark.name()
				description = RocoEdgeCombatInspectorContent.mark_description(icon.mark)
			else:
				return PackedStringArray()
		Hover.HEALER:
			return _healer.tooltip_payload()
		Hover.SHIELD:
			return _shield.tooltip_payload()
		_: return PackedStringArray()
	return PackedStringArray([title, description])


func healer_view() -> HealerView:
	return _healer


func _emit_click_detail(control: Control, kind: Hover, index: int) -> bool:
	var payload := _build_detail_text(control, kind, index)
	if payload.size() < 2:
		return false
	detail_clicked.emit(payload[0], payload[1], control.get_global_rect(), int(kind), index, control)
	return true


func _emit_hover() -> void:
	if _pet == null or _hover_control == null or not _hover_control.is_visible_in_tree():
		clear_interaction()
		return
	var payload := _build_detail_text(_hover_control, _hover_kind, _hover_index)
	if payload.size() < 2:
		if _hover_kind in [Hover.SKILL, Hover.MARK]:
			clear_interaction()
		return
	tooltip_requested.emit(payload[0], payload[1], _hover_control.get_global_rect())
