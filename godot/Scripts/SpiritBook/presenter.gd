extends RefCounted
class_name RocoEdgeSpiritBookPresenter


## The 图鉴 drawing layer: it writes species records and marks into the nodes
## `RocoEdgeSpiritBookSceneBindings` collected. It reads no host, sends no request and keeps no
## window state; the window hands it the page, the selection and four lookups into its own
## records -- the mark, the family mark, the definition and whether an id is a skin.

## `RadarPic.as` plots six axes 60 degrees apart on `MAX_LENGTH`, each one the species' own
## statistic over 200. The sixth vertex reads 速度 a second time -- the client never plots
## 物防, which is the one statistic with no axis -- and the axis captions the frame carries
## (物攻 at the top left round to 精力 at the bottom right) match the order below, which is
## `stats()`'s own.
const RADAR_RADIUS := 48.0
const RADAR_MAX_STAT := 200.0


## One radar vertex: the unit direction the client draws it toward and the statistic it plots.
## The sixth vertex points the same way as the fourth but reads 速度 a second time -- the client
## never plots 物防, which is the one statistic with no axis.
class RadarAxis:
	var direction: Vector2
	var stat: int

	func _init(axis_direction: Vector2, axis_stat: int) -> void:
		direction = axis_direction
		stat = axis_stat


static func _axis(direction: Vector2, stat: int) -> RadarAxis:
	return RadarAxis.new(direction, stat)


## The display facts derived from one owned-state enum. `Unsupported` stays an explicit
## diagnostic instead of falling into 未遇见 or any owned face.
class StateFace:
	var blind := false
	var met := false
	var owned := false
	var gray := false
	var unsupported := false

static func _face(spirit_id: int, state: int) -> StateFace:
	var face := StateFace.new()
	match state:
		RocoEdgeSpiritBookOwnership.STATE_UNKNOWN:
			face.blind = spirit_id > 0
			face.gray = true
		RocoEdgeSpiritBookOwnership.STATE_FOUND:
			face.met = true
			face.gray = true
		RocoEdgeSpiritBookOwnership.STATE_CAUGHT:
			face.met = true
			face.owned = true
		RocoEdgeSpiritBookOwnership.STATE_RELEASED:
			face.met = true
			face.owned = true
			face.gray = true
		RocoEdgeSpiritBookOwnership.STATE_UNSUPPORTED:
			push_warning("图鉴：物种 %d 的拥有状态不受支持" % spirit_id)
			face.gray = true
			face.unsupported = true
		_:
			push_warning("图鉴：物种 %d 返回未知拥有状态码 %d" % [spirit_id, state])
			face.gray = true
			face.unsupported = true
	return face


## The window's records, read through callables so the drawing layer never holds the host.
class Lookup:
	var state: Callable
	var icon_state: Callable
	var definition: Callable
	var is_skin: Callable


var _view: RocoEdgeSpiritBookSceneBindings
var _lookup: Lookup
var _axes: Array[RadarAxis] = [
	_axis(Vector2(-0.5000000000000001, -0.8660254037844386), 0),
	_axis(Vector2(0.5000000000000001, -0.8660254037844386), 1),
	_axis(Vector2(1.0, 0.0), 2),
	_axis(Vector2(0.5000000000000001, 0.8660254037844386), 3),
	_axis(Vector2(-0.5000000000000001, 0.8660254037844386), 4),
	_axis(Vector2(-1.0, 0.0), 4),
]


func _init(view: RocoEdgeSpiritBookSceneBindings, lookup: Lookup) -> void:
	_view = view
	_lookup = lookup


## The rail's four books: each owns a title, a selected-tab banner and a tab label, and opening
## one toggles `visible` on all three rather than rewriting the tree.
func show_tabs(chosen: int) -> void:
	for index in range(_view.tabs.size()):
		var open := index == chosen
		_view.tabs[index].title.visible = open
		_view.tabs[index].selected.visible = open
		_view.tabs[index].label.visible = open


## Which page is showing and how many there are. The arrows dim at the ends rather than
## disappearing, which is the client's own `btn.prev.enabled` / `btn.next.enabled`.
func render_page(page: int, page_count: int) -> void:
	_view.pager.show_arrows(page > 0, page + 1 < page_count)
	_view.pager.page.text = "%d/%d" % [page + 1, page_count] if page_count > 0 else ""


