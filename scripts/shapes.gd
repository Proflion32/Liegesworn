extends RefCounted

# The plain meshes and materials that effects and markings are made of.


static func shader_material(shader: Shader, values := {}) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = shader
	for key in values:
		mat.set_shader_parameter(key, values[key])
	return mat


static func quad(size: Vector2) -> QuadMesh:
	var q := QuadMesh.new()
	q.size = size
	return q


# A quad lying on the ground.
static func flat(size: Vector2) -> QuadMesh:
	var q := quad(size)
	q.orientation = PlaneMesh.FACE_Y
	return q


# A cylinder without ends.
static func tube(top: float, bottom: float, height: float, sides := 28) -> CylinderMesh:
	var t := CylinderMesh.new()
	t.top_radius = top
	t.bottom_radius = bottom
	t.height = height
	t.cap_top = false
	t.cap_bottom = false
	t.radial_segments = sides
	return t


# Something that casts no shadow, with `values` for its shader.
static func unlit(mesh: Mesh, mat: Material, values := {}) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for key in values:
		mi.set_instance_shader_parameter(key, values[key])
	return mi
