extends SceneTree
## Not headless. THE ITEM ICON SHEET'S MEMORY AND WHAT A LIGHTER FORM WOULD
## LOOK LIKE (Docs/TerrainRegions.md 2.4). A report, no checks.
##
##     godot --path . --script res://tools/probes/icon_mem_probe.gd
##
## Builds the sheet as the mine world does (ItemIcons.build), then for each
## compressed form (DXT5 = S3TC, BPTC): how long compressing it takes, its
## bytes, and how far its pixels are from the original (mean and worst per
## channel, over the pixels that are not see-through). Writes a picture to
## user://dev/icons_compare.png: a strip of icons, original on top, each form
## under it, enlarged x3.

const SHOW := 12        # items in the comparison strip
const ZOOM := 3


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	for i in 10:
		await process_frame
	var v0 := Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1e6
	var t0 := Time.get_ticks_usec()
	await ItemIcons.build(root)
	var build_ms := (Time.get_ticks_usec() - t0) / 1000.0
	if not ItemIcons.ready:
		print("[icons] no sheet")
		quit()
		return
	for i in 5:
		await process_frame
	var v1 := Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1e6
	var src: Image = ItemIcons.texture.get_image()
	if src.is_compressed():
		# The sheet as the game keeps it (DXT5): the original is rendered again,
		# uncompressed, for the comparison.
		print("[icons] kept: %dx%d DXT5, %.1f MB (video %+.1f MB)" % [src.get_width(), src.get_height(),
				src.get_data_size() / 1e6, v1 - v0])
		src.decompress()
		print("[icons] (the comparison below starts from the DXT5 sheet decompressed)")
	print("[icons] sheet %dx%d %s, %.1f MB (video %+.1f MB), built in %.0f ms" % [src.get_width(), src.get_height(),
			src.get_format(), src.get_data_size() / 1e6, v1 - v0, build_ms])
	var forms := [["DXT5 (S3TC)", Image.COMPRESS_S3TC], ["BPTC", Image.COMPRESS_BPTC]]
	var strips := [_strip(src)]
	for f in forms:
		var img := src.duplicate() as Image
		var t1 := Time.get_ticks_usec()
		var err := img.compress(f[1], Image.COMPRESS_SOURCE_SRGB)
		var ms := (Time.get_ticks_usec() - t1) / 1000.0
		if err != OK:
			print("[icons] %s: compress failed (%d)" % [f[0], err])
			continue
		var bytes := img.get_data_size()
		var back := img.duplicate() as Image
		back.decompress()
		var e := _error(src, back)
		print("[icons] %-12s %6.1f MB  compress %6.0f ms  error: mean %.2f, worst %d of 255 (opaque pixels), alpha mean %.2f" % [
				f[0], bytes / 1e6, ms, e[0], e[1], e[2]])
		strips.append(_strip(back))
	var w: int = strips[0].get_width()
	var h: int = strips[0].get_height()
	var out := Image.create(w, h * strips.size(), false, Image.FORMAT_RGBA8)
	out.fill(Color(0.18, 0.2, 0.24))
	for i in strips.size():
		out.blend_rect(strips[i], Rect2i(0, 0, w, h), Vector2i(0, i * h))
	out.resize(w * ZOOM, h * strips.size() * ZOOM, Image.INTERPOLATE_NEAREST)
	DirAccess.make_dir_recursive_absolute(UserPaths.DEV)
	out.save_png(UserPaths.DEV + "icons_compare.png")
	print("[icons] picture: %s (rows: original, %s)" % [ProjectSettings.globalize_path(UserPaths.DEV + "icons_compare.png"),
			", ".join(forms.map(func(f): return f[0]))])
	# Half the spin frames: what the sheet would be.
	print("[icons] at 16 frames: %.1f MB; one frame an item: %.2f MB" % [src.get_data_size() / 2e6,
			src.get_data_size() / float(ItemIcons.FRAMES) / 1e6])
	quit()


## Frame 0 and frame 4 of the first SHOW items, side by side.
func _strip(img: Image) -> Image:
	var s := ItemIcons.SIZE
	var rows := mini(SHOW, img.get_height() / s * ItemIcons.COLUMNS)
	var out := Image.create(rows * s, 2 * s, false, Image.FORMAT_RGBA8)
	var conv := img.duplicate() as Image
	if conv.get_format() != Image.FORMAT_RGBA8:
		conv.convert(Image.FORMAT_RGBA8)
	for i in rows:
		out.blit_rect(conv, Rect2i(ItemIcons.region(ItemCatalog.ids()[i])), Vector2i(i * s, 0))
		out.blit_rect(conv, Rect2i(ItemIcons.region(ItemCatalog.ids()[i], 4)), Vector2i(i * s, s))
	return out


## [mean colour error, worst colour error, mean alpha error] over pixels whose
## alpha is over a half in the original.
func _error(a: Image, b: Image) -> Array:
	var aa := a.duplicate() as Image
	var bb := b.duplicate() as Image
	aa.convert(Image.FORMAT_RGBA8)
	bb.convert(Image.FORMAT_RGBA8)
	var da := aa.get_data()
	var db := bb.get_data()
	var sum := 0.0
	var n := 0
	var worst := 0
	var asum := 0.0
	var px := da.size() / 4
	for i in range(0, px, 7):   # every 7th pixel: enough for a mean
		var o := i * 4
		asum += absi(da[o + 3] - db[o + 3])
		if da[o + 3] < 128:
			continue
		for c in 3:
			var d := absi(da[o + c] - db[o + c])
			sum += d
			worst = maxi(worst, d)
		n += 3
	return [sum / maxf(n, 1), worst, asum / maxf(px / 7.0, 1.0)]
