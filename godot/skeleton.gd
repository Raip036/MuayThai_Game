extends Node2D
## Draws the player as a stick figure in the left half of the screen, like a mirror.
##
## The tracker sends 30 to 60 poses a second. This node moves the drawn figure towards the
## newest pose on every screen frame, so it looks smooth even between tracker frames.

const LEFT_COLOUR := Color(1.0, 0.76, 0.28)
const RIGHT_COLOUR := Color(0.33, 0.66, 1.0)
const BODY := Color(1, 1, 1)
const MUTED := Color(0.56, 0.56, 0.56)  # legs, and the smaller text
const BACKGROUND := Color(0.078, 0.078, 0.078)
const GOOD := Color(0.36, 0.86, 0.56)
const BAD := Color(1.0, 0.42, 0.42)

## How quickly the figure catches up with the newest pose. Higher = snappier, lower = smoother.
const FOLLOW_RATE := 34.0
const MIN_VISIBILITY := 0.35
const SLIP_RING := 0.42  # size of the warning ring on your head, in shoulder widths

const ARM_BONES := [[11, 13], [13, 15], [12, 14], [14, 16]]
const LEG_BONES := [[23, 25], [25, 27], [24, 26], [26, 28]]
const FOOT_BONES := [[27, 29], [29, 31], [27, 31], [28, 30], [30, 32], [28, 32]]

## The part of the screen this node may draw in, starting at the node's position.
@export var panel_size := Vector2(640, 616)

var target: Array[Vector2] = []
var shown: Array[Vector2] = []
var visibility: Array[float] = []
var aspect := 4.0 / 3.0
var last_pose_time := -100.0
var flash := {"left": 0.0, "right": 0.0}  # seconds left of the ring around a glove that just punched
# The part of the camera picture being shown: centre and height, in picture units (0 to 1).
# It follows your body slowly, so you fill your half of the screen wherever you stand.
var view_centre := Vector2(0.5, 0.5)
var view_height := 1.0

# Slipping (pad mode). head_base is where your head normally is; it follows you slowly.
# While a shot is coming (threat from 0 to 1) it is frozen, so moving away from it counts.
var head_base := Vector2(0.5, 0.3)
var has_head_base := false
var threat := -1.0
var threat_dir := 1.0  # which way to slip: 1 is your right (right on screen), -1 your left
var threat_flash := 0.0
var threat_ok := true

@onready var font: Font = get_parent().font


func _ready() -> void:
	PoseReceiver.pose.connect(_on_pose)
	PoseReceiver.hit.connect(_on_strike)  # the glove ring shows on the early hit
	PoseReceiver.strike.connect(_on_strike)


func _on_pose(points: Array, new_aspect: float) -> void:
	if points.size() < 33:
		return
	var now := Time.get_ticks_msec() / 1000.0
	var restart := shown.size() < 33 or now - last_pose_time > 0.5
	target.resize(33)
	visibility.resize(33)
	for i in 33:
		var p: Array = points[i]
		target[i] = Vector2(float(p[0]), float(p[1]))
		visibility[i] = float(p[2]) if p.size() > 2 else 1.0
	if restart:
		shown = target.duplicate()
		aspect = new_aspect
		_follow_body(100.0)  # jump straight to the right framing
	aspect = new_aspect
	last_pose_time = now


func _on_strike(info: Dictionary) -> void:
	flash[info["hand"]] = 0.3


func _tracking() -> bool:
	return shown.size() == 33 and Time.get_ticks_msec() / 1000.0 - last_pose_time < 1.0


## Where the head is in the camera picture (0 to 1), or null if it cannot be seen.
## The middle of the ears is steadier than the nose, so it is used when both are visible.
func head_now() -> Variant:
	if not _tracking():
		return null
	if visibility[7] >= MIN_VISIBILITY and visibility[8] >= MIN_VISIBILITY:
		return (shown[7] + shown[8]) / 2.0
	if visibility[0] >= MIN_VISIBILITY:
		return shown[0]
	return null


func _shoulder_span() -> float:
	return maxf(Vector2((shown[11].x - shown[12].x) * aspect, shown[11].y - shown[12].y).length(), 0.02)


## How far the head has moved from its normal place, in shoulder widths.
## x is sideways (either sign), y is down. (0, 0) when the head cannot be seen.
func evade() -> Vector2:
	var head: Variant = head_now()
	if head == null or not has_head_base:
		return Vector2.ZERO
	var move: Vector2 = head - head_base
	return Vector2(move.x * aspect, move.y) / _shoulder_span()


