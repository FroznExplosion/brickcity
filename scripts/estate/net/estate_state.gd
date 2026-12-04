class_name EstateState
extends RefCounted
## The estate's game state as plain data the host owns (Docs/EstateNet.md 3).
##
## One format for three uses: the hub save, a mission checkpoint, and a late
## joiner's starting point. It is a dictionary of plain values (numbers,
## strings, arrays, dictionaries, vectors): whatever var_to_bytes carries.
##
## Only command handlers change it (EstateNet.handle), and they run on every
## machine in the host's order, so every machine holds the same state. Nothing
## else calls set_value: a change that skips the command stream is a change
## the other machines never see.
##
## Keys are short paths by convention: "peers", "room/Parlour", "ghost/3",
## "purse". Each system owns its prefix.

## A key was set or erased (value null) by a command.
signal changed(key: String, value: Variant)

var data := {}


func get_value(key: String, default: Variant = null) -> Variant:
	return data.get(key, default)


func has(key: String) -> bool:
	return data.has(key)


## Only from a command handler (see the class note).
func set_value(key: String, value: Variant) -> void:
	data[key] = value
	changed.emit(key, value)


func erase(key: String) -> void:
	if data.erase(key):
		changed.emit(key, null)


## Every key under `prefix` ("ghost/"), in key order.
func keys_under(prefix: String) -> Array:
	var out: Array = []
	for k in data:
		if String(k).begins_with(prefix):
			out.append(k)
	out.sort()
	return out


## A deep copy: what is saved, checkpointed, or sent to a joiner.
func to_data() -> Dictionary:
	return data.duplicate(true)


## Replace everything (a load, or a joiner's welcome). Emits nothing: the
## owner applies the whole state at once (EstateNet.joined).
func from_data(d: Dictionary) -> void:
	data = d.duplicate(true)


## A number that is equal on two machines exactly when their states are:
## keys sorted at every level, so insertion order does not matter.
func digest() -> int:
	return hash(var_to_str(_sorted(data)))


static func _sorted(v: Variant) -> Variant:
	if v is Dictionary:
		var keys: Array = (v as Dictionary).keys()
		keys.sort_custom(func(a: Variant, b: Variant) -> bool: return str(a) < str(b))
		var out: Array = []
		for k in keys:
			out.append([k, _sorted(v[k])])
		return out
	if v is Array:
		var out: Array = []
		for x in v:
			out.append(_sorted(x))
		return out
	return v
