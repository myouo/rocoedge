extends RefCounted
class_name RocoEdgeDeviceProfile

## Shared device memory-tier probe for low-RAM mobile devices (3–4 GB RAM).
##
## Matches the Rust `device_tier.rs` threshold (4608 MiB / 4.5 GiB usable RAM)
## without adding extra FFI exports to `RocoEdgeRuntimeHost` or script-level
## globals: queries the `RocoEdgeAndroid` plugin on Android and honors
## `ROCOEDGE_MEMORY_TIER=low|standard` for deterministic testing.

const LOW_RAM_THRESHOLD_KIB := 4608 * 1024
const LOW_RAM_MOBILE_FPS := 30


static func parse_proc_meminfo_total_kib(content: String) -> int:
	for line: String in content.split("\n", false):
		if not line.begins_with("MemTotal:"):
			continue
		var rest := line.substr(9).strip_edges()
		var parts := rest.split(" ", false)
		if parts.is_empty():
			return 0
		var token := parts[0]
		if token.is_valid_int():
			return maxi(int(token), 0)
		return 0
	return 0


static func classify_total_ram_kib(total_kib: int) -> bool:
	return total_kib > 0 and total_kib <= LOW_RAM_THRESHOLD_KIB


static func is_low_ram_mobile() -> bool:
	var override_value := OS.get_environment("ROCOEDGE_MEMORY_TIER").strip_edges().to_lower()
	if override_value in ["low", "low_ram", "1", "true"]:
		return true
	if override_value in ["standard", "normal", "0", "false"]:
		return false
	var platform := OS.get_name()
	if platform not in ["Android", "iOS"]:
		return false
	if platform == "Android" and Engine.has_singleton("RocoEdgeAndroid"):
		var plugin: Object = Engine.get_singleton("RocoEdgeAndroid")
		if plugin != null and plugin.has_method("is_low_ram_device"):
			return bool(plugin.call("is_low_ram_device"))
	return false
