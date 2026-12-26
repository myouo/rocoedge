extends RocoEdgeSpiritBookPort
class_name RocoEdgeSpiritBookHostAdapter

## The production side of the 图鉴 port: the one place that connects the extension's spirit-book
## signals and maps the window's queries onto the host. The connections go through
## `RocoEdgeHostBinding`, as every direct host seam does, so a reply that lands after the account
## or view moved on is dropped instead of drawn. `detach` is what a rebind or unbind calls.

var _host: RocoEdgeRuntimeHost = null
var _binding := RocoEdgeHostBinding.new()


func _init(host: RocoEdgeRuntimeHost) -> void:
	_host = host
	_binding.connect_to(host, &"spirit_book_states_ready", _on_states_ready)
	_binding.connect_to(host, &"role_detail_ready", _on_role_detail_ready)
	_binding.connect_to(host, &"session_command_failed", _on_session_command_failed)


func detach() -> void:
	if _host == null:
		return
	_binding.disconnect_all()
	_host = null


func assets() -> Object:
	return _host


func spirit_book_page(book_id: int, page: int, page_size: int) -> RefCounted:
	return _host.spirit_book_page(book_id, page, page_size)


func account_role_detail_available() -> bool:
	return _host.account_role_detail_available()


func account_role_detail() -> RefCounted:
	return _host.account_role_detail()


func spirit_book_states_pending() -> bool:
	return _host.spirit_book_states_pending()


func query_spirit_book_states() -> bool:
	return _host.query_spirit_book_states()


func pet_definition(spirit_id: int) -> RefCounted:
	return _host.pet_definition(spirit_id)


# --- replies -----------------------------------------------------------------


func _on_states_ready(ownership: RocoEdgeSpiritBookOwnership) -> void:
	spirit_book_states_ready.emit(ownership)


func _on_role_detail_ready(detail: RocoEdgeRoleDetail) -> void:
	role_detail_ready.emit(detail)


func _on_session_command_failed(_request_id: int, operation: int, error: RocoEdgeRuntimeError) -> void:
	if operation != RocoEdgeRequestOperation.SPIRIT_BOOK_QUERY_STATES:
		return
	var detail := error.message() if error != null else ""
	spirit_book_states_failed.emit(detail)
