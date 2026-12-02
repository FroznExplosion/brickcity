class_name PbrHalf
extends RefCounted

## TEST ONLY (Docs/TerrainRegions.md 2.4): the project's PBR texture arrays
## (shader globals, loaded at boot) swapped for copies at half the size, made
## here from the loaded ones -- each layer read back, decompressed, halved,
## mipmapped and compressed to BPTC again, as the import does. For an A/B of
## pictures and memory (`--pbr-half` in the mine world's gates), never for
## play: it reads textures back and takes about a minute. The source assets
## are not touched.

## Swap every sampler2DArray global for a half-size copy. Returns
## [video MB before, video MB after, seconds].
static func swap(tree: SceneTree) -> Array:
	var t0 := Time.get_ticks_msec()
	var v0 := Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1e6
	for prop in ProjectSettings.get_property_list():
		var pn: String = prop.name
		if not pn.begins_with("shader_globals/"):
			continue
		var g: Dictionary = ProjectSettings.get_setting(pn)
		if str(g.get("type", "")) != "sampler2DArray":
			continue
		var path := str(g.get("value", ""))
		var src := load(path) as TextureLayered
		if src == null:
			continue
		var normal := path.contains("normal")
		var layers: Array[Image] = []
		for i in src.get_layers():
			var img := src.get_layer_data(i)
			if img.is_compressed():
				img.decompress()
			img.clear_mipmaps()
			@warning_ignore("integer_division")
			img.resize(img.get_width() / 2, img.get_height() / 2, Image.INTERPOLATE_CUBIC)
			img.generate_mipmaps()
			img.compress(Image.COMPRESS_BPTC, Image.COMPRESS_SOURCE_GENERIC if normal else Image.COMPRESS_SOURCE_SRGB)
			layers.append(img)
		var half := Texture2DArray.new()
		half.create_from_images(layers)
		RenderingServer.global_shader_parameter_set(StringName(pn.get_slice("/", 1)), half)
		print("[pbr-half] %s: %d layers %dx%d -> %dx%d" % [pn.get_slice("/", 1), layers.size(),
				src.get_width(), src.get_height(), layers[0].get_width(), layers[0].get_height()])
		await tree.process_frame
	for i in 30:
		await tree.process_frame
	var v1 := Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1e6
	return [v0, v1, (Time.get_ticks_msec() - t0) / 1000.0]
