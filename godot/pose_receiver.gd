extends Node
## Connects to the tracker's WebSocket server and turns its messages into signals.
## Loaded automatically as "PoseReceiver" (Project Settings, Globals / Autoload).
## To use the MultiPlay group's server later, change URL below.

## points: 33 items of [x, y, visibility]. x and y are 0 to 1 in the mirrored camera picture.
signal pose(points: Array, aspect: float)
## An early hit: a punch is landing but has not been named yet. React to it at once.
## info: {"id": int, "hand": "left"/"right", "lead": bool, "intensity": 0 to 1}
signal hit(info: Dictionary)
## A named punch, a few frames after its hit.
## info: {"hand": "left"/"right", "technique": "jab"/"cross"/"hook"/"uppercut"/"punch",
##        "lead": bool, "intensity": 0 to 1, "id": int, "early": bool}
## "early" is true when a hit with the same id was already sent for this punch.
signal strike(info: Dictionary)
signal connection_changed(connected: bool)

const URL := "ws://127.0.0.1:8765"
const RETRY_SECONDS := 1.0

var connected := false
var pose_rate := 0.0  # skeleton frames per second arriving from the tracker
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


func _handle(text: String) -> void:
	var msg: Variant = JSON.parse_string(text)
	if typeof(msg) != TYPE_DICTIONARY or not msg.has("type"):
		return
	match msg["type"]:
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
