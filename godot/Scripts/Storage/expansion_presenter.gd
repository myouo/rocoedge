extends RefCounted
class_name RocoEdgeOfficialStorageExpansionPresenter


## Renders the expansion quote. Capacity, price tiers, stored count and VIP state stay
## behind callables; the root keeps every host command.
var _view: RocoEdgeOfficialStorageSceneBindings.Expansion
var _available_capacity: Callable
var _capacity: Callable
var _stored_count: Callable
var _price: Callable
var _max_count: Callable
var _session_is_vip: Callable
var _error_text := ""


func _init(
	view: RocoEdgeOfficialStorageSceneBindings.Expansion,
	available_capacity: Callable,
	capacity: Callable,
	stored_count: Callable,
	price: Callable,
	max_count: Callable,
	session_is_vip: Callable
) -> void:
	_view = view
	_available_capacity = available_capacity
	_capacity = capacity
	_stored_count = stored_count
	_price = price
	_max_count = max_count
	_session_is_vip = session_is_vip


func error_text() -> String:
	return _error_text


func _int_result(result: RocoEdgeStorageExpansionIntResult) -> int:
	if result == null:
		_error_text = "仓库扩容规则不可用。"
		return -1
	if result.has_error():
		_error_text = str(result.error().message())
		return -1
	return int(result.value())


func _clear_prices() -> void:
	var fields := _view.fields
	if fields.normal_price != null: fields.normal_price.text = ""
	if fields.vip_price != null: fields.vip_price.text = ""
	if fields.actual_price != null: fields.actual_price.text = ""
	if fields.count_suffix != null: fields.count_suffix.text = ""


func _render_capacity() -> void:
	if _view.fields.capacity != null:
		_view.fields.capacity.text = "%d/%d" % [int(_stored_count.call()), int(_capacity.call())]


func maximum() -> int:
	_error_text = ""
	var result := _max_count.call(int(_available_capacity.call())) as RocoEdgeStorageExpansionIntResult
	return _int_result(result)


func render() -> void:
	_error_text = ""
	if _view == null or _view.panel == null or _view.count == null:
		return
	var max_result := _max_count.call(int(_available_capacity.call())) as RocoEdgeStorageExpansionIntResult
	var maximum := _int_result(max_result)
	if maximum < 0:
		_view.count.text = "0"
		_render_capacity()
		_clear_prices()
		return
	_render_capacity()
	if maximum == 0:
		_view.count.text = "0"
		_clear_prices()
		return
	var count := clampi(int(_view.count.text) if _view.count.text.is_valid_int() else 1, 1, maximum)
	if _view.count.text != str(count):
		_view.count.text = str(count)
	var normal_result := _price.call(count, false) as RocoEdgeStorageExpansionIntResult
	var normal_price := _int_result(normal_result)
	if normal_price < 0:
		_clear_prices()
		return
	var vip_result := _price.call(count, true) as RocoEdgeStorageExpansionIntResult
	var vip_price := _int_result(vip_result)
	if vip_price < 0:
		_clear_prices()
		return
	var actual_price := vip_price if bool(_session_is_vip.call()) else normal_price
	var fields := _view.fields
	if fields.normal_price != null: fields.normal_price.text = str(normal_price)
	if fields.vip_price != null: fields.vip_price.text = str(vip_price)
	if fields.actual_price != null: fields.actual_price.text = str(actual_price)
	if fields.count_suffix != null: fields.count_suffix.text = "+%d" % count