## True when both wrists are up around the chin or higher. Also true if they cannot be seen.
func guard_up() -> bool:
	if not _tracking() or visibility[15] < MIN_VISIBILITY or visibility[16] < MIN_VISIBILITY:
		return true
	var line := (shown[11].y + shown[12].y) / 2.0 + 0.5 * _shoulder_span()
	return shown[15].y < line and shown[16].y < line


## Called by the pad drill when the shot arrives.
func threat_result(slipped: bool) -> void:
	threat = -1.0
	threat_ok = slipped
	threat_flash = 0.5


func _process(delta: float) -> void:
	threat_flash = maxf(threat_flash - delta, 0.0)
	for hand: String in flash:
		flash[hand] = maxf(flash[hand] - delta, 0.0)
	if shown.size() == 33:
		var k := 1.0 - exp(-delta * FOLLOW_RATE)
		for i in 33:
			shown[i] = shown[i].lerp(target[i], k)
		_follow_body(delta)
		var head: Variant = head_now()
		if head != null and threat < 0.0:
			head_base = head_base.lerp(head, 1.0 - exp(-delta * 1.5)) if has_head_base else head
			has_head_base = true
	queue_redraw()


func _area() -> Rect2:
	return Rect2(Vector2(24, 24), panel_size - Vector2(48, 48))


func _follow_body(delta: float) -> void:
	# Frame the head, torso and legs, with room at the sides for the arms to reach.
	# The arms are left out on purpose so the view does not jump when you punch.
	var box := Rect2()
	var found := false
	for i: int in [0, 7, 8, 11, 12, 23, 24, 25, 26, 27, 28]:
		if visibility[i] < MIN_VISIBILITY or target[i].y > 1.0 or target[i].y < 0.0:
			continue
		box = box.expand(target[i]) if found else Rect2(target[i], Vector2.ZERO)
		found = true
	if not found:
		return
	var reach := target[11].distance_to(target[12]) * 1.5
	box = box.grow_individual(reach, reach * 0.55, reach, 0.04)
	var area := _area()
	# Height of picture needed so the box fits both ways. x is scaled by the picture's aspect.
	var wanted_height := maxf(box.size.y, box.size.x * aspect * area.size.y / area.size.x)
	wanted_height = clampf(wanted_height, 0.35, 1.3)
	var k := 1.0 - exp(-delta * 2.5)
	view_centre = view_centre.lerp(box.get_center(), k)
	view_height = lerpf(view_height, wanted_height, k)


func _image_rect() -> Rect2:
	# Where the whole camera picture lands in pixels (it can be bigger than the area we draw in).
	var area := _area()
	var scale_y := area.size.y / view_height
	var size := Vector2(scale_y * aspect, scale_y)
	return Rect2(area.get_center() - view_centre * size, size)


func _ok(i: int) -> bool:
	# Points the model is unsure about, or that are outside the picture, are guesses.
	var p := shown[i]
	return visibility[i] >= MIN_VISIBILITY and p.x >= -0.02 and p.x <= 1.02 and p.y >= -0.02 and p.y <= 1.02


func _glove_centre(wrist: int, index: int, pinky: int) -> Vector2:
	if visibility[index] >= MIN_VISIBILITY and visibility[pinky] >= MIN_VISIBILITY:
		return shown[wrist].lerp((shown[index] + shown[pinky]) / 2.0, 0.7)
	return shown[wrist]


func _bone(a: Vector2, b: Vector2, colour: Color, width: float) -> void:
	draw_line(a, b, colour, width, true)
	draw_circle(a, width / 2.0, colour)
	draw_circle(b, width / 2.0, colour)


## What to do when no tracker is connected. The app given to testers starts the tracker
## itself (tracker_launcher.gd), so there it is only a matter of waiting.
func _no_tracker_hint() -> String:
	if OS.has_feature("editor"):
		return "Run  python tracker.py  in the tracker folder"
	return "Starting the camera. This can take 20 seconds."


