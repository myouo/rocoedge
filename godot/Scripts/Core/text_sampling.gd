class_name RocoEdgeTextSampling
extends RefCounted

## Window-derived controls (PopupMenu, PopupPanel, Dialogs, and the popups owned
## by OptionButton or MenuButton) never inherit CanvasItem.oversampling_with_scale.
## Opt their own Window (and the host root Window for native tooltip_text popups)
## into font oversampling when the subtree belongs to an Edge tool surface. Never
## call this for an official game subtree: that would change in-game popup text
## independently of the tool-layer boundary.


static func enable_host_window(node: Node) -> void:
	var host_window := node.get_viewport() as Window
	if host_window != null:
		host_window.set_use_font_oversampling(true)


static func enable_window_popups(root: Node) -> void:
	enable_host_window(root)
	for node: Node in root.find_children("*", "OptionButton", true, false):
		var option := node as OptionButton
		if option != null:
			option.get_popup().set_use_font_oversampling(true)
	for node: Node in root.find_children("*", "MenuButton", true, false):
		var menu := node as MenuButton
		if menu != null:
			menu.get_popup().set_use_font_oversampling(true)
	for node: Node in root.find_children("*", "Window", true, false):
		var popup := node as Window
		if popup != null:
			popup.set_use_font_oversampling(true)