## Fill the grid from the page the host answered with, one slot per entry. A short page
## clears the slots it does not cover rather than leaving the previous page's art behind it.
func render_cards(entries: Array[RocoEdgeSpiritBookEntry]) -> void:
	for index in range(_view.cards.size()):
		var card := _view.cards[index]
		var entry := entries[index] if index < entries.size() else null
		var spirit_id := int(entry.id()) if entry != null else 0
		var page_name := str(entry.name()) if entry != null else ""
		var state := _icon_state(spirit_id) if spirit_id > 0 \
			else RocoEdgeSpiritBookOwnership.STATE_UNKNOWN
		var face := _face(spirit_id, state)
		card.icon.load_spirit_icon(spirit_id)
		if card.name != null:
			if face.unsupported:
				card.name.text = "未知状态"
			else:
				card.name.text = "未知宠物" if face.blind else page_name
		_set_gray(card, spirit_id > 0 and not _is_skin(spirit_id) and face.gray)
		if card.unseen != null:
			card.unseen.visible = face.blind
		# The corner mark is the frame's NEW sticker. The client picks between its `HotUI` and
		# `NewUI` by the species' own `des.state`, which is a config attribute this deployment
		# does not carry either; the page's own mark carries the same closed set the host
		# projects.
		if card.new_mark != null:
			if entry == null:
				card.new_mark.visible = false
			else:
				match entry.state():
					RocoEdgeSpiritBookEntry.MARK_NORMAL:
						card.new_mark.visible = false
					RocoEdgeSpiritBookEntry.MARK_HOT, RocoEdgeSpiritBookEntry.MARK_NEW:
						card.new_mark.visible = true
					RocoEdgeSpiritBookEntry.MARK_UNSUPPORTED:
						push_warning("图鉴：物种 %d 的页面标记不受支持" % spirit_id)
						card.new_mark.visible = false
					_:
						push_warning("图鉴：物种 %d 返回未知页面标记 %d" % [
							spirit_id, int(entry.state())
						])
						card.new_mark.visible = false
		if card.hit != null:
			RocoEdgeOfficialTextureButton.set_disabled_state(card.hit, spirit_id <= 0)


func render_owner(nickname: String, owned_line: String) -> void:
	# An unknown player is not a blank line: both callers can reach here before the
	# role detail or the mark reply exists, and the authored plate has no empty state.
	_view.detail.owner.text = nickname if not nickname.strip_edges().is_empty() else "未知"
	_view.detail.owned.text = owned_line if not owned_line.strip_edges().is_empty() else "未知"


## The right-hand page, for one species. Everything on it is that species' own record, its own
## family, and the player's own mark on it: `SpiritDetailInfoUI.currentDes` is the same set of
## slots, in the same order, off the same three sources.
func render_detail(entry: RocoEdgeSpiritBookEntry) -> void:
	var selected := int(entry.id()) if entry != null else 0
	var selected_name := str(entry.name()) if entry != null else ""
	var definition := _definition(selected)
	var known := definition != null and int(definition.status()) == RocoEdgePetDefinition.FOUND
	var state := _state(selected) if selected > 0 \
		else RocoEdgeSpiritBookOwnership.STATE_UNKNOWN
	var face := _face(selected, state)
	var met := selected > 0 and face.met
	var owned := selected > 0 and face.owned
	var name := selected_name
	var features := PackedInt32Array()
	var stats := PackedInt32Array()
	var height_text := "--m"
	var weight_text := "--kg"
	var form_text := ""
	var description_text := "--"
	var root := 0
	if known:
		var raw_name: Variant = definition.name()
		if raw_name is String:
			name = str(raw_name)
		else:
			push_warning("图鉴：物种 %d 缺少名称，使用列表名" % selected)
		var raw_features: Variant = definition.features()
		if raw_features is PackedInt32Array:
			features = raw_features
		else:
			push_warning("图鉴：物种 %d 缺少元素列表，使用空列表" % selected)
		if met:
			var raw_stats: Variant = definition.stats()
			if raw_stats is PackedInt32Array:
				stats = raw_stats
			else:
				push_warning("图鉴：物种 %d 缺少种族值，使用空列表" % selected)
			height_text = str(definition.height())
			weight_text = str(definition.weight())
			description_text = str(definition.description())
		if not owned:
			form_text = "     " + str(definition.get_form())
		var first_value: Variant = definition.first_id()
		if typeof(first_value) == TYPE_INT:
			root = int(first_value)
		else:
			push_warning("图鉴：物种 %d 缺少首形态编号" % selected)
	elif definition != null:
		push_warning("图鉴：物种 %d 的资料不可用，使用占位内容" % selected)
	_view.detail.name.text = "%d %s" % [selected, name] if selected > 0 else ""
	for index in range(_view.properties.size()):
		# A species has fewer elements than the frame has badges, and the client blanks the
		# rest of them (`gotoAndStop(totalFrames)`) rather than repeating the first.
		_view.properties[index].load_property_icon(
			int(features[index]) if index < features.size() else 0)
	_render_radar(stats)
	# The three lines the client blanks for a species the player has not met, and the two it
	# blanks for one they have not got: height and weight are the record's, while the way to
	# get the species is only worth reading once there is still a way to.
	_view.detail.height.text = height_text
	_view.detail.weight.text = weight_text
	_view.detail.form.text = form_text
	_view.detail.description.text = description_text
	_render_portrait(selected, known and met)
	# 该组宠物尚未遇见: the client shows its own caption and "?" where the portrait would be when
	# no form of the species' family has been met, which is `getIconState` of the family's
	# first form rather than of the species itself.
	var family_state := _icon_state(root) if root > 0 \
		else RocoEdgeSpiritBookOwnership.STATE_UNKNOWN
	var unmet := root > 0 and _face(root, family_state).blind
	_view.detail.all_unknown.visible = unmet
	_view.detail.unseen_portrait.visible = unmet
	render_chain(root if root > 0 else selected, selected)


