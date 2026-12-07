extends RefCounted
class_name RocoEdgeGameSurfacePlan

## Pure surface selection for the game module. It reads only the facts the host,
## combat, replay and pet pages publish, so the decision is testable without a
## scene; the module executes the returned plan's effects.

class Session:
	var ready: bool
	var online: bool
	var disconnected: bool
	var maintenance_view: bool

	func _init(
		host_ready: bool,
		session_online: bool,
		session_disconnected: bool,
		maintenance_combat_view: bool
	) -> void:
		ready = host_ready
		online = session_online
		disconnected = session_disconnected
		maintenance_view = maintenance_combat_view


class Content:
	var combat_presenting: bool
	var replay_active: bool
	var recordings_present: bool
	var active_pet_page: int
	var shown_surface: int
	## One-shot player intent: leave the retained disconnected battle for the
	## shell instead of keeping its last facts on screen.
	var leave_battle: bool

	func _init(
		combat: bool,
		replay: bool,
		recordings: bool,
		pet_page: int,
		shown: int,
		leave: bool
	) -> void:
		combat_presenting = combat
		replay_active = replay
		recordings_present = recordings
		active_pet_page = pet_page
		shown_surface = shown
		leave_battle = leave


var next_surface: int
var combat_visible: bool
var replay_visible: bool
var keep_battle_surface: bool
var close_recordings: bool
var unchanged: bool


func _init(
	surface: int,
	combat: bool,
	replay: bool,
	keep_battle: bool,
	close_recording_panel: bool,
	is_unchanged: bool
) -> void:
	next_surface = surface
	combat_visible = combat
	replay_visible = replay
	keep_battle_surface = keep_battle
	close_recordings = close_recording_panel
	unchanged = is_unchanged


static func decide(session: Session, content: Content) -> RocoEdgeGameSurfacePlan:
	var keep_battle := session.disconnected \
		and content.shown_surface == RocoEdgeGameRuntimeContract.Surface.COMBAT \
		and not content.leave_battle
	var combat := not session.maintenance_view and session.ready and (
		keep_battle or (session.online and content.combat_presenting))
	var close_recordings := combat and content.replay_active and content.recordings_present
	var replay := not combat and session.ready and content.replay_active
	var next: int = RocoEdgeGameRuntimeContract.Surface.SHELL
	if combat:
		next = RocoEdgeGameRuntimeContract.Surface.COMBAT
	elif replay:
		next = RocoEdgeGameRuntimeContract.Surface.REPLAY
	if next == RocoEdgeGameRuntimeContract.Surface.SHELL:
		match content.active_pet_page:
			RocoEdgeGameRuntimeContract.PetPage.BAG:
				next = RocoEdgeGameRuntimeContract.Surface.BAG
			RocoEdgeGameRuntimeContract.PetPage.STORAGE_FROM_SHELL, RocoEdgeGameRuntimeContract.PetPage.STORAGE_FROM_BAG:
				next = RocoEdgeGameRuntimeContract.Surface.STORAGE
	return RocoEdgeGameSurfacePlan.new(
		next, combat, replay, keep_battle, close_recordings, next == content.shown_surface)
