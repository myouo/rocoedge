extends RefCounted
class_name RocoEdgeOfficialUiLabel

const FONT_PATH := "res://Assets/Official/Fonts/FZY4JW.ttf"
const FONT: Font = preload(FONT_PATH)

static func font() -> Font:
	return FONT


## Packed colours are archive numbers, and callers may hand them over as JSON values.
static func packed_color(value: Variant) -> Color:
	var packed := int(value)
	return Color(
		float(packed & 255) / 255.0,
		float((packed >> 8) & 255) / 255.0,
		float((packed >> 16) & 255) / 255.0,
		float((packed >> 24) & 255) / 255.0
	)
