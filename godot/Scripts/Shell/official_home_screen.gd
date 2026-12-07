extends RocoEdgeOfficialShellScreen
class_name RocoEdgeOfficialHomeScreen

## The home page: the account name, the wallet, the role decorations and the layered avatar
## preview. The scene authors all of them, so their fields live here and nowhere else.

var _avatar_root: Control
var _home_badge: RocoEdgeOfficialHomeDecorations
var _home_vip: TextureRect
var _home_title: Label
var _home_luna: RocoEdgeOfficialHomeDecorations
## The Home screen's top-left currency icons and their numeric labels. The
## series page's own board is transparent there, so the whole row has to be
## hidden together rather than leaving two icons over the series art.
var _home_wallet: Array[Control] = []


func _page_key() -> String:
	return "Home"


func _bind_page() -> void:
	_avatar_root = $AccountAvatar
	_home_badge = $badgeNode
	_home_vip = $vipNode
	_home_title = $tfUserTitle
	_home_luna = $node_luna
	_home_luna.set_luna(false)
	_home_wallet = [$img_money, $img_diamond]


func _bind_page_assets(runtime_host: Variant) -> void:
	if _avatar_root == null:
		return
	for layer in _avatar_root.get_children():
		layer.bind(runtime_host)


func _apply_page(snapshot: RocoEdgeOfficialShellSnapshot) -> void:
	_set_label("AccountName", snapshot.account.display_name)
	if _labels.has("AccountName"):
		_labels.AccountName.add_theme_color_override(
			"font_color", Color.RED if snapshot.account.is_vip else Color.BLACK
		)
	_render_home_profile(snapshot)
	_set_label("Coins", snapshot.wallet.rock_bei.text())
	_set_label("Diamonds", snapshot.wallet.diamonds.text())
	if _labels.has("Coins"):
		_labels.Coins.tooltip_text = snapshot.wallet.rock_bei.tooltip("洛克贝")
	if _labels.has("Diamonds"):
		_labels.Diamonds.tooltip_text = snapshot.wallet.diamonds.tooltip("洛克钻")
	# The series page's own arena background starts transparent at the
	# top-left. The Home screen's currency row would otherwise read through
	# it; the series board is kept and only these labels are hidden. The item
	# pass has already run, so the decision is applied here rather than replayed.
	var wallet_visible := snapshot.page != RocoEdgeOfficialShellSnapshot.Page.SERIES
	if _labels.has("Coins"):
		_labels.Coins.visible = wallet_visible
	if _labels.has("Diamonds"):
		_labels.Diamonds.visible = wallet_visible
	for wallet_part: Control in _home_wallet:
		wallet_part.visible = wallet_visible
	_render_avatar(snapshot.account.role)


func _render_avatar(detail: RocoEdgeOfficialRoleSnapshot) -> void:
	if _avatar_root == null:
		return
	# A frame with no host cannot draw, so it must not remember either: the signature is what
	# tells the next render there is nothing to do, and one recorded on a pass that drew nothing
	# leaves the avatar blank for as long as the player keeps the same look.
	if _host == null:
		return
	var signature := (
		"" if detail == null
		else "%s|%s|%s|%d" % [detail.avatar, detail.dazzle_avatar, detail.dazzle_items, detail.avatar_transform_id]
	)
	if str(_avatar_root.get_meta("signature", "")) == signature:
		return
	_avatar_root.set_meta("signature", signature)
	for child in _avatar_root.get_children():
		child.hide()
		var remote := child as RocoEdgeOfficialRemoteImage
		if remote != null:
			remote.show_local(null)
	if detail == null:
		return
	var layers: Array[RocoEdgeResourceKey] = []
	if detail.dazzle_avatar:
		for seat: int in [14, 9, 6, 3, 1, 2, 0, 8, 4, 12, 13, 7, 17, 15, 16, 5, 10, 11, 19, 23]:
			if seat < detail.dazzle_items.size() and detail.dazzle_items[seat] > 0:
				layers.append(RocoEdgeResourceKey.avatar_dazzle_png(seat, detail.dazzle_items[seat]))
	elif detail.avatar_transform_id > 0:
		layers.append(RocoEdgeResourceKey.avatar_old_png(detail.avatar_transform_id))
	else:
		for seat: int in [5, 7, 9, 4, 3, 8, 1, 2, 6]:
			for item_id: int in detail.avatar:
				if item_id > 0 and ((item_id >> 16) & 15) == seat:
					layers.append(RocoEdgeResourceKey.avatar_old_png(item_id))
	var slots := _avatar_root.get_children()
	if layers.size() > slots.size():
		push_error("Scene-authored avatar layer capacity exceeded")
		return
	for index in range(layers.size()):
		var image := slots[index] as RocoEdgeOfficialRemoteImage
		image.show()
		image.load_key(layers[index])


func _render_home_profile(snapshot: RocoEdgeOfficialShellSnapshot) -> void:
	if _home_badge == null or _home_vip == null or _home_title == null:
		return
	var role := snapshot.account.role
	var badge_id := role.selected_medal if role != null else 0
	_home_badge.set_badge(badge_id)
	var is_vip := snapshot.account.is_vip
	_home_vip.visible = is_vip
	_home_luna.set_luna(is_vip)
	var title_id := role.achieve_id if role != null else 0
	var title_level := role.title_level if role != null else 0
	var title_label := _catalog.achieve_title_label(title_id, title_level)
	_home_title.text = title_label
	_home_title.visible = not title_label.is_empty()
