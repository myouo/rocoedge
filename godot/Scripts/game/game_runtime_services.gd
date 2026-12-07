extends RefCounted
class_name RocoEdgeGameRuntimeServices

## Login-owned services the game module uses. Every field is a login-safe class:
## the context must not pull a game view script into the entry's compile graph.

var host: RocoEdgeRuntimeHost
var catalog: RocoEdgeOfficialCatalog
var shell: RocoEdgeOfficialShell
var workspace: RocoEdgeDesktopWorkspace
var session_navigation: RocoEdgeSessionNavigationDialog
var log_panel: RocoEdgeRuntimeLogPanel
var toast: RocoEdgeToolNotification
var deferred_images: RocoEdgeDeferredUiImages
var input_gate: RocoEdgeInputGate


func _init(
	runtime_host: RocoEdgeRuntimeHost,
	official_catalog: RocoEdgeOfficialCatalog,
	official_shell: RocoEdgeOfficialShell,
	desktop_workspace: RocoEdgeDesktopWorkspace,
	navigation_dialog: RocoEdgeSessionNavigationDialog,
	runtime_log_panel: RocoEdgeRuntimeLogPanel,
	tool_notification: RocoEdgeToolNotification,
	ui_images: RocoEdgeDeferredUiImages,
	gate: RocoEdgeInputGate
) -> void:
	host = runtime_host
	catalog = official_catalog
	shell = official_shell
	workspace = desktop_workspace
	session_navigation = navigation_dialog
	log_panel = runtime_log_panel
	toast = tool_notification
	deferred_images = ui_images
	input_gate = gate
