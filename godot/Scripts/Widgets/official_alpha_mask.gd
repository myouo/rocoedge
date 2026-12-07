# lifecycle-exempt: pixels — the asset adapter's hit test: it exists precisely so the decoded
# `Image` stays on the port side of the boundary, which means this file is where the pixels are
extends RefCounted
class_name RocoEdgeOfficialAlphaMask

## A hit test over a texture's alpha, owned by the asset adapter.
##
## A widget whose pointer surface follows its artwork has to answer one question —
## "is there a pixel under this point?" — and answering it from the widget means
## holding the decoded `Image`. That makes the widget a second owner of the buffer
## and reads pixels directly, which is the boundary the lifecycle guard reserves for
## `official_remote_image.gd`. So the adapter builds the mask and hands back this
## object instead: it answers the only question the caller had, and the `Image`
## never leaves the port.

const SHARED_MASK := &"rocoedge_alpha_hit_mask"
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
	var ready := _ready_texture(source)
	if ready == null: return null
	var mask := RocoEdgeOfficialAlphaMask.new()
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
	_width = image.get_width()
	_height = image.get_height()
	_bits = BitMap.new()
	_bits.create_from_image_alpha(image, 0.1)


func is_empty() -> bool:
	return _bits == null

func byte_size() -> int:
	return (_width * _height + 7) / 8


func width() -> int:
	return _width


func height() -> int:
	return _height


## Whether the artwork is opaque at `point`, in the mask's own pixel space. The
## caller maps its local coordinates in and applies its own flips first.
func hit(point: Vector2i) -> bool:
	if _bits == null:
		return false
	var x := clampi(point.x, 0, _width - 1)
	var y := clampi(point.y, 0, _height - 1)
	return _bits.get_bit(x, y)
