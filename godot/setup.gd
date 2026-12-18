extends Node2D
## The "Get in position" screen: the first thing shown when the game opens, before the
## menu. Your skeleton is on the left as usual, and the right half is a short list that
## ticks off as the camera finds you: tracker connected, head and shoulders, hips, hands.
## When everything has been right for a moment you get a few seconds to move your hands
## and watch the skeleton follow, and then the game goes on to the menu by itself.
##
## Why it exists: the tracker takes several seconds to start, and a player standing too
## close or half out of the picture is tracked badly. Without this screen a round could be
## started before the game could see the player at all.
##
## How it fits with the other files:
##   main.gd       shows this node only while its state is SETUP, sends key presses here
##                 (key_pressed), and opens the menu when this screen is done (open_menu).
##   skeleton.gd   holds the newest body points from the tracker, which are checked here.
##   menu.gd       the P key in the menu comes back to this screen.
##
## The checking itself (position_check) is a static function, so tests/test_setup.gd can
## try it on made-up bodies without a scene or a camera.

const WHITE := Color(1, 1, 1)
const MUTED := Color(0.56, 0.56, 0.56)
const GOOD := Color(0.36, 0.86, 0.56)  # skeleton.gd's GOOD

# The same three text sizes as hud.gd.
const SMALL := 15
const MEDIUM := 22
const LARGE := 48

const SCREEN := Vector2(1280, 720)
const RIGHT_MIDDLE := 960.0  # the middle of the right half of the screen
const LIST_X := 800.0
const LIST_Y := 270.0  # baseline of the first line of the list
const LIST_STEP := 46.0

## Everything must stay right for this long before the game moves on, so one lucky frame
## while you are still walking backwards does not count.
const HOLD_SECONDS := 1.5
## After that, this long to move your hands and see the skeleton follow before the menu.
const TRY_SECONDS := 4.0

# Body points, numbered as MediaPipe numbers them.
const NOSE := 0
const LEFT_SHOULDER := 11
const RIGHT_SHOULDER := 12
const LEFT_WRIST := 15
const RIGHT_WRIST := 16
const LEFT_HIP := 23
const RIGHT_HIP := 24

const SURE := 0.5  # how sure the tracker must be of a point (0 to 1) for it to count
const EDGE := 0.02  # a point this close to the edge of the picture counts as cut off
# The width of your shoulders as a share of the picture's width says how far away you are.
const TOO_CLOSE := 0.42
const TOO_FAR := 0.07
# Your shoulders should be somewhere in the middle part of the picture, left to right.
const MIDDLE_FROM := 0.25
const MIDDLE_TO := 0.75

var held := 0.0  # seconds everything has been right in a row
var trying := -1.0  # seconds left of trying your hands out, below 0 while still checking
var result := {}  # the newest answer from position_check

@onready var game: Node2D = get_parent()
@onready var skeleton: Node2D = get_node("../Skeleton")
@onready var font: Font = game.font
# Found by its path and not by its name, as in menu.gd, so the test can load this script.
@onready var receiver: Node = get_node("/root/PoseReceiver")


## True when a body point is one the tracker is sure of and is inside the picture.
static func in_picture(points: Array, sure: Array, number: int) -> bool:
	if number >= points.size() or number >= sure.size():
		return false
	var point: Vector2 = points[number]
	var how_sure: float = sure[number]
	return how_sure >= SURE and point.x >= EDGE and point.x <= 1.0 - EDGE and point.y >= EDGE and point.y <= 1.0 - EDGE


## Looks at one set of body points and says what is in the picture and what to do next.
## points are 33 positions, 0 to 1 across and down the camera picture, and sure is how
## sure the tracker is of each one. Returns:
##   "head", "hips", "hands"   true or false, one for each line of the list
##   "ready"                   true when all three are true and the distance is right
##   "advice"                  one short sentence for the player
static func position_check(points: Array, sure: Array) -> Dictionary:
	var shoulders := in_picture(points, sure, LEFT_SHOULDER) and in_picture(points, sure, RIGHT_SHOULDER)
	var head := shoulders and in_picture(points, sure, NOSE)
	var hips := in_picture(points, sure, LEFT_HIP) and in_picture(points, sure, RIGHT_HIP)
	var hands := in_picture(points, sure, LEFT_WRIST) and in_picture(points, sure, RIGHT_WRIST)
	var answer := {"head": head, "hips": hips, "hands": hands, "ready": false, "advice": ""}
	if not shoulders:
		answer["advice"] = "Stand in front of the camera"
		return answer
	var left: Vector2 = points[LEFT_SHOULDER]
	var right: Vector2 = points[RIGHT_SHOULDER]
	var width := absf(left.x - right.x)
	var middle := (left.x + right.x) / 2.0
	if width > TOO_CLOSE or not head or not hips:
		answer["advice"] = "Step back until your head and hips are in the picture"
	elif width < TOO_FAR:
		answer["advice"] = "Come closer to the camera"
	elif middle < MIDDLE_FROM or middle > MIDDLE_TO:
		answer["advice"] = "Move to the middle of the picture"
	elif not hands:
		answer["advice"] = "Hold both hands up in your guard"
	else:
		answer["ready"] = true
		answer["advice"] = "Hold it there"
	return answer


