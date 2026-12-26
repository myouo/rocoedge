extends RefCounted
class_name RocoEdgeSpiritBookPort

## The 图鉴 window's typed seam. Everything it asks or listens for goes through this port; the
## adapter behind it is the only GDScript that reads the extension's spirit-book surface.
##
## The replies stay `RefCounted` because the window reads them duck-typed and its check builds
## its own records; the page and definition records it projects are already GDScript types.
##
## Null is the host-less mode the static scene still runs in; every default below is that
## mode's answer.

signal spirit_book_states_ready(ownership: RefCounted)
signal spirit_book_states_failed(message: String)
signal role_detail_ready(detail: RefCounted)


## The asset surface the cards, badges and portrait bind to. Asset work stays on the host; the
## port only carries it, the way the mail and series ports do.
func assets() -> Object:
	return null


## Drop the adapter's own connections to the host. The window calls this before it lets go of
## the port, because the host would otherwise keep the adapter alive through its signals.
func detach() -> void:
	pass


func spirit_book_page(_book_id: int, _page: int, _page_size: int) -> RefCounted:
	return null


func account_role_detail_available() -> bool:
	return false


func account_role_detail() -> RefCounted:
	return null


func spirit_book_states_pending() -> bool:
	return false


func query_spirit_book_states() -> bool:
	return false


func pet_definition(_spirit_id: int) -> RefCounted:
	return null
