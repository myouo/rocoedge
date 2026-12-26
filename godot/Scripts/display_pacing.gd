extends RefCounted
class_name RocoEdgeDisplayPacing

## Desktop frame-rate pacing, VSync policy, and graphics API driver override
## helper.
##
## RocoEdge's battle animations run at ~24 FPS and its desktop window is always
## windowed or maximized (never exclusive fullscreen). Capping desktop FPS to 60
## by default and disabling swapchain VSync on Windows (where DWM already
## prevents windowed tearing) avoids GPU/DWM saturation and ANGLE D3D11 +
## WGC/DXGI screen-sharing VSync lockstep stalls.

enum FrameRateCap { FPS_30 = 0, FPS_60 = 1, FPS_144 = 2, SCREEN_REFRESH = 3, UNLIMITED = 4 }
enum VSyncPreference { AUTO = 0, DISABLED = 1, ENABLED = 2 }
enum WindowsRenderDriver { ANGLE_D3D11 = 0, NATIVE_OPENGL = 1 }

const RENDER_DRIVER_SECTION := "rendering"
const RENDER_DRIVER_KEY := "gl_compatibility/driver.windows"
const DRIVER_ANGLE := "opengl3_angle"
const DRIVER_OPENGL := "opengl3"
const MIN_VALID_REFRESH_HZ := 24.0
const MAX_VALID_REFRESH_HZ := 480.0
## Loading deadlines bound stalled work, not an OS-throttled frame cadence.
## A background or occluded window can deliver only one or two frames inside a
## short warm window; require this many observations before the soft wall time
## may end the wait, while an explicit hard wall deadline guarantees a 0 FPS or
## minimized window can never hang indefinitely.
const LOAD_DEADLINE_MIN_OBSERVATIONS := 4


static func max_fps_for_cap(cap: int, screen_refresh_hz: float = 0.0) -> int:
	match cap:
		FrameRateCap.FPS_30:
			return 30
		FrameRateCap.FPS_144:
			return 144
		FrameRateCap.SCREEN_REFRESH:
			if is_finite(screen_refresh_hz) and screen_refresh_hz >= MIN_VALID_REFRESH_HZ and screen_refresh_hz <= MAX_VALID_REFRESH_HZ:
				return roundi(screen_refresh_hz)
			return 60
		FrameRateCap.UNLIMITED:
			return 0
		_:
			return 60


static func load_deadline_expired(
		deadline_msec: int,
		observations: int,
		now_msec: int,
		hard_deadline_msec: int = -1) -> bool:
	if hard_deadline_msec >= 0 and now_msec >= hard_deadline_msec:
		return true
	return observations >= LOAD_DEADLINE_MIN_OBSERVATIONS and now_msec >= deadline_msec


static func should_mute_in_background(
		window_focused: bool,
		mute_in_background: bool,
		platform: String = OS.get_name()) -> bool:
	if platform in ["Android", "iOS", "Web"]:
		return false
	return not window_focused and mute_in_background


static func vsync_mode_for_preference(
		preference: int,
		platform: String = OS.get_name()) -> DisplayServer.VSyncMode:
	match preference:
		VSyncPreference.DISABLED:
			return DisplayServer.VSYNC_DISABLED
		VSyncPreference.ENABLED:
			return DisplayServer.VSYNC_ENABLED
		_:
			if platform == "Windows":
				return DisplayServer.VSYNC_DISABLED
			return DisplayServer.VSYNC_ENABLED


static func windows_driver_name(driver: int) -> String:
	if driver == WindowsRenderDriver.NATIVE_OPENGL:
		return DRIVER_OPENGL
	return DRIVER_ANGLE


static func active_graphics_api_label(
		driver_name: String = RenderingServer.get_current_rendering_driver_name(),
		platform: String = OS.get_name()) -> String:
	match driver_name:
		DRIVER_ANGLE:
			return "ANGLE（D3D11）" if platform == "Windows" else "ANGLE"
		DRIVER_OPENGL:
			return "原生 OpenGL"
		_:
			return driver_name if not driver_name.is_empty() else "未知"


