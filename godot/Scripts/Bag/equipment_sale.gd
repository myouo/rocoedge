extends RefCounted
class_name RocoEdgeBagEquipmentSale


## 装备出售的待决状态：安全码探测只认一个装备键，仓库出售则把待售装备和安全码
## 一起带到确认框。确认框和宿主请求仍由 `official_bag.gd` 编排。

var _probe_key := ""
var _pending_stored_sale: RocoEdgeStoredEquipment
var _pending_stored_safe_code := ""


## 同一件装备的探测还在路上时不要重发；其它情况（包括换了装备）都开启新探测。
func begin_probe(key: String, probe_pending: bool) -> bool:
	if _probe_key == key and probe_pending:
		return false
	_probe_key = key
	return true


func probe_matches(key: String) -> bool:
	return not _probe_key.is_empty() and _probe_key == key


func has_probe() -> bool:
	return not _probe_key.is_empty()


func clear_probe() -> void:
	_probe_key = ""


func begin_stored_sale(equipment: RocoEdgeStoredEquipment, safe_code: String) -> void:
	_pending_stored_sale = equipment
	_pending_stored_safe_code = safe_code


func pending_stored_sale() -> RocoEdgeStoredEquipment:
	return _pending_stored_sale


func pending_stored_safe_code() -> String:
	return _pending_stored_safe_code


func reset() -> void:
	_probe_key = ""
	_pending_stored_sale = null
	_pending_stored_safe_code = ""
