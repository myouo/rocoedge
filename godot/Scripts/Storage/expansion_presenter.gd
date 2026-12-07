extends RefCounted
class_name RocoEdgeOfficialStorageExpansionPresenter


## Renders the expansion quote. Capacity, price tiers, stored count and VIP state stay
## behind callables; the root keeps every host command.
var _view: RocoEdgeOfficialStorageSceneBindings.Expansion
var _available_capacity: Callable
var _capacity: Callable
var _stored_count: Callable
var _price: Callable
var _session_is_vip: Callable


func _init(
	view: RocoEdgeOfficialStorageSceneBindings.Expansion,
	available_capacity: Callable,
	capacity: Callable,
	stored_count: Callable,
	price: Callable,
	session_is_vip: Callable
) -> void:
	_view = view
	_available_capacity = available_capacity
	_capacity = capacity
	_stored_count = stored_count
	_price = price
	_session_is_vip = session_is_vip


func maximum() -> int:
	return maxi(1, mini(200, int(_available_capacity.call())))


func render() -> void:
	if _view == null or _view.panel == null or _view.count == null:
		return
	var maximum := maximum()
	var count := clampi(int(_view.count.text) if _view.count.text.is_valid_int() else 1, 1, maximum)
	if _view.count.text != str(count):
		_view.count.text = str(count)
	var capacity := int(_capacity.call())
	var normal_price := int(_price.call(count, false))
	var vip_price := int(_price.call(count, true))
	var actual_price := vip_price if bool(_session_is_vip.call()) else normal_price
	var fields := _view.fields
	if fields.capacity != null: fields.capacity.text = "%d/%d" % [int(_stored_count.call()), capacity]
	if fields.normal_price != null: fields.normal_price.text = str(normal_price)
	if fields.vip_price != null: fields.vip_price.text = str(vip_price)
	if fields.actual_price != null: fields.actual_price.text = str(actual_price)
	if fields.count_suffix != null: fields.count_suffix.text = "+%d" % count
