extends RefCounted
class_name RocoEdgeCombatGafCacheStore

## Owns the local fallback GAF bundle cache. The facade keeps every policy
## decision that consumes it: host-retained shared-cache lookups,
## required-bundle retention and capacity eviction.

var _manifests: Dictionary[String, Object] = {}
var _sizes: Dictionary[String, int] = {}
var _bytes := 0

func get_bundle(key: String) -> Object:
	return _manifests.get(key)

func has_bundle(key: String) -> bool:
	return _manifests.has(key)

func keys() -> Array[String]:
	return _manifests.keys()

func entry_count() -> int:
	return _manifests.size()

func bytes() -> int:
	return _bytes

## Dictionary insertion order is the LRU order. A cache hit refreshes it too.
func touch(key: String) -> Object:
	var bundle: Object = _manifests.get(key)
	if bundle == null: return null
	_manifests.erase(key)
	_manifests[key] = bundle
	return bundle

func add_bundle(key: String, bundle: Object, size: int) -> void:
	_manifests[key] = bundle
	_sizes[key] = size
	_bytes += size

## Returns true only when the local entry existed and was removed.
func erase_bundle(key: String) -> bool:
	if not _manifests.has(key): return false
	_bytes -= int(_sizes[key])
	_sizes.erase(key)
	_manifests.erase(key)
	return true
