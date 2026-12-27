extends RefCounted

# Picture quality, chosen in the menu and kept in user://settings.cfg. Nodes in the "graphics" group are told when it
# changes through apply_graphics().

enum Level { LOW, MEDIUM, HIGH }

const NAMES := ["Low", "Medium", "High"]
const PATH := "user://settings.cfg"
const SHADOW_SIZE := [2048, 4096, 4096]
const SHADOW_FILTER := [RenderingServer.SHADOW_QUALITY_SOFT_VERY_LOW, RenderingServer.SHADOW_QUALITY_SOFT_LOW, RenderingServer.SHADOW_QUALITY_SOFT_HIGH]
const SHADOW_REACH := [50.0, 70.0, 90.0]
const ANTIALIASING := [Viewport.MSAA_DISABLED, Viewport.MSAA_2X, Viewport.MSAA_4X]
const SPLITS := [DirectionalLight3D.SHADOW_ORTHOGONAL, DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS, DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS]
# How far off, in pixels, a simpler version of a model may look before the full one is used.
const DETAIL := [4.0, 2.0, 1.0]
const SCALE := [0.8, 1.0, 1.0]
# How far away trees and rocks are drawn in full.
const PLANT_REACH := [0.0, 27.0, 38.0]
# Share of the grass tufts that are drawn.
const GRASS := [0.0, 0.5, 1.0]

static var _level := -1


static func level() -> int:
	if _level < 0:
		var file := ConfigFile.new()
		file.load(PATH)
		_level = clampi(file.get_value("graphics", "level", _suggested()), Level.LOW, Level.HIGH)
	return _level


# High for a graphics card of its own, Medium for one built into the processor.
static func _suggested() -> Level:
	return Level.HIGH if RenderingServer.get_video_adapter_type() == RenderingDevice.DEVICE_TYPE_DISCRETE_GPU else Level.MEDIUM


static func cycle(tree: SceneTree) -> void:
	_level = (level() + 1) % NAMES.size()
	var file := ConfigFile.new()
	file.load(PATH)
	file.set_value("graphics", "level", _level)
	file.save(PATH)
	apply(tree)


static func apply(tree: SceneTree) -> void:
	RenderingServer.directional_shadow_atlas_set_size(SHADOW_SIZE[level()], true)
	RenderingServer.directional_soft_shadow_filter_set_quality(SHADOW_FILTER[level()])
	tree.root.msaa_3d = ANTIALIASING[level()]
	tree.root.mesh_lod_threshold = DETAIL[level()]
	tree.root.scaling_3d_scale = SCALE[level()]
	tree.call_group("graphics", "apply_graphics")