func _draw() -> void:
	var stale := Time.get_ticks_msec() / 1000.0 - last_pose_time > 1.0
	if shown.size() < 33 or stale:
		var title := "Waiting for the tracker" if not PoseReceiver.connected else "No body found"
		var hint := _no_tracker_hint() if not PoseReceiver.connected else "Step back until your head and hips are in the camera picture"
		draw_string(font, Vector2(0, panel_size.y / 2 - 8), title, HORIZONTAL_ALIGNMENT_CENTER, panel_size.x, 22, BODY)
		draw_string(font, Vector2(0, panel_size.y / 2 + 20), hint, HORIZONTAL_ALIGNMENT_CENTER, panel_size.x, 15, MUTED)
		return

	var r := _image_rect()
	var pts: Array[Vector2] = []
	pts.resize(33)
	for i in 33:
		pts[i] = r.position + shown[i] * r.size
	# Every size below is based on the shoulder width, so the figure looks right near or far.
	var unit := clampf(pts[11].distance_to(pts[12]), 24.0, 220.0)
	var thick := unit * 0.17

	# Legs and feet first, in grey, so the white torso and arms draw over them.
	for bone: Array in LEG_BONES:
		if _ok(bone[0]) and _ok(bone[1]):
			_bone(pts[bone[0]], pts[bone[1]], MUTED, thick)
	for bone: Array in FOOT_BONES:
		if _ok(bone[0]) and _ok(bone[1]):
			_bone(pts[bone[0]], pts[bone[1]], MUTED, thick * 0.55)

	# Torso: an outline from the shoulders down to the hips.
	var shoulders := _ok(11) and _ok(12)
	if shoulders and _ok(23) and _ok(24):
		_bone(pts[11], pts[23], BODY, thick * 0.7)
		_bone(pts[12], pts[24], BODY, thick * 0.7)
		_bone(pts[23], pts[24], BODY, thick * 0.7)
	if shoulders:
		_bone(pts[11], pts[12], BODY, thick)

	# Head: sized from the ears when they are visible, with a neck down to the shoulders.
	if _ok(0):
		var centre := pts[0]
		var radius := unit * 0.36
		if _ok(7) and _ok(8):
			centre = (pts[7] + pts[8]) / 2.0
			radius = maxf(pts[7].distance_to(pts[8]) * 0.66, unit * 0.28)
		if shoulders:
			_bone((pts[11] + pts[12]) / 2.0, centre, BODY, thick * 0.8)
		draw_circle(centre, radius, BACKGROUND)  # hides the end of the neck inside the head
		draw_arc(centre, radius, 0, TAU, 40, BODY, maxf(thick * 0.45, 3.0), true)
		for eye: int in [2, 5]:
			if _ok(eye):
				draw_circle(pts[eye], maxf(radius * 0.09, 2.0), BODY)

	for bone: Array in ARM_BONES:
		if _ok(bone[0]) and _ok(bone[1]):
			_bone(pts[bone[0]], pts[bone[1]], BODY, thick)

	# Gloves in the two hand colours. A ring opens around a glove that has just punched.
	for item: Array in [["left", 15, 19, 17, LEFT_COLOUR], ["right", 16, 20, 18, RIGHT_COLOUR]]:
		var hand: String = item[0]
		var wrist: int = item[1]
		if not _ok(wrist):
			continue
		var colour: Color = item[4]
		var centre := r.position + _glove_centre(wrist, item[2], item[3]) * r.size
		var size := unit * 0.24
		draw_circle(centre, size, colour)
		var f: float = flash[hand] / 0.3
		if f > 0.0:
			draw_arc(centre, size + unit * 0.3 * (1.0 - f), 0, TAU, 40, colour, 2.0, true)

	_draw_threat(r, unit)


func _draw_threat(r: Rect2, unit: float) -> void:
	# A ring closes in on where your head was. Get your head outside the small circle
	# before the ring reaches it.
	if not has_head_base:
		return
	var centre := r.position + head_base * r.size
	var danger := unit * SLIP_RING
	if threat >= 0.0:
		draw_arc(centre, danger, 0, TAU, 40, BAD, 2.0, true)
		draw_arc(centre, lerpf(danger * 1.8, danger, threat), 0, TAU, 48, BAD, 5.0, true)
		# A green circle and arrow show where to put your head.
		var safe := centre + Vector2(threat_dir * unit * 0.95, unit * 0.12)
		draw_arc(safe, danger * 0.8, 0, TAU, 40, GOOD, 4.0, true)
		var tip := centre + Vector2(threat_dir * (unit * 0.95 - danger * 0.8), unit * 0.12)
		var tail := centre + Vector2(threat_dir * danger, unit * 0.06)
		draw_line(tail, tip, GOOD, 5.0, true)
		draw_line(tip, tip + Vector2(-threat_dir * 14, -11), GOOD, 5.0, true)
		draw_line(tip, tip + Vector2(-threat_dir * 14, 11), GOOD, 5.0, true)
	elif threat_flash > 0.0:
		# For half a second after the shot: green if you slipped it, red if it landed.
		draw_arc(centre, danger, 0, TAU, 40, GOOD if threat_ok else BAD, 5.0, true)
