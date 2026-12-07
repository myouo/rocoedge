extends Control
class_name RocoEdgeDesktopBattlePreparation

signal preset_selected(index: int)
signal page_changed(delta: int)
signal mode_changed(enabled: bool)
signal apply_requested
signal read_requested
signal manage_requested

func _ready() -> void:
	for i: int in range(4):
		(get_node("%%Preset%d" % i) as RocoEdgeMobileQuickChoice).activated.connect(preset_selected.emit.bind(i))
	%Previous.pressed.connect(page_changed.emit.bind(-1))
	%Next.pressed.connect(page_changed.emit.bind(1))
	%Off.pressed.connect(mode_changed.emit.bind(false))
	%On.pressed.connect(mode_changed.emit.bind(true))
	%Apply.pressed.connect(apply_requested.emit)
	%Reload.pressed.connect(read_requested.emit)
	%Manage.pressed.connect(manage_requested.emit)

func show_configuration(presets: Array[RocoEdgeStatePreset], page: int, selected_id: String, enabled: bool, ready: bool, pending: bool, dirty: bool, catalog: RocoEdgeOfficialCatalog, unavailable: Dictionary[String, String]) -> void:
	var pages := maxi(1,ceili(presets.size()/4.0))
	var selected: RocoEdgeStatePreset
	for preset: RocoEdgeStatePreset in presets:
		if preset.id() == selected_id: selected = preset
	var actionable := ready and not pending
	for i: int in range(4):
		var index := page*4+i
		var card := get_node("%%Preset%d" % i) as RocoEdgeMobileQuickChoice
		card.visible = index < presets.size()
		if index < presets.size():
			var preset := presets[index]
			# An inapplicable name anchor is grey but stays selectable so the
			# user can see which preset it is and repair it.
			card.show_choice(StringName(preset.id()),preset.display_name(),"%d 条规则" % preset.rules().size(),preset.id() == selected_id,actionable and not unavailable.has(preset.id()),actionable)
	%Empty.visible = ready and presets.is_empty()
	(%Off as Button).set_pressed_no_signal(not enabled)
	(%On as Button).set_pressed_no_signal(enabled)
	(%Off as Button).disabled = not ready or pending
	(%On as Button).disabled = not ready or pending
	(%Previous as Button).disabled = page == 0
	(%Next as Button).disabled = page+1 >= pages
	%Page.text = "%d / %d" % [page+1,pages]
	%Title.text = selected.display_name() if selected != null else "选择执行预设"
	var lines := PackedStringArray()
	if selected != null:
		for rule: RocoEdgeStateRule in selected.rules(): lines.append(RocoEdgeQuickActionsRules.rule_description(catalog,rule).replace("\n"," · "))
		%Summary.text = "\n".join(lines) if not lines.is_empty() else "当前预设暂无规则，点击「管理预设」进行编辑。"
	else:
		%Summary.text = "从左侧选择一个预设，开启「战后执行」并点击「应用设置」，即可在天梯战后自动执行。"
	var badge := get_node_or_null("BadgeBg") as Panel
	if badge != null:
		var badge_text := badge.get_node("BadgeText") as Label
		if dirty:
			badge.theme_type_variation = &"BadgePending"
			badge_text.theme_type_variation = &"BadgePendingText"
			badge_text.text = "待应用"
		elif enabled and selected != null:
			badge.theme_type_variation = &"BadgeActive"
			badge_text.theme_type_variation = &"BadgeActiveText"
			badge_text.text = "已生效"
		else:
			badge.theme_type_variation = &"BadgeMuted"
			badge_text.theme_type_variation = &"BadgeMutedText"
			badge_text.text = "已关闭"
	(%Apply as Button).disabled = not ready or pending or not dirty or (enabled and selected == null)
	(%Reload as Button).disabled = pending
	(%Manage as Button).disabled = pending

func show_status(message: String) -> void:
	%Status.text = message
	%Status.visible = not message.is_empty()

func retire_input() -> void:
	for i: int in range(4): (get_node("%%Preset%d" % i) as RocoEdgeMobileQuickChoice).retire()
