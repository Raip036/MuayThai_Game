extends Node
## Connects to the tracker's WebSocket server and turns its messages into signals.
## Loaded automatically as "PoseReceiver" (Project Settings, Globals / Autoload).
## To use the MultiPlay group's server later, change URL below.
##
## The tracker also says once, when the game connects, which punches its model can name
## (the "info" message). That list is kept in techniques. A tracker that sends no info
## message is taken to know only the four in BASE_TECHNIQUES.

## points: 33 items of [x, y, visibility]. x and y are 0 to 1 in the mirrored camera picture.
signal pose(points: Array, aspect: float)
## An early hit: a punch is landing but has not been named yet. React to it at once.
## info: {"id": int, "hand": "left"/"right", "lead": bool, "intensity": 0 to 1}
signal hit(info: Dictionary)
## A named punch, a few frames after its hit.
## info: {"hand": "left"/"right", "technique": String, "lead": bool, "intensity": 0 to 1,
##        "id": int, "early": bool}
## "technique" is jab, cross, hook or uppercut, or punch when the type was unclear, and
## shovel, overhand or hammer from a tracker that knows them (see punches.gd).
## "early" is true when a hit with the same id was already sent for this punch. An
## overhand and a hammer fist never have one, and a shovel hook usually has none.
signal strike(info: Dictionary)
signal connection_changed(connected: bool)
## The list in techniques has changed: an info message arrived, or the tracker went away.
signal techniques_changed(techniques: Array[String])

const URL := "ws://127.0.0.1:8765"
const RETRY_SECONDS := 1.0
const BASE_TECHNIQUES: Array[String] = ["jab", "cross", "hook", "uppercut"]

var connected := false
var pose_rate := 0.0  # skeleton frames per second arriving from the tracker
## The punches the connected tracker can name. Back to the base four when it disconnects,
## because the next tracker to connect may have a different model.
var techniques: Array[String] = BASE_TECHNIQUES.duplicate()
var socket := WebSocketPeer.new()
var retry_timer := 0.0
var _pose_count := 0
var _rate_timer := 0.0


func _ready() -> void:
	socket.connect_to_url(URL)


func _process(delta: float) -> void:
	socket.poll()
	var state := socket.get_ready_state()
	if state == WebSocketPeer.STATE_OPEN:
		_set_connected(true)
		while socket.get_available_packet_count() > 0:
			_handle(socket.get_packet().get_string_from_utf8())
	elif state == WebSocketPeer.STATE_CLOSED:
		_set_connected(false)
		retry_timer -= delta
		if retry_timer <= 0.0:
			retry_timer = RETRY_SECONDS
			socket = WebSocketPeer.new()
			socket.connect_to_url(URL)

	_rate_timer += delta
	if _rate_timer >= 0.5:
		pose_rate = _pose_count / _rate_timer
		_pose_count = 0
		_rate_timer = 0.0


func _set_connected(value: bool) -> void:
	if value != connected:
		connected = value
		print("Tracker connected" if value else "Waiting for tracker...")
		connection_changed.emit(value)
		if not value:
			_set_techniques(BASE_TECHNIQUES)


func _set_techniques(names: Array) -> void:
	var cleaned: Array[String] = []
	for item: Variant in names:
		if typeof(item) == TYPE_STRING and not cleaned.has(item):
			cleaned.append(item)
	if cleaned != techniques:
		techniques = cleaned
		print("Tracker techniques: %s" % ", ".join(techniques))
		techniques_changed.emit(techniques)


func _handle(text: String) -> void:
	var msg: Variant = JSON.parse_string(text)
	if typeof(msg) != TYPE_DICTIONARY or not msg.has("type"):
		return
	match msg["type"]:
		"info":
			# Sent once when the game connects: {"type": "info", "techniques": ["jab", ...]}
			var names: Variant = msg.get("techniques")
			if typeof(names) == TYPE_ARRAY:
				_set_techniques(names)
		"pose":
			_pose_count += 1
			pose.emit(msg["points"], float(msg.get("aspect", 16.0 / 9.0)))
		"hit":
			var hit_hand := str(msg.get("hand", "left"))
			hit.emit({
				"id": int(msg.get("id", 0)),
				"hand": hit_hand,
				"lead": bool(msg.get("lead", hit_hand == "left")),
				"intensity": float(msg.get("intensity", 0.5)),
			})
		"event":
			var hand := str(msg.get("hand", "left"))
			var info := {
				"id": int(msg.get("id", 0)),
				"early": bool(msg.get("early", false)),
				"hand": hand,
				"technique": str(msg.get("technique", "punch")),
				"lead": bool(msg.get("lead", hand == "left")),
				"intensity": float(msg.get("intensity", 0.5)),
			}
			print("%s from %s hand (%.2f)" % [info["technique"], hand, info["intensity"]])
			strike.emit(info)