func _render_portrait(selected: int, shown: bool) -> void:
	if _view.portrait == null:
		return
	# The window may be showing a page whose first entry is a species the player has not met,
	# in which case there is nothing for the portrait to place and the "?" plate stands there.
	if _view.portrait.visible != shown:
		_view.portrait.visible = shown
	_view.portrait.show_pet(selected if shown else 0)
	_view.detail.unfind.visible = not shown


## The radar is a filled hexagon over the plate's own grid, so it is drawn rather than
## authored: the two nodes are the `beginFill` and the `lineStyle` half of `RadarPic.as`, and
## their points are the only thing that changes with the species.
func _render_radar(stats: PackedInt32Array) -> void:
	if _view.radar_polygon == null or _view.radar_outline == null:
		return
	var points := PackedVector2Array()
	if stats.size() > 0:
		for axis: RadarAxis in _axes:
			# Every number `RadarPic` keeps is an `int`, and it keeps the axis length in one
			# before it uses it -- `_loc4_ = wg / 200 * 48` -- so the client truncates the
			# radius as well as the vertex. Drawing the untruncated shape would be this
			# window's own idea of the species rather than the one the client drew, off by a
			# unit or two that no reading of the numbers would explain.
			var length := float(int(
				RADAR_RADIUS * mini(int(stats[axis.stat]), int(RADAR_MAX_STAT))
				/ RADAR_MAX_STAT))
			points.append(Vector2(
				float(int(axis.direction.x * length)),
				float(int(axis.direction.y * length))
			))
	_view.radar_polygon.polygon = points
	_view.radar_outline.points = points


## The evolution chain. The scene authors a field of slots; this places the ones the family
## uses and hides the rest, so a family of two leaves the field looking as empty as it is.
func render_chain(root_id: int, selected: int) -> void:
	var runs := RocoEdgeSpiritBookChain.runs(root_id, _targets)
	var main := runs.main
	var branches := runs.branches
	var level := main.size()
	for branch: PackedInt32Array in branches:
		level = maxi(level, main.size() + branch.size())
	var width := RocoEdgeSpiritBookChain.LINK_SLOT * level \
		+ RocoEdgeSpiritBookChain.LINK_GUTTER * maxi(level - 1, 0)
	var x_start := (
		RocoEdgeSpiritBookChain.LINK_FIELD_WIDTH - width
		+ RocoEdgeSpiritBookChain.LINK_SLOT
	) / 2.0 - 10.0
	if _view.selected_ring != null:
		_view.selected_ring.visible = false
	for index in range(_view.main_steps.size()):
		var step := _view.main_steps[index]
		var used := index < main.size()
		step.node.visible = used
		if used:
			_place_step(step, Vector2(
				x_start + index * RocoEdgeSpiritBookChain.LINK_PITCH,
				RocoEdgeSpiritBookChain.LINK_MAIN_Y
			), int(main[index]), selected)
	var fork_x := x_start + main.size() * RocoEdgeSpiritBookChain.LINK_PITCH
	var rows := branches.size()
	for row in range(_view.branch_rows.size()):
		var used_row := row < rows
		var row_y := RocoEdgeSpiritBookChain.branch_row_origin(row, rows) \
			- RocoEdgeSpiritBookChain.LINK_BRANCH_INSET
		for column in range(_view.branch_rows[row].cells.size()):
			var step := _view.branch_rows[row].cells[column]
			var used := used_row and column < branches[row].size()
			step.node.visible = used
			if used:
				_place_step(step, Vector2(
					fork_x + column * RocoEdgeSpiritBookChain.LINK_PITCH, row_y
				), int(branches[row][column]), selected)
	# The elbow that ties a fork's rows together is only drawn when there is more than one row
	# to tie: `ComplexLink` checks `_loc3_ > 1` before it draws at all.
	if _view.connector != null:
		_view.connector.visible = rows > 1
		if rows > 1:
			_view.connector.position = Vector2(
				fork_x + RocoEdgeSpiritBookChain.LINK_CONNECTOR_X,
				RocoEdgeSpiritBookChain.branch_row_origin(0, rows)
					- RocoEdgeSpiritBookChain.LINK_BRANCH_INSET - 10.0
			)
			_view.connector.points = PackedVector2Array([
				Vector2.ZERO,
				Vector2(0.0, (rows - 1) * (
					RocoEdgeSpiritBookChain.LINK_FIELD_HEIGHT / (rows + 1))),
			])


