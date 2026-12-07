extends RefCounted
class_name RocoEdgeQuickActionsPorts

## The composition roots' one-line way onto the quick-actions seam. A host-less
## root passes null straight through: no-host mode is the port's default, not an
## adapter wrapped around nothing.
##
## The factory lives in its own script instead of on the adapter because an
## adapter that names its own class to build itself leaves a GDScript
## self-reference behind, and the headless exit gate reports the pages that load
## it as still-in-use resources.


static func of(host: Variant) -> RocoEdgeQuickActionsPort:
	if host == null: return null
	return RocoEdgeQuickActionsHostAdapter.new(host)
