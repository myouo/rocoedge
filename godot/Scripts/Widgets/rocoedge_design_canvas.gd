extends RefCounted
class_name RocoEdgeDesignCanvas

## The archived H5 screens are laid out at one fixed size and letterboxed into whatever the
## window gives them. Four views did that with their own copy of the same four lines, and each
## also declared that size for itself: the same two numbers written down in four files.
##
## The copies agreed, so nothing here is a bug being fixed. It is the same two numbers no longer
## having four places to drift apart — and the drift would be quiet, because each view only
## letterboxes its own canvas, so the day one of them stopped matching the others the screens
## would simply stop lining up with each other and with the pointer targets the generators
## computed against 1600x900.
##
## Three of the four call sites were byte-identical. The fourth, `RocoEdgeCombatStage`, is the
## same fit against a narrowed width — the inspector docks over the stage, and the canvas has to
## letterbox into what is left of it — so the available size is a parameter rather than read
## from `Control.size` inside.

## The design space every archived screen is authored in. Public because the callers also clamp
## their tooltips and popup menus against it; those reads are why this is not private to `fit()`.
const SIZE := Vector2(1600, 900)


## Scales `canvas` to fit `available` without distortion and centres it there.
##
## A null canvas is a no-op rather than an error: the views connect this to `resized` from
## `_ready()`, and the canvas is an `@onready` node that a fixture assembling the view by hand
## may never have given them.
static func fit(canvas: Control, available: Vector2) -> void:
	if canvas == null:
		return
	var factor := minf(available.x / SIZE.x, available.y / SIZE.y)
	canvas.scale = Vector2.ONE * factor
	canvas.position = (available - SIZE * factor) / 2.0
