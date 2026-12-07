extends CanvasTexture
class_name RocoEdgeDeferredUiTexture

## Authored dimensions are available without decoding pixels. The owning image
## binding holds a counted prepared image only while a visible control needs it.
@export var source := ""
@export var source_size := Vector2i.ZERO
var _placeholder: Texture2D

func is_prepared() -> bool:
	return _placeholder != null and diffuse_texture != _placeholder

func show_prepared(image: RocoEdgePreparedImage) -> void:
	if _placeholder == null:
		_placeholder = diffuse_texture
	diffuse_texture = image.texture()

func release_prepared() -> void:
	if _placeholder != null:
		diffuse_texture = _placeholder
