extends RefCounted
class_name RocoEdgeGamePetRoutes

## Owns the pet child-page route: which page is open, where storage returns to,
## and the transitions between bag, storage and the shell. The game module
## supplies the view mounts and surface effects; this record owns the policy.
##
## The route never mounts, binds or frees a view itself, and it does not read
## the module's session state. Callers gate entry on the module being bound.

var _active_page: int = RocoEdgeGameRuntimeContract.PetPage.NONE
var _ensure_bag: Callable
var _ensure_storage: Callable
var _resume_shell: Callable
var _sync_surface: Callable
var _retry_deferred: Callable
var _combat_active: Callable
var _show_bag: Callable
var _show_storage: Callable


func _init(
	ensure_bag: Callable,
	ensure_storage: Callable,
	resume_shell: Callable,
	sync_surface: Callable,
	retry_deferred: Callable,
	combat_active: Callable,
	show_bag: Callable,
	show_storage: Callable
) -> void:
	_ensure_bag = ensure_bag
	_ensure_storage = ensure_storage
	_resume_shell = resume_shell
	_sync_surface = sync_surface
	_retry_deferred = retry_deferred
	_combat_active = combat_active
	_show_bag = show_bag
	_show_storage = show_storage


func active_page() -> int:
	return _active_page


## Test seam and session reset: no pet page owns the surface.
func reset() -> void:
	_active_page = RocoEdgeGameRuntimeContract.PetPage.NONE


func set_active_page(page: int) -> void:
	_active_page = page


func request_bag() -> void:
	if _active_page != RocoEdgeGameRuntimeContract.PetPage.NONE or bool(_combat_active.call()):
		return
	var bag := _ensure_bag.call() as RocoEdgeOfficialBagPort
	if bag == null:
		return
	_active_page = RocoEdgeGameRuntimeContract.PetPage.BAG
	_show_bag.call(true)
	_retry_deferred.call()
	bag.open()
	_sync_surface.call(true)


func request_storage() -> void:
	var page := RocoEdgeGameRuntimeContract.PetPage
	if _active_page not in [page.NONE, page.BAG] or bool(_combat_active.call()):
		return
	var storage := _ensure_storage.call() as RocoEdgeOfficialStoragePort
	if storage == null:
		return
	# The route owns its return target; direct entry never opens a hidden bag.
	_active_page = page.STORAGE_FROM_BAG if _active_page == page.BAG else page.STORAGE_FROM_SHELL
	_show_storage.call(true)
	_retry_deferred.call()
	storage.open()
	_sync_surface.call(true)


func close_bag() -> void:
	if _active_page != RocoEdgeGameRuntimeContract.PetPage.BAG:
		return
	_active_page = RocoEdgeGameRuntimeContract.PetPage.NONE
	_resume_shell.call()
	_sync_surface.call(false)


func storage_closed() -> void:
	var page := RocoEdgeGameRuntimeContract.PetPage
	match _active_page:
		page.STORAGE_FROM_BAG:
			_active_page = page.BAG
		page.STORAGE_FROM_SHELL:
			_active_page = page.NONE
			_resume_shell.call()
		_:
			return
	_sync_surface.call(false)
