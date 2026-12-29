class_name Art
extends RefCounted
## Procedural materials and a mesh batcher. Every model in the game is built from here.

const INK := Color("071a1e")
const TEAL := Color("14595c")
const BRASS := Color("d9a441")
const CORAL := Color("e5604d")
const FOAM := Color("d8efe6")

static var _mats := {}


static func mat(color: Color, rough := 0.7, metal := 0.0, glow := 0.0) -> StandardMaterial3D:
	var key := "%s|%s|%s|%s" % [color.to_html(), rough, metal, glow]
	if not _mats.has(key):
		var m := StandardMaterial3D.new()
		m.albedo_color = color
		m.roughness = rough
		m.metallic = metal
		if glow > 0.0:
			m.emission_enabled = true
			m.emission = color
			m.emission_energy_multiplier = glow
		if color.a < 1.0:
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_mats[key] = m
	return _mats[key]


static func brass() -> StandardMaterial3D:
	return mat(BRASS, 0.35, 0.55)


static func wood() -> StandardMaterial3D:
	return mat(Color("5b3423"), 0.6)


## World-space tiled surface. kind: paper, carpet, tile, plank, plaster
static func surface(kind: String, a: Color, b: Color, size := 2.0) -> StandardMaterial3D:
	var key := "%s|%s|%s|%s" % [kind, a.to_html(), b.to_html(), size]
	if not _mats.has(key):
		var m := StandardMaterial3D.new()
		m.albedo_texture = _texture(kind, a, b)
		m.uv1_triplanar = true
		m.uv1_world_triplanar = true
		m.uv1_scale = Vector3.ONE / size
		m.roughness = 0.35 if kind == "tile" else 0.85
		_mats[key] = m
	return _mats[key]


static func _texture(kind: String, a: Color, b: Color) -> ImageTexture:
	const N := 128
	var img := Image.create_empty(N, N, true, Image.FORMAT_RGB8)
	var noise := FastNoiseLite.new()
	noise.frequency = 0.035
	noise.seed = kind.hash()
	for y in N:
		for x in N:
			var u := float(x) / N
			var v := float(y) / N
			var t := 0.0
			match kind:
				"paper": # overlapping deco fans
					var row := floori(v * 4.0)
					var fx := fposmod(u * 4.0 + (0.5 if row % 2 else 0.0), 1.0) - 0.5
					var d := Vector2(fx, fposmod(v * 4.0, 1.0) - 1.0).length()
					t = 1.0 if (d > 0.44 and d < 0.5) or (d > 0.26 and d < 0.3) or d < 0.09 else 0.0
				"carpet":
					var p := Vector2(fposmod(u * 2.0, 1.0) - 0.5, fposmod(v * 2.0, 1.0) - 0.5)
					var d := absf(p.x) + absf(p.y)
					t = 1.0 if (d > 0.4 and d < 0.46) or d < 0.12 else 0.0
				"tile":
					t = 1.0 if (floori(u * 4.0) + floori(v * 4.0)) % 2 else 0.0
				"plank":
					t = 1.0 if fposmod(v * 6.0, 1.0) < 0.07 else 0.25 * absf(sin(u * 9.0 + floorf(v * 6.0) * 2.1))
				_:
					t = 0.0
			var grime := 0.86 + 0.28 * noise.get_noise_2d(minf(x, N - x) * 2.0, minf(y, N - y) * 2.0)
			img.set_pixel(x, y, a.lerp(b, t) * grime)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


## Collects primitives and merges them into one mesh with a surface per material.
class Batch:
	var tools := {}
	var base := Transform3D.IDENTITY

	func add(mesh: PrimitiveMesh, xform: Transform3D, m: Material) -> void:
		if not tools.has(m):
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			tools[m] = st
		(tools[m] as SurfaceTool).append_from(mesh, 0, base * xform)

	func box(size: Vector3, pos: Vector3, m: Material, rot := Vector3.ZERO) -> void:
		var s := BoxMesh.new()
		s.size = size
		add(s, Transform3D(Basis.from_euler(rot), pos), m)

	func cyl(r_top: float, r_bottom: float, h: float, pos: Vector3, m: Material, rot := Vector3.ZERO, sides := 14) -> void:
		var s := CylinderMesh.new()
		s.top_radius = r_top
		s.bottom_radius = r_bottom
		s.height = h
		s.radial_segments = sides
		s.rings = 0
		add(s, Transform3D(Basis.from_euler(rot), pos), m)

	func ball(r: float, pos: Vector3, m: Material, stretch := Vector3.ONE) -> void:
		var s := SphereMesh.new()
		s.radius = r
		s.height = r * 2.0
		s.radial_segments = 16
		s.rings = 8
		add(s, Transform3D(Basis.from_scale(stretch), pos), m)

	func ring(inner: float, outer: float, pos: Vector3, m: Material, rot := Vector3.ZERO) -> void:
		var s := TorusMesh.new()
		s.inner_radius = inner
		s.outer_radius = outer
		s.rings = 20
		s.ring_segments = 8
		add(s, Transform3D(Basis.from_euler(rot), pos), m)

	func done(parent: Node) -> MeshInstance3D:
		var mesh := ArrayMesh.new()
		for m: Material in tools:
			var st: SurfaceTool = tools[m]
			st.set_material(m)
			st.commit(mesh)
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		parent.add_child(mi)
		return mi
