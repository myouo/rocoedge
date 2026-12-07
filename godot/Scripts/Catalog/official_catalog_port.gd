extends RefCounted
class_name RocoEdgeCatalogPort

## What a catalog window asks of its host, in GDScript types.
##
## The extension's host is statically typed, but it cannot be handed to a window directly: its
## records are Rust classes GDScript cannot construct, so no fixture could answer with one. The
## port is the seam both sides can meet on -- a production adapter wraps the native host and
## republishes its replies as these records, and a check implements the same class with fixtures.
## Everything below this line is typed; the native classes stop at the adapter.

## The asset loader the window's icons bind to. `null` is the host-less mode the windows already
## support -- a fixture that draws cards without loading their pictures.
func assets() -> RocoEdgeRuntimeHost:
	return null


## Drop the adapter's own connections to the host. A window calls this before it lets go of the
## port, because the host holds a reference to a connected adapter and would otherwise keep it.
func detach() -> void:
	pass


func recharge_pending() -> bool:
	return false


func recharge_url(_quantity: int) -> bool:
	return false


func vip_recharge_url() -> bool:
	return false


signal recharge_url_ready(url: String)


## Every refused command on this port's host, with the operation the host names it by. Each window
## filters the operations it owns.
signal command_failed(id: int, operation: int, error: RocoEdgeRuntimeError)
