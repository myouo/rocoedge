extends RefCounted
class_name RocoEdgeCombatFeedbackLayout

## Place a new number below the remaining authored trajectories of this side.
## The AnimationPlayers own motion; this projection runs only on admission.
static func origin(anchor: Vector2, incoming: RocoEdgeCombatNumberFeedback, active: Array[RocoEdgeCombatNumberFeedback]) -> Vector2:
	var y := anchor.y
	for other: RocoEdgeCombatNumberFeedback in active:
		if other == incoming or not other.is_active() or not is_equal_approx(other.position.x, anchor.x): continue
		var duration := minf(incoming.layout_duration(), other.layout_duration())
		var boundaries := incoming.layout_key_times()
		boundaries.append_array(other.layout_key_times())
		# Discrete tracks change at a key; compare both sides of every boundary.
		for boundary: float in boundaries:
			if boundary > duration: continue
			for at: float in [maxf(0.0, boundary - 0.000001), boundary]:
				var bottom: float = other.position.y + other.layout_vertical_bounds(at).y
				var top: float = incoming.layout_vertical_bounds(at).x
				y = maxf(y, bottom - top + incoming.layout_gap)
	return Vector2(anchor.x, y)
