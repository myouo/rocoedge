extends Control
class_name RocoEdgeCombatPropertyTips

## The official propertTip component selects frame N by the property ID N.
## Frame zero is the authored default and is not shown without a property ID.

var _current_id := -1


func show_property(property_id: int) -> bool:
	if property_id < 1 or property_id > 21:
		hide_property()
		return false
	if property_id != _current_id:
		if _current_id >= 0:
			var prior := get_node_or_null("Tip%03d" % _current_id) as Control
			if prior != null:
				prior.visible = false
		var next := get_node_or_null("Tip%03d" % property_id) as Control
		if next == null:
			hide_property()
			return false
		next.visible = true
		_current_id = property_id
	visible = true
	return true


func hide_property() -> void:
	if _current_id >= 0:
		var shown := get_node_or_null("Tip%03d" % _current_id) as Control
		if shown != null:
			shown.visible = false
	_current_id = -1
	visible = false


func current_property_id() -> int:
	return _current_id