## One step of the chain, from the player's own mark on that species. A species nobody in the
## family has met is the "?" sticker over an empty slot; a met one draws its icon, grey while
## it is only met and in colour once it is or was the player's. The selected species carries
## the ring, which is the client's own `SelectFilter` glint.
func _place_step(step: RocoEdgeSpiritBookSceneBindings.Step, spot: Vector2,
		spirit_id: int, selected: int) -> void:
	step.node.position = spot
	var state := _state(spirit_id)
	var face := _face(spirit_id, state)
	var met := face.met
	if step.plate != null:
		step.plate.visible = met
	if step.unknown != null:
		step.unknown.visible = not met
	if step.ball != null:
		step.ball.visible = state == RocoEdgeSpiritBookOwnership.STATE_CAUGHT
	if step.icon != null:
		step.icon.visible = met
		if met:
			step.icon.load_spirit_icon(spirit_id)
		else:
			step.icon.show_local(null)
		# `LinkItemIcon.setDes` greys by the mark, not by `getIconState`: a species the
		# player only met is grey, and one they own or released is not.
		var step_gray := state == RocoEdgeSpiritBookOwnership.STATE_FOUND
		var step_material: Material = RocoEdgeOfficialNodes.gray_material() if step_gray else null
		if step.icon.material != step_material:
			step.icon.material = step_material
	if _view.selected_ring != null and spirit_id == selected:
		_view.selected_ring.position = spot
		_view.selected_ring.visible = true
	step.node.tooltip_text = _step_tooltip(spirit_id, state)


func _step_tooltip(spirit_id: int, state: int) -> String:
	var definition := _definition(spirit_id)
	var name := "未知宠物"
	if definition == null or int(definition.status()) != RocoEdgePetDefinition.FOUND:
		push_warning("图鉴：物种 %d 的资料不可用，使用占位名称" % spirit_id)
	else:
		var raw_name: Variant = definition.name()
		if raw_name is String and not str(raw_name).is_empty():
			name = str(raw_name)
		else:
			push_warning("图鉴：物种 %d 缺少可用名称，使用占位名称" % spirit_id)
	if _face(spirit_id, state).unsupported:
		return "%s\n状态不受支持" % name
	match state:
		RocoEdgeSpiritBookOwnership.STATE_UNKNOWN:
			return "%s\n尚未遇见" % name
		RocoEdgeSpiritBookOwnership.STATE_FOUND:
			return "%s\n尚未拥有" % name
		RocoEdgeSpiritBookOwnership.STATE_CAUGHT:
			return "%s\n已拥有" % name
		RocoEdgeSpiritBookOwnership.STATE_RELEASED:
			return "%s\n曾经拥有" % name
		RocoEdgeSpiritBookOwnership.STATE_UNSUPPORTED:
			return "%s\n状态不受支持" % name
		_:
			return "%s\n状态不受支持" % name


## The card's greyscale is a material on its icon, the same one the storage grid paints with.
## The name plate has no material of its own: it is white ink on the ribbon, and a grey
## filter over white ink is the identity, so painting the ink grey would do nothing.
static func _set_gray(card: RocoEdgeSpiritBookSceneBindings.Card, gray: bool) -> void:
	var applied: Material = RocoEdgeOfficialNodes.gray_material() if gray else null
	if card.icon.material != applied:
		card.icon.material = applied


## `DataProxy.getIconState`'s answer for one species; the root owns the mark table.
func _icon_state(spirit_id: int) -> int:
	return int(_lookup.icon_state.call(spirit_id))


func _state(spirit_id: int) -> int:
	return int(_lookup.state.call(spirit_id))


func _is_skin(spirit_id: int) -> bool:
	return bool(_lookup.is_skin.call(spirit_id))


func _definition(spirit_id: int) -> RefCounted:
	return _lookup.definition.call(spirit_id) as RefCounted


func _targets(spirit_id: int) -> Array[int]:
	var definition := _definition(spirit_id)
	if definition == null:
		return []
	if int(definition.status()) != RocoEdgePetDefinition.FOUND:
		push_warning("图鉴：物种 %d 的资料不可用，无法读取进化目标" % spirit_id)
		return []
	var raw_targets: Variant = definition.evolution_to_ids()
	if not (raw_targets is PackedInt32Array):
		push_warning("图鉴：物种 %d 缺少进化目标列表" % spirit_id)
		return []
	var evolution: PackedInt32Array = raw_targets
	var targets: Array[int] = []
	for target: int in evolution:
		if int(target) > 0:
			targets.append(int(target))
	return targets
