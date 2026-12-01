extends Node2D
## Draws the text on the screen: the top line, the key hints at the bottom, the prompt
## above the bag and the result when a round ends. It only reads values from the game
## (main.gd) and the pad drill (pad_drill.gd).

const WHITE := Color(1, 1, 1)
const MUTED := Color(0.56, 0.56, 0.56)
const BAD := Color(1.0, 0.42, 0.42)

# Three text sizes for the whole game.
const SMALL := 15
const MEDIUM := 22
const LARGE := 48

const SCREEN := Vector2(1280, 720)
const MARGIN := 32.0
const PROMPT_Y := 112.0  # baseline of the prompt text above the bag

@onready var game: Node2D = get_parent()
@onready var drill: Node = get_node("../PadDrill")
@onready var font: Font = game.font


func _process(_delta: float) -> void:
	queue_redraw()


func _draw() -> void:
	_top_line()
	_key_hints()
	if game.state == game.State.FINISHED:
		_summary()
	else:
		_prompt()
	if game.hurt > 0.0:
		# A shot landed on you: a thin red frame around the screen for a moment.
		draw_rect(Rect2(Vector2(2, 2), SCREEN - Vector2(4, 4)), BAD, false, 4.0)


## Text centred in the right half of the screen, where the bag and the coach are.
func _right_half(text: String, y: float, size: int, colour: Color) -> void:
	draw_string(font, Vector2(SCREEN.x / 2.0, y), text, HORIZONTAL_ALIGNMENT_CENTER, SCREEN.x / 2.0, size, colour)


func _width(text: String) -> float:
	return font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, SMALL).x


func _top_line() -> void:
	# Left: the four modes. The current one is white and underlined.
	var x := MARGIN
	for i in 4:
		var label: String = game.MODE_NAMES[i]
		var current: bool = game.mode == i
		draw_string(font, Vector2(x, 36), label, HORIZONTAL_ALIGNMENT_LEFT, -1, SMALL, WHITE if current else MUTED)
		if current:
			draw_line(Vector2(x, 45), Vector2(x + _width(label), 45), WHITE, 2.0)
		x += _width(label) + 28.0

	# Right: time left and score in white, then the tracker status in grey.
	var status := "No tracker, keys work"
	if PoseReceiver.connected:
		status = "Tracker %d fps" % roundi(PoseReceiver.pose_rate)
	var numbers := "Punches %d   Score %d" % [game.total_punches, game.score]
	if game.mode != game.Mode.FREE:
		numbers = "%s   Score %d" % [_clock(), game.score]
	var right := SCREEN.x - MARGIN
	draw_string(font, Vector2(0, 36), status, HORIZONTAL_ALIGNMENT_RIGHT, right, SMALL, MUTED)
	draw_string(font, Vector2(0, 36), numbers, HORIZONTAL_ALIGNMENT_RIGHT, right - _width(status) - 28.0, SMALL, WHITE)


## Time left in the round as minutes and seconds, for example "0:48".
func _clock() -> String:
	var seconds := 0
	if game.state == game.State.PLAYING:
		seconds = ceili(maxf(game.round_left, 0.0))
	elif game.state == game.State.READY:
		seconds = int(game.round_seconds())
	return "%d:%02d" % [seconds / 60, seconds % 60]


func _key_hints() -> void:
	# Nothing at the bottom while a round is running, so there is less to look at.
	var free: bool = game.mode == game.Mode.FREE
	if game.state == game.State.PLAYING and not free:
		return
	var hints := "Space reset" if free else "Space start"
	hints += "     Tab mode     Q W jab cross     A S hooks     Z X uppercuts"
	if game.mode == game.Mode.PADS:
		hints = "Difficulty: %s (1 2 3)     %s     Left Right slip" % [drill.level_name().to_lower(), hints]
	hints += "     F full screen     Esc quit"
	draw_string(font, Vector2(0, 700), hints, HORIZONTAL_ALIGNMENT_CENTER, SCREEN.x, SMALL, MUTED)


func _prompt() -> void:
	# Pad mode needs nothing here: the coach's speech bubble and mitts say what to throw.
	if game.mode == game.Mode.PADS:
		return
	var message_showing: bool = game.message_left > 0.0
	if game.mode == game.Mode.FREE:
		# The name of the punch you just threw, in the colour of that hand.
		if message_showing:
			_right_half(game.message, PROMPT_Y, LARGE, game.message_colour)
		return
	if game.state == game.State.READY:
		_right_half("Space to start a %d second round" % int(game.round_seconds()), PROMPT_Y, MEDIUM, MUTED)
		return

	# What to throw, in the colour of the hand to throw it with.
	var colour: Color = game.hand_colour(game.wanted.get("hand", "left"))
	_right_half(game.wanted.get("label", ""), PROMPT_Y, LARGE, colour)
	# The line under it gets shorter as the time to answer runs out.
	var half: float = 120.0 * clampf(game.prompt_left / game.prompt_total, 0.0, 1.0)
	var centre := SCREEN.x * 0.75
	draw_line(Vector2(centre - half, PROMPT_Y + 24), Vector2(centre + half, PROMPT_Y + 24), colour, 2.0)
	# "Wrong hand" or "Too slow" for a moment.
	if message_showing:
		_right_half(game.message, PROMPT_Y + 54, MEDIUM, game.message_colour)


func _summary() -> void:
	# The bag and the coach are hidden when a round ends, so the right half is empty.
	var lines := [
		"Accuracy %.0f%%" % game.accuracy(),
		"Average reaction %.2f s" % game.average_reaction(),
	]
	if game.mode == game.Mode.PADS:
		lines = [
			"Combinations %d done, %d failed" % [drill.combos_done, drill.combos_failed],
			"Clean strikes %d of %d" % [drill.clean, drill.clean + drill.sloppy],
			"Slips %d of %d" % [drill.slips_made, drill.slips_total],
		]
	_right_half("Round over", 262, SMALL, MUTED)
	_right_half("Score %d" % game.score, 324, LARGE, WHITE)
	var y := 376.0
	for line: String in lines:
		_right_half(line, y, MEDIUM, WHITE)
		y += 34.0
	_right_half("Space to go again", y + 14.0, SMALL, MUTED)
