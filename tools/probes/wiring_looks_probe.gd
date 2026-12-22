extends SceneTree
## Headless. ITEMS AND WIRING PARTS CAN BE TOLD APART (Docs/MineWiring.md 47).
##
##     godot --headless --path . --script res://tools/probes/wiring_looks_probe.gd
##
##   * no two items of the catalog are the same model in the same colours,
##     unless different words (WiringLooks.TAGS) are drawn over them; none is
##     the plain box of an item without a model;
##   * a part's item is the model it is placed as;
##   * each sign is on its part, not mirrored, and stays on its face;
##   * a part's name shows with a part in the hand; a hidden button's, a
##     puzzle part's and a trap room's do not; the wrench reads as it did.

var _fails := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(what: String, ok: bool) -> void:
	print("[looks] %s %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		_fails += 1


## Every mesh, where it is and its colour, as one text.
func _look(inner: Node3D) -> String:
	var out: Array[String] = []
	for mi: MeshInstance3D in inner.get_children():
		var m := mi.material_override
		var col := (m as StandardMaterial3D).albedo_color.to_html() if m is StandardMaterial3D else str(m)
		var b := (inner.transform * mi.transform) * mi.mesh.get_aabb()
		out.append("%s %s %s %s %d" % [mi.mesh.get_class(), b.position.snappedf(0.01), b.size.snappedf(0.01), col,
				hash(mi.mesh.get_faces())])
	out.sort()
	return "\n".join(out)


func _run() -> void:
	var seen := {}
	var alike: Array[String] = []
	var plain: Array[String] = []
	for id in ItemCatalog.ids():
		var d := ItemCatalog.get_def(id)
		if d.kind in ["block", "gun", "spawner"]:
			continue   # blocks are told by colour, guns by their stack
		var model := ItemIcons._model(d)
		var inner := model.get_child(0) as Node3D
		if inner.get_child_count() == 0 or (inner.get_child_count() == 1 and d.kind == "misc"):
			plain.append(String(id))
		var look := _look(inner) + "|" + WiringLooks.tag(id)
		if seen.has(look):
			alike.append("%s = %s" % [id, seen[look]])
		seen[look] = id
		model.free()
	_check("no two items look alike %s" % [alike], alike.is_empty())
	_check("no item is a plain box %s" % [plain], plain.is_empty())

	var w := MineWiring.new()
	root.add_child(w)
	var signs := 0
	var bad: Array[String] = []
	var far: Array[String] = []
	for id: StringName in MineWiring.DEVICES:
		for f in ([0, 1, 2, 3, 4] if MineWiring.can_face_up(id) else ([0, 1, 2, 3] if MineWiring.has_facing(id) else [0])):
			var n := w._device_node(Vector3i.ZERO, id, f)
			root.add_child(n)
			var box := w.device_box(Vector3i.ZERO, id, f)
			box.position -= n.position
			for mi: MeshInstance3D in n.find_children("*", "MeshInstance3D", true, false):
				if not mi.mesh is TextMesh:
					continue
				signs += 1
				var xf := n.global_transform.affine_inverse() * mi.global_transform
				if xf.basis.determinant() <= 0.0 or (mi.mesh as TextMesh).text != WiringLooks.tag(id):
					bad.append("%s %d" % [id, f])
				if not box.grow(0.01).encloses(xf * mi.mesh.get_aabb()):
					far.append("%s %d" % [id, f])
			n.free()
	_check("%d signs, each its part's word, none mirrored %s" % [signs, bad], signs > 60 and bad.is_empty())
	_check("each on its part %s" % [far], far.is_empty())
	for id: StringName in WiringLooks.TAGS:
		if not ItemCatalog.has(id):
			_check("%s, tagged, is an item" % id, false)

	var hud := CanvasLayer.new()
	root.add_child(hud)
	w.set_hud(hud)
	var spots := {&"and_gate": Vector3i(0, 0, 0), &"hidden_button": Vector3i(4, 0, 0), &"dial": Vector3i(8, 0, 0),
			&"lever": Vector3i(12, 0, 0)}
	for id: StringName in spots:
		w.place_device(spots[id], id, false, true)
	w.show_wrench(false, {"device": spots[&"and_gate"]}, true)
	_check("a part in the hand: the gate looked at says its name (%s)" % w._readout.text,
			w._readout.visible and w._readout.text == "AND gate")
	_check("and no wire shows through walls", not w._xray_cable.visible)
	w.show_wrench(false, {"device": spots[&"and_gate"]}, false)
	_check("nothing of the kind in the hand: no name", not w._readout.visible)
	for id in [&"hidden_button", &"dial"]:
		w.show_wrench(false, {"device": spots[id]}, true)
		_check("%s keeps its secret" % id, not w._readout.visible)
	w.room_parts[spots[&"lever"]] = 1
	w.show_wrench(false, {"device": spots[&"lever"]}, true)
	_check("a trap room's lever says nothing", not w._readout.visible)
	w.room_parts.clear()
	w.show_wrench(false, {"device": spots[&"lever"]}, true)
	_check("a lever of one's own does", w._readout.visible and w._readout.text == "Lever")
	w.show_wrench(true, {"device": spots[&"and_gate"]})
	_check("the wrench reads its sides too", w._readout.text.contains("in: back"))
	_check("the tooltip's group", WiringGuide.group_of(&"and_gate") == "Logic" and WiringGuide.group_of(&"stone") == "")
	print("[looks] %s" % ("passed" if _fails == 0 else "%d FAILED" % _fails))
	quit(1 if _fails > 0 else 0)
