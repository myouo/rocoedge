extends RefCounted
class_name RocoEdgeOfficialUiLabel

const FONT_PATH := "res://Assets/Official/Fonts/FZY4JW.ttf"
const FONT: Font = preload(FONT_PATH)

static func font() -> Font:
	return FONT
