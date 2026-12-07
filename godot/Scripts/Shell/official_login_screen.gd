extends RocoEdgeOfficialShellScreen
class_name RocoEdgeOfficialLoginScreen

## The login page: the message panel and the two states of the login button that the
## connection state drives. Everything else on the scene is the base's shared chrome.

var _message_background: TextureRect


func _page_key() -> String:
	return "Login"


func _shows_status() -> bool:
	return true


func _bind_page() -> void:
	_message_background = $LoginMessageBackground


func _apply_page(snapshot: RocoEdgeOfficialShellSnapshot) -> void:
	var page := snapshot.page
	var conflict := page == RocoEdgeOfficialShellSnapshot.Page.ONLINE_CONFLICT
	var message := snapshot.busy or conflict or not _status.text.begins_with("导入")
	_message_background.visible = message
	_status.visible = message
	_status.add_theme_color_override("font_color", Color(0.85, 0.97, 1))
	var login: BaseButton = _find_binding("Login")
	if login != null:
		login.position = Vector2(460, 597.5) if conflict else Vector2(648, 597.5)
	var cancel: BaseButton = _find_binding("CancelOnline")
	if cancel != null:
		cancel.position = Vector2(900, 597.5)
