extends SubViewport

## One offscreen draw compiles the nine GAF shaders during the battle entry
## frame, before the first combat effect needs them. The pinned headless display
## driver logs a shader-compiler condition for a forced canvas draw without a
## real sampler state, so headless checks stop before loading those shaders.
const SHADER_PATHS: Array[String] = [
	"res://Assets/Shaders/gaf.gdshader",
	"res://Assets/Shaders/gaf_add.gdshader",
	"res://Assets/Shaders/gaf_lighten.gdshader",
	"res://Assets/Shaders/gaf_multiply.gdshader",
	"res://Assets/Shaders/gaf_screen.gdshader",
	"res://Assets/Shaders/gaf_overlay.gdshader",
	"res://Assets/Shaders/gaf_composite.gdshader",
	"res://Assets/Shaders/gaf_composite_filter.gdshader",
	"res://Assets/Shaders/gaf_composite_source.gdshader",
]
const DRAW_NAMES: Array[String] = [
	"Backdrop", "Add", "Lighten", "Multiply", "Screen", "Overlay", "Composite", "CompositeFilter", "CompositeSource"
]


func _ready() -> void:
	if DisplayServer.get_name() == "headless":
		render_target_update_mode = SubViewport.UPDATE_DISABLED
		return
	for index in SHADER_PATHS.size():
		var shader := load(SHADER_PATHS[index]) as Shader
		var view := get_node_or_null(DRAW_NAMES[index]) as TextureRect
		if shader == null or view == null:
			continue
		var material := ShaderMaterial.new()
		material.shader = shader
		match DRAW_NAMES[index]:
			"CompositeFilter":
				material.set_shader_parameter("input_size", Vector2(8, 8))
				material.set_shader_parameter("original_size", Vector2(8, 8))
				material.set_shader_parameter("blur_width", 1.0)
			"CompositeSource":
				material.set_shader_parameter("source_mode", 1)
			_:
				material.set_shader_parameter("mask_count", 0)
		view.material = material
