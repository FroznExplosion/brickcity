class_name EstateWallets
extends Node
## What each player has, and the shared lives (Docs/Estate.md 8.2-8.4,
## Docs/EstateNet.md 3.1). All of it in EstateState, per player id:
##
##   "wallet/<pid>"  {gold, score, fb_bricks, fb_plasma, house_bricks, house_plasma}
##       gold          spendable, in the house only; each player their own
##       score         gold earned in a flashback: a score there, put in the
##                     relic's chained chest at its end ("chest/<relic>/<pid>"),
##                     taken out in the house (`take_chest`)
##       fb_*          flashback bricks and plasma: fresh at each flashback's
##                     start, through its acts, gone at its end
##       house_*       house bricks and plasma: kept through the story; nothing
##                     from a flashback is ever added to them
##   "lives"         one shared pool
##   "flashback"     {relic, bricks, plasma} while one runs, else absent
##
## Host-run: every change goes through a function here (add, spend, earn_gold,
## lose_life, flashback_start / _end, take_chest), which acts a command. Small
## changes (a beam burning plasma every tick) are gathered on the host and sent
## at most every SEND_EVERY seconds per player: the host reads its own unsent
## numbers, a client the last ones sent.

const FIELDS := ["gold", "score", "fb_bricks", "fb_plasma", "house_bricks", "house_plasma"]
const SEND_EVERY := 0.2

const WALLET := &"wallet"
const LIVES := &"lives"
const FLASHBACK := &"flashback"
const FLASHBACK_END := &"flashback_end"
const CHEST_TAKE := &"chest_take"

var net: EstateNet
var players: EstatePlayers

var _pending := {}     # host: pid -> wallet not sent yet
var _sent_at := {}     # host: pid -> clock


func _ready() -> void:
	net.handle(WALLET, func(args: Array, _from: int) -> void:
		net.state.set_value("wallet/%d" % int(args[0]), (args[1] as Dictionary).duplicate()))
	net.handle(LIVES, func(args: Array, _from: int) -> void:
		net.state.set_value("lives", int(args[0])))
	net.handle(FLASHBACK, _on_flashback)
	net.handle(FLASHBACK_END, _on_flashback_end)
	net.handle(CHEST_TAKE, _on_chest_take)
	net.on_request(CHEST_TAKE, func(args: Array, from: int) -> void:
		var pid := int(args[1])
		if EstatePlayers.peer_of(pid) == from:
			take_chest(pid, String(args[0])))
	# Every player has a wallet from the moment they join (host).
	net.state.changed.connect(func(key: String, _v: Variant) -> void:
		if key == "players" and net.decides():
			_ensure_all.call_deferred())
	if net.decides():
		_ensure_all.call_deferred()


# --------------------------------------------------------------------------- reading

## The wallet of `pid` (a copy). On the host, with its unsent changes.
func wallet(pid: int) -> Dictionary:
	if _pending.has(pid):
		return (_pending[pid] as Dictionary).duplicate()
	var w: Variant = net.state.get_value("wallet/%d" % pid)
	return (w as Dictionary).duplicate() if w is Dictionary else _empty()


func get_value(pid: int, field: String) -> float:
	return float(wallet(pid).get(field, 0.0))


func lives() -> int:
	return int(net.state.get_value("lives", 0))


func in_flashback() -> bool:
	return net.state.has("flashback")


## The pool bricks and plasma come from and go to now.
func bricks_field() -> String:
	return "fb_bricks" if in_flashback() else "house_bricks"


func plasma_field() -> String:
	return "fb_plasma" if in_flashback() else "house_plasma"


func chest(relic: String, pid: int) -> float:
	return float(net.state.get_value("chest/%s/%d" % [relic, pid], 0.0))


# --------------------------------------------------------------------------- host-run

## Add (or with a negative amount, take) to a player's field; never below 0.
func add(pid: int, field: String, amount: float) -> void:
	if not net.decides() or not field in FIELDS or amount == 0.0:
		return
	if not players.has_player(pid):
		return
	var w := wallet(pid)
	w[field] = maxf(float(w.get(field, 0.0)) + amount, 0.0)
	_pending[pid] = w


## Take `amount` if the player has it all; false (and nothing taken) if not.
func spend(pid: int, field: String, amount: float) -> bool:
	if not net.decides() or get_value(pid, field) < amount:
		return false
	add(pid, field, -amount)
	return true


