extends RefCounted
class_name RocoEdgeCombatGafActiveBindings

## Owns the authored player -> active bundle key metadata. This collaborator
## only records which initialized players still reference a key; the resource
## facade keeps every cache, plan and admission decision that consumes it.

const MAX_BINDINGS := 8 # CombatGafPresenter.tscn authors four actor and four effect players.

var _bindings: Dictionary[int, RocoEdgeCombatGafResourceTypes.ActiveBundleBinding] = {}
var _key_counts: Dictionary[String, int] = {}
var _next_token := 1

## Returns the existing token for an identical binding, -1 for a conflicting
## key in the same generation, and 0 when the fixed player-slot capacity is full.
func bind(owner_id: int, key: String, generation: int, bundle: Object = null) -> int:
	var existing: RocoEdgeCombatGafResourceTypes.ActiveBundleBinding = _bindings.get(owner_id)
	if existing != null:
		if existing.generation == generation:
			if existing.key != key:
				return -1
			if bundle != null: existing.bundle_ref = weakref(bundle)
			return existing.token
		_remove(owner_id, existing, generation)
	if _bindings.size() >= MAX_BINDINGS:
		return 0
	var token := _next_token
	_next_token += 1
	var binding := RocoEdgeCombatGafResourceTypes.ActiveBundleBinding.new(
		key,
		token,
		generation,
		bundle
	)
	_bindings[owner_id] = binding
	_key_counts[key] = int(_key_counts.get(key, 0)) + 1
	return token

## Returns true only when the last current-generation player released this key.
func unbind(owner_id: int, key: String, token: int, generation: int) -> bool:
	var binding: RocoEdgeCombatGafResourceTypes.ActiveBundleBinding = _bindings.get(owner_id)
	if (
		binding == null
		or binding.generation != generation
		or binding.key != key
		or binding.token != token
	):
		return false
	return _remove(owner_id, binding, generation)

func _remove(
	owner_id: int,
	binding: RocoEdgeCombatGafResourceTypes.ActiveBundleBinding,
	generation: int
) -> bool:
	if _bindings.get(owner_id) != binding:
		return false
	if binding.generation != generation:
		_bindings.erase(owner_id)
		return false
	var existing_count := int(_key_counts.get(binding.key, 0))
	if existing_count <= 0:
		_bindings.erase(owner_id)
		push_error("Active GAF bundle owner count lost its key record")
		return false
	_bindings.erase(owner_id)
	if existing_count == 1:
		_key_counts.erase(binding.key)
		return true
	_key_counts[binding.key] = existing_count - 1
	return false

func matches(owner_id: int, key: String, token: int, generation: int) -> bool:
	var binding: RocoEdgeCombatGafResourceTypes.ActiveBundleBinding = _bindings.get(owner_id)
	return (
		binding != null
		and binding.generation == generation
		and binding.key == key
		and binding.token == token
	)

## The key one player currently owns, or an empty string when it owns none.
func key_for(owner_id: int) -> String:
	var binding: RocoEdgeCombatGafResourceTypes.ActiveBundleBinding = _bindings.get(owner_id)
	return binding.key if binding != null else ""

## Release one player's binding. Returns its key only when this was the last
## current-generation owner, exactly like unbind().
func unbind_owner(owner_id: int, generation: int) -> String:
	var binding: RocoEdgeCombatGafResourceTypes.ActiveBundleBinding = _bindings.get(owner_id)
	if binding == null: return ""
	return binding.key if _remove(owner_id, binding, generation) else ""

func is_key_active(key: String) -> bool:
	return int(_key_counts.get(key, 0)) > 0

## Returns an active player's bundle only while that player still strongly owns it.
func bundle_for_key(key: String, generation: int) -> Object:
	if key.is_empty(): return null
	for binding: RocoEdgeCombatGafResourceTypes.ActiveBundleBinding in _bindings.values():
		if binding.generation != generation or binding.key != key or binding.bundle_ref == null: continue
		var bundle: Object = binding.bundle_ref.get_ref()
		if bundle != null and is_instance_valid(bundle) and (not bundle is RocoEdgeGafBundle or bundle.texture_upload_status() != RocoEdgeGafBundle.TEXTURES_FAILED):
			return bundle
	return null

func count() -> int:
	return _bindings.size()

func clear() -> void:
	_bindings.clear()
	_key_counts.clear()
