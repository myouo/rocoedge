extends RefCounted
class_name RocoEdgeRootBackChain

## Owns the Android back-press policy: duplicate suppression, the visible layer
## owners, the terminal double-press arm and its page-change invalidation. The
## root supplies the clock, the terminal predicate, the quit path and the
## message sink; it keeps only the shutdown that quitting starts.

const DUPLICATE_WINDOW_MSEC := 120
const EXIT_WINDOW_MSEC := 2000

var _clock: Callable
var _terminal_available: Callable
var _quit: Callable
var _message: Callable
var _owners: Array[Callable] = []
var _last_msec := -1000000
var _armed_until := 0


func _init(
	clock: Callable,
	terminal_available: Callable,
	quit: Callable,
	message: Callable
) -> void:
	_clock = clock
	_terminal_available = terminal_available
	_quit = quit
	_message = message


func set_owners(owners: Array[Callable]) -> void:
	_owners = owners


## One admitted press. `blocked` is a modal that owns the floor (the startup
## declaration); `terminal_only` routes straight to the quit policy for a notice
## above every other layer. Both still advance the duplicate window.
func handle(blocked: bool, terminal_only: bool) -> void:
	var now := int(_clock.call())
	if now - _last_msec < DUPLICATE_WINDOW_MSEC:
		return
	_last_msec = now
	if blocked:
		clear_arm()
		return
	if not terminal_only:
		for owner: Callable in _owners:
			if owner.is_valid() and bool(owner.call()):
				clear_arm()
				return
	if bool(_terminal_available.call()):
		_press_terminal(now)
	else:
		clear_arm()


## An armed confirmation is only meaningful for the floor that armed it.
func clear_arm() -> void:
	_armed_until = 0


func armed_until() -> int:
	return _armed_until


## Test seam: forget both the duplicate window and the armed confirmation.
func reset() -> void:
	_last_msec = -1000000
	_armed_until = 0


func _press_terminal(now: int) -> void:
	if _armed_until > 0 and now <= _armed_until:
		clear_arm()
		_quit.call()
		return
	if not bool(_terminal_available.call()):
		return
	_armed_until = now + EXIT_WINDOW_MSEC
	_message.call(0, "再按一次返回退出")
