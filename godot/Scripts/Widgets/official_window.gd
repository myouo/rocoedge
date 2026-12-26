extends Control
class_name RocoEdgeOfficialWindow

## What the host-bound windows -- 邮件, 图鉴, 商店 and the four 礼包 -- have in common.
##
## The skeleton is here rather than copied three times because the parts that matter are
## contracts, not lines. `dismissed` is what the shell waits on before it hands the pointer back,
## and every command failure reaches a window over the host's own `session_command_failed` rather
## than through a signal of the window's. So a window that hides without saying so, or that keeps
## a signal bound to a host it has stopped reading, is a bug in the window and not in its caller;
## the two live here so that a reader of any one window knows what it has already agreed to.
##
## A window with no host still opens. The home entry has to reach it whether or not a session is
## up, and each window's own `open` says what an unanswered window shows -- an empty list, an
## empty grid, the shelf the client opens on.
##
## `_exit_tree` is deliberately not here. Unbinding takes different arguments in the 图鉴 window
## (it carries the shared catalogue alongside the host, and dropping it on the way out would leave
## the next window that borrows it with nothing), and a base that called `bind(null)` would have
## to declare a `bind` signature that two of the three windows do not have. Two lines each is
## cheaper than a hierarchy that does not fit.
##
## `RocoEdgeLadderFailurePanel` has a `close` and a `_dismiss` too, but no host and no binding;
## inheriting three members it never reads to share five lines would be the wrong trade.

signal dismissed

## A request the host did not take. The host holds one request per command at a time and refuses a
## second one outright rather than queueing it, so a call can return `false` with nothing sent --
## which is worth a line, because "the button did nothing" is otherwise indistinguishable from a
## frozen window.
##
## Every window's call sites test the host's own `*_pending()` first, so a `false` that reaches one
## of them is the other refusal the host has: no ready session. That one never resolves on its own,
## and it is also what leaves an unwritten slot showing the scene's authored value -- the 图鉴's
## marks, the 商店's balance -- so the line is the window saying which of its numbers to distrust.
const NOT_SENT_NOTE := "这一步没有发出去，请稍后再试。"

## True while the shell holds this page off-screen to prepare its artwork. A
## warming page is in the tree and visible, but it is not a surface the player
## opened: back, pointer priority and "return to this page" reads must skip it.
var warming := false


## Hidden sub-panels whose deferred artwork shares this window's idle warm. The
## shell shows each one with the page while it is off-screen, then restores the
## authored visibility. Windows without hidden artwork return an empty list.
func warm_surfaces() -> Array[CanvasItem]:
	return []

var _host: Variant = null
var _binding := RocoEdgeHostBinding.new()


## Put the window away. What it was showing is the subclass's business -- the 收件箱 is re-read on
## the way in, the 图鉴 re-reads its 小主人 line, the 商店 re-reads its shelf -- so only the hide
## is shared.
func close() -> void:
	visible = false


## Handle Android Back inside the window: peel an internal common alert or
## sub-dialog before the shell unmounts the entire window.
func back() -> bool:
	var alert := get_node_or_null("Confirm") as RocoEdgeOfficialCommonAlert
	if alert != null and alert.back():
		return true
	return false


## The close button's own path out: hide, then tell the shell. A hidden window has no pointer over
## its button, so the guard covers re-entrancy rather than a second caller.
func _dismiss() -> void:
	if not visible:
		return
	close()
	dismissed.emit()


## Wake one slot. Thin, because the helper is static and the panels that are not windows call it
## directly; this exists so a window reads `_set_visible("Window/Pager", true)`.
func _set_visible(path: String, shown: bool) -> void:
	RocoEdgeOfficialNodes.set_visible(self, path, shown)


## Forward authored frame and tooltip updates to the shared node helpers.
func _show_frame(plate: Control, frame: int) -> void:
	RocoEdgeOfficialNodes.show_frame(self, plate, frame)


func _tip(path: String, text: String) -> Control:
	return RocoEdgeOfficialNodes.arm_tip(self, path, text)