## Gold earned: spendable in the house, a score in a flashback.
func earn_gold(pid: int, amount: float) -> void:
	add(pid, "score" if in_flashback() else "gold", amount)


func set_lives(n: int) -> void:
	if net.decides():
		net.act(LIVES, [maxi(n, 0)])


## A player went down: one life from the pool. False: there was none (a wipe).
func lose_life() -> bool:
	if not net.decides():
		return false
	var n := lives()
	if n <= 0:
		return false
	set_lives(n - 1)
	return true


## A flashback starts: every player's flashback pools fresh, score 0; the
## lives pool set.
func flashback_start(relic: String, bricks: float, plasma: float, start_lives: int) -> void:
	if not net.decides():
		return
	flush()
	net.act(FLASHBACK, [relic, bricks, plasma])
	set_lives(start_lives)


## It ends: each player's score into the relic's chest, the flashback pools gone.
func flashback_end() -> void:
	if not net.decides() or not in_flashback():
		return
	flush()
	net.act(FLASHBACK_END, [])


## In the house: a player takes their gold out of a relic's chest.
func take_chest(pid: int, relic: String) -> void:
	if not net.decides():
		net.ask(CHEST_TAKE, [relic, pid])
		return
	if chest(relic, pid) <= 0.0 or in_flashback():
		return
	flush()
	net.act(CHEST_TAKE, [relic, pid])


## Send every unsent change now (before a command that reads the wallets).
func flush() -> void:
	for pid in _pending.keys():
		_send(int(pid))


func _physics_process(_delta: float) -> void:
	if _pending.is_empty():
		return
	var now := EstateNet.clock()
	for pid in _pending.keys():
		if now - float(_sent_at.get(pid, -INF)) >= SEND_EVERY:
			_send(int(pid))


func _send(pid: int) -> void:
	var w: Dictionary = _pending[pid]
	_pending.erase(pid)
	_sent_at[pid] = EstateNet.clock()
	net.act(WALLET, [pid, w])


func _ensure_all() -> void:
	for pid in players.all_pids():
		if not net.state.has("wallet/%d" % pid) and not _pending.has(pid):
			var w := _empty()
			var fb: Variant = net.state.get_value("flashback")
			if fb is Dictionary:
				w.fb_bricks = float(fb.bricks)
				w.fb_plasma = float(fb.plasma)
			net.act(WALLET, [int(pid), w])


static func _empty() -> Dictionary:
	var w := {}
	for f in FIELDS:
		w[f] = 0.0
	return w


# --------------------------------------------------------------------------- commands

func _on_flashback(args: Array, _from: int) -> void:
	net.state.set_value("flashback", {"relic": String(args[0]),
			"bricks": float(args[1]), "plasma": float(args[2])})
	for key in net.state.keys_under("wallet/"):
		var w: Dictionary = (net.state.get_value(key) as Dictionary).duplicate()
		w.score = 0.0
		w.fb_bricks = float(args[1])
		w.fb_plasma = float(args[2])
		net.state.set_value(key, w)


func _on_flashback_end(_args: Array, _from: int) -> void:
	var fb: Dictionary = net.state.get_value("flashback", {})
	var relic := String(fb.get("relic", ""))
	for key in net.state.keys_under("wallet/"):
		var pid := String(key).get_slice("/", 1)
		var w: Dictionary = (net.state.get_value(key) as Dictionary).duplicate()
		if float(w.score) > 0.0:
			var ck := "chest/%s/%s" % [relic, pid]
			net.state.set_value(ck, float(net.state.get_value(ck, 0.0)) + float(w.score))
		w.score = 0.0
		w.fb_bricks = 0.0
		w.fb_plasma = 0.0
		net.state.set_value(key, w)
	net.state.erase("flashback")


func _on_chest_take(args: Array, _from: int) -> void:
	var ck := "chest/%s/%d" % [String(args[0]), int(args[1])]
	var key := "wallet/%d" % int(args[1])
	var w: Dictionary = (net.state.get_value(key, _empty()) as Dictionary).duplicate()
	w.gold = float(w.get("gold", 0.0)) + float(net.state.get_value(ck, 0.0))
	net.state.set_value(key, w)
	net.state.erase(ck)