static func has_cmdline_flag(args: PackedStringArray, flag: String) -> bool:
	var prefix := flag + "="
	for argument: String in args:
		if argument == flag or argument.begins_with(prefix):
			return true
	return false


static func _is_interactive_desktop(
		display_name: String,
		cmdline_args: PackedStringArray,
		platform: String) -> bool:
	if platform in ["Android", "iOS", "Web"]:
		return false
	if display_name == "headless":
		return false
	for argument: String in cmdline_args:
		if argument == "--script" or argument == "-s" or argument == "--headless":
			return false
	return true


static func apply_desktop_pacing(
		cap: int,
		vsync_preference: int,
		display_name: String = DisplayServer.get_name(),
		cmdline_args: PackedStringArray = OS.get_cmdline_args(),
		platform: String = OS.get_name(),
		always_on_top: bool = false) -> bool:
	if not _is_interactive_desktop(display_name, cmdline_args, platform):
		return false
	if not has_cmdline_flag(cmdline_args, "--max-fps"):
		var refresh_hz := 0.0
		if cap == FrameRateCap.SCREEN_REFRESH:
			var screen_id := DisplayServer.window_get_current_screen()
			refresh_hz = DisplayServer.screen_get_refresh_rate(screen_id)
		Engine.max_fps = max_fps_for_cap(cap, refresh_hz)
	if not has_cmdline_flag(cmdline_args, "--disable-vsync"):
		DisplayServer.window_set_vsync_mode(vsync_mode_for_preference(vsync_preference, platform))
	if DisplayServer.window_get_flag(DisplayServer.WINDOW_FLAG_ALWAYS_ON_TOP) != always_on_top:
		DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_ALWAYS_ON_TOP, always_on_top)
	return true


## Low-RAM mobile devices (3–4 GB RAM) cap frame cadence at 30 FPS (GAF combat
## playback runs at 24 FPS), halving GPU fragment fillrate and thermal load
## without altering animation speed.
static func apply_mobile_pacing(
		low_ram_mobile: bool = RocoEdgeDeviceProfile.is_low_ram_mobile(),
		display_name: String = DisplayServer.get_name(),
		cmdline_args: PackedStringArray = OS.get_cmdline_args(),
		platform: String = OS.get_name()) -> bool:
	if platform not in ["Android", "iOS"] or display_name == "headless":
		return false
	if has_cmdline_flag(cmdline_args, "--max-fps"):
		return false
	Engine.max_fps = RocoEdgeDeviceProfile.LOW_RAM_MOBILE_FPS if low_ram_mobile else 60
	return true


static func write_windows_driver_override(driver: int, override_path: String) -> Error:
	if override_path.is_empty():
		return ERR_INVALID_PARAMETER
	var exists := FileAccess.file_exists(override_path)
	if driver == WindowsRenderDriver.ANGLE_D3D11 and not exists:
		return OK
	var driver_name := windows_driver_name(driver)
	var config := ConfigFile.new()
	if exists:
		var load_error := config.load(override_path)
		if load_error != OK:
			return load_error
		# Window focus re-applies the preference; an unchanged override does not
		# need another write.
		if config.has_section_key(RENDER_DRIVER_SECTION, RENDER_DRIVER_KEY) \
				and str(config.get_value(RENDER_DRIVER_SECTION, RENDER_DRIVER_KEY)) == driver_name:
			return OK
	config.set_value(RENDER_DRIVER_SECTION, RENDER_DRIVER_KEY, driver_name)
	return config.save(override_path)


static func default_override_path() -> String:
	var exe := OS.get_executable_path()
	if exe.is_empty():
		return ""
	return exe.get_base_dir().path_join("override.cfg")


static func sync_windows_driver_override(
		driver: int,
		display_name: String = DisplayServer.get_name(),
		cmdline_args: PackedStringArray = OS.get_cmdline_args(),
		platform: String = OS.get_name(),
		is_editor: bool = OS.has_feature("editor")) -> Error:
	if platform != "Windows" or is_editor:
		return OK
	if not _is_interactive_desktop(display_name, cmdline_args, platform):
		return OK
	return write_windows_driver_override(driver, default_override_path())