## Called by main.gd each time this screen comes up.
func begin() -> void:
	held = 0.0
	trying = -1.0
	result = {}


## main.gd sends every key here while this screen is showing, except F and Esc.
func key_pressed(key: int) -> void:
	if key == KEY_ENTER or key == KEY_KP_ENTER or key == KEY_SPACE:
		game.open_menu()


func _process(delta: float) -> void:
	if not visible:
		return
	queue_redraw()
	if not _body_seen():
		# The body has gone, so start the checks again from the top.
		result = {}
		held = 0.0
		trying = -1.0
		return
	result = position_check(skeleton.target, skeleton.visibility)
	if trying >= 0.0:
		# The position was right. Punching takes the hands out of the guard and can turn
		# the body, so nothing is checked again here: the time just runs down.
		trying -= delta
		if trying < 0.0:
			game.open_menu()
		return
	held = held + delta if result["ready"] else 0.0
	if held >= HOLD_SECONDS:
		trying = TRY_SECONDS


## True while fresh body points are arriving from the tracker.
func _body_seen() -> bool:
	return receiver.connected and skeleton.target.size() == 33 and Time.get_ticks_msec() / 1000.0 - skeleton.last_pose_time < 1.0


func _draw() -> void:
	_centred("Get in position", RIGHT_MIDDLE, 150.0, LARGE, WHITE)
	_centred("The game needs to see you from your head to your hips", RIGHT_MIDDLE, 186.0, SMALL, MUTED)
	var seen := _body_seen()
	_list_line(0, "Tracker connected", receiver.connected)
	# Once the position has been right, the list stays ticked while you try your hands.
	var set_up := seen and trying >= 0.0
	_list_line(1, "Head and shoulders in the picture", set_up or (seen and result["head"]))
	_list_line(2, "Hips in the picture", set_up or (seen and result["hips"]))
	_list_line(3, "Both hands in the picture", set_up or (seen and result["hands"]))
	var advice := "Starting the camera. This can take 20 seconds."
	if set_up:
		advice = "You are set. Move your hands and watch them follow."
	elif seen:
		advice = result["advice"]
	elif receiver.connected:
		advice = "Stand in front of the camera"
	_centred(advice, RIGHT_MIDDLE, 500.0, MEDIUM, WHITE)
	# A thin line under the advice fills up while everything is right, then runs down
	# again over the seconds you have to try your hands.
	var filled := clampf(held / HOLD_SECONDS, 0.0, 1.0)
	if set_up:
		filled = clampf(trying / TRY_SECONDS, 0.0, 1.0)
		_centred("The menu opens in %d" % ceili(trying), RIGHT_MIDDLE, 556.0, SMALL, MUTED)
	var bar := Rect2(RIGHT_MIDDLE - 120.0, 522.0, 240.0, 4.0)
	draw_rect(bar, Color(0.2, 0.2, 0.2))
	draw_rect(Rect2(bar.position, Vector2(bar.size.x * filled, bar.size.y)), GOOD)
	_centred("Enter  skip, the keys still work without a camera     F  full screen     Esc  quit", SCREEN.x / 2.0, 700.0, SMALL, MUTED)


## One line of the list: a small square, filled green when that thing is right.
func _list_line(number: int, text: String, done: bool) -> void:
	var y := LIST_Y + LIST_STEP * number
	var square := Rect2(LIST_X, y - 16.0, 16.0, 16.0)
	if done:
		draw_rect(square, GOOD)
	else:
		draw_rect(square, MUTED, false, 2.0)
	draw_string(font, Vector2(LIST_X + 32.0, y), text, HORIZONTAL_ALIGNMENT_LEFT, -1, MEDIUM, WHITE if done else MUTED)


func _centred(text: String, middle_x: float, y: float, size: int, colour: Color) -> void:
	var width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	draw_string(font, Vector2(middle_x - width / 2.0, y), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, colour)
