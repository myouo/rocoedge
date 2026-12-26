# lifecycle-exempt: pixels — the asset adapter's hit test: it exists precisely so the decoded
# `Image` stays on the port side of the boundary, which means this file is where the pixels are
extends RefCounted
class_name RocoEdgeOfficialAlphaMask

## A hit test over a texture's alpha, owned by the asset adapter.
##
## Deferred GPU-compressed UI textures carry a prebuilt 1-bit `RocoEdgeAlphaMaskData`
## in metadata (`rocoedge_prebuilt_alpha_mask`), answering hit tests in O(1) with
## zero GPU-to-CPU readback. Legacy or remote textures fall back to a compact `BitMap`.

const SHARED_MASK := &"rocoedge_alpha_hit_mask"
const PREBUILT_MASK := &"rocoedge_prebuilt_alpha_mask"
var _prebuilt: RocoEdgeAlphaMaskData
var _region_origin := Vector2i.ZERO
var _bits: BitMap
var _width := 0
var _height := 0


static func from_texture(source: Texture2D) -> RocoEdgeOfficialAlphaMask:
	if source == null:
		return null
	# A texture owns metadata only; live consumers share the compact mask through
	# a weak reference. Neither side retains the texture or a second pixel image.
	var cached: WeakRef = source.get_meta(SHARED_MASK) as WeakRef if source.has_meta(SHARED_MASK) else null
	if cached != null:
		var existing := cached.get_ref() as RocoEdgeOfficialAlphaMask
		if existing != null: return existing
	var mask := _from_prebuilt(source)
	if mask == null:
		var ready := _ready_texture(source)
		if ready == null: return null
		mask = RocoEdgeOfficialAlphaMask.new()
		mask._adopt(ready.get_image())
	if not source.has_meta(SHARED_MASK):
		source.changed.connect(_clear_shared_mask.bind(weakref(source)))
	source.set_meta(SHARED_MASK, weakref(mask))
	return mask

static func _clear_shared_mask(source_ref: WeakRef) -> void:
	var source := source_ref.get_ref() as Texture2D
	if source != null:
		# Keep the metadata slot so a later read does not add another listener.
		source.set_meta(SHARED_MASK, WeakRef.new())

static func _prebuilt_on(texture: Texture2D) -> RocoEdgeAlphaMaskData:
	if texture == null:
		return null
	if texture is RocoEdgeDeferredUiTexture:
		return _prebuilt_on(texture.diffuse_texture) if texture.is_prepared() else null
	if texture.has_meta(PREBUILT_MASK):
		return texture.get_meta(PREBUILT_MASK) as RocoEdgeAlphaMaskData
	return null

static func _from_prebuilt(source: Texture2D) -> RocoEdgeOfficialAlphaMask:
	if source is AtlasTexture:
		var atlas_tex := source as AtlasTexture
		var atlas_mask := _prebuilt_on(atlas_tex.atlas)
		if atlas_mask == null:
			return null
		var region: Rect2 = atlas_tex.region
		var w := int(region.size.x) if region.size.x > 0.0 else atlas_mask.width()
		var h := int(region.size.y) if region.size.y > 0.0 else atlas_mask.height()
		if w <= 0 or h <= 0:
			return null
		var mask := RocoEdgeOfficialAlphaMask.new()
		mask._prebuilt = atlas_mask
		mask._region_origin = Vector2i(int(region.position.x), int(region.position.y))
		mask._width = w
		mask._height = h
		return mask
	var direct := _prebuilt_on(source)
	if direct == null:
		return null
	var mask := RocoEdgeOfficialAlphaMask.new()
	mask._prebuilt = direct
	mask._region_origin = Vector2i.ZERO
	mask._width = direct.width()
	mask._height = direct.height()
	return mask

static func _ready_texture(source: Texture2D) -> Texture2D:
	if source is RocoEdgeDeferredUiTexture:
		return source.diffuse_texture if source.is_prepared() else null
	if source is AtlasTexture:
		var atlas := _ready_texture(source.atlas)
		if atlas == null:
			return null
		if atlas != source.atlas:
			var ready := source.duplicate() as AtlasTexture
			ready.atlas = atlas
			return ready
	return source


func _adopt(image: Image) -> void:
	# An empty image means "no usable mask", which callers treat as "everything is
	# hittable" — the same answer they give for a null mask, so both collapse here.
	if image == null or image.is_empty():
		return
	if image.is_compressed():
		if image.decompress() != OK:
			return
	_width = image.get_width()
	_height = image.get_height()
	_bits = BitMap.new()
	_bits.create_from_image_alpha(image, 0.1)


func is_empty() -> bool:
	return _prebuilt == null and _bits == null

func byte_size() -> int:
	return (_width * _height + 7) / 8


func width() -> int:
	return _width


func height() -> int:
	return _height


## Whether the artwork is opaque at `point`, in the mask's own pixel space. The
## caller maps its local coordinates in and applies its own flips first.
func hit(point: Vector2i) -> bool:
	if _width <= 0 or _height <= 0:
		return false
	var x := clampi(point.x, 0, _width - 1)
	var y := clampi(point.y, 0, _height - 1)
	if _prebuilt != null:
		return _prebuilt.is_opaque(_region_origin.x + x, _region_origin.y + y)
	if _bits == null:
		return false
	return _bits.get_bit(x, y)
