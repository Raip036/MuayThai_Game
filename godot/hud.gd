extends Node2D
## Draws the text on the screen: the top line, the key hints at the bottom, the prompt
## above the bag and the result when a round ends. It only reads values from the game
## (main.gd) and the pad drill (pad_drill.gd). For the training check-in it also draws the
## pages that pages.gd and session.gd describe as lists of [style, text] pairs (see _page).
## The names of the punches it writes come from main.gd, which takes them from punches.gd.

const WHITE := Color(1, 1, 1)
const MUTED := Color(0.56, 0.56, 0.56)
const BAD := Color(1.0, 0.42, 0.42)
const AMBER := Color(1.0, 0.76, 0.28)  # main.gd's LEFT_COLOUR

# Three text sizes for the whole game.
const SMALL := 15
const MEDIUM := 22
const LARGE := 48

const SCREEN := Vector2(1280, 720)
const MARGIN := 32.0
const PROMPT_Y := 112.0  # baseline of the prompt text above the bag

# Check-in pages: a column of left-aligned text in the right half of the screen.
const PAGE_X := 704.0
const PAGE_WIDTH := 512.0
const PAGE_TOP := 150.0  # where a page starts, unless it is too long to fit from there
const PAGE_BOTTOM := 664.0
# style -> [text size, white?, height of one line]
const PAGE_STYLES := {
	"heading": [MEDIUM, true, 34.0], "text": [SMALL, true, 25.0], "muted": [SMALL, false, 25.0],
	"row": [MEDIUM, false, 42.0], "row_current": [MEDIUM, true, 42.0], "big": [LARGE, true, 66.0],
}
const PAGE_GAP := 18.0  # height of a "gap" item

@onready var game: Node2D = get_parent()
@onready var drill: Node = get_node("../PadDrill")
@onready var font: Font = game.font
@onready var pages: Node = get_node("../Pages")
@onready var session: Node = get_node("../Session")


func _process(_delta: float) -> void:
	queue_redraw()


func _draw() -> void:
	# The menu (menu.gd) writes the whole screen itself.
	if game.state == game.State.MENU:
		return
	_top_line()
	_key_hints()
	if game.state == game.State.PAGE:
		# A check-in page, or the get ready, rest or done page of a session.
		_page(pages.lines() if pages.showing else session.lines())
	elif game.state == game.State.FINISHED:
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
	# Left: the four modes. The current one is white and underlined. During a check-in
	# session the modes cannot be changed, so the line shows the session's progress there.
	var x := MARGIN
	var in_session: bool = session.active()
	if in_session:
		draw_string(font, Vector2(x, 36), "Session", HORIZONTAL_ALIGNMENT_LEFT, -1, SMALL, WHITE)
		draw_line(Vector2(x, 45), Vector2(x + _width("Session"), 45), WHITE, 2.0)
		x += _width("Session") + 28.0
		var parts: Array = session.top_left()
		for i in parts.size():
			# "Round 2 of 6" in white, the mode after it in grey.
			var part: String = parts[i]
			draw_string(font, Vector2(x, 36), part, HORIZONTAL_ALIGNMENT_LEFT, -1, SMALL, WHITE if i == 0 else MUTED)
			x += _width(part) + 28.0
	for i in (0 if in_session else 4):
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
	if game.mode != game.Mode.FREE or game.custom_seconds > 0.0:
		numbers = "%s   Score %d" % [_clock(), game.score]
	if in_session and session.top_right() != "":
		# Between the rounds of a session: "Rest 0:42" and the like.
		numbers = session.top_right()
	var right := SCREEN.x - MARGIN
	draw_string(font, Vector2(0, 36), status, HORIZONTAL_ALIGNMENT_RIGHT, right, SMALL, MUTED)
	draw_string(font, Vector2(0, 36), numbers, HORIZONTAL_ALIGNMENT_RIGHT, right - _width(status) - 28.0, SMALL, WHITE)


## Time left in the round as minutes and seconds, for example "0:48".
func _clock() -> String:
	var seconds := 0
	# A check-in page covers the right half but the top line stays, so the clock shows
	# what it showed before the page opened.
	var state: int = game.state_before_page if game.state == game.State.PAGE else game.state
	if state == game.State.PLAYING:
		seconds = ceili(maxf(game.round_left, 0.0))
	elif state == game.State.READY or state == game.State.MENU:
		seconds = int(game.round_seconds())
	return "%d:%02d" % [seconds / 60, seconds % 60]


func _key_hints() -> void:
	# Nothing at the bottom while a round is running, so there is less to look at.
	var free: bool = game.mode == game.Mode.FREE
	if game.state == game.State.PLAYING and not free:
		return
	# Check-in pages and sessions write their own keys on the page.
	if game.state == game.State.PAGE or session.active():
		return
	# With extra punches on, their keys are added if the line still fits: first named in
	# full, then in a shorter form, then left out. The line is longest in Pads.
	var hints := ""
	for extra: String in game.Punches.key_hints(game.extra_punches):
		hints = "Space reset" if free else "Space start"
		hints += "     Tab mode     M menu     C check-in     Q W jab cross     A S hooks     Z X uppercuts" + extra
		if game.mode == game.Mode.PADS:
			hints = "Difficulty: %s (1 2 3)     %s     Left Right slip" % [drill.level_name().to_lower(), hints]
		hints += "     F full screen     Esc quit"
		if _width(hints) <= SCREEN.x - 2.0 * MARGIN:
			break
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
	if game.state == game.State.READY and game.get_ready > 0.0:
		_right_half(str(ceili(game.get_ready)), PROMPT_Y, LARGE, WHITE)
		_right_half("Get ready", PROMPT_Y + 34.0, SMALL, MUTED)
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
	if game.new_best:
		_right_half("New best", y, MEDIUM, AMBER)
		y += 34.0
	for line: String in lines:
		_right_half(line, y, MEDIUM, WHITE)
		y += 34.0
	_right_half("Space to go again     M menu", y + 14.0, SMALL, MUTED)


## A page of plain text in the right half, used by the training check-in. items is a list
## of [style, text] pairs, written top to bottom. The styles are in PAGE_STYLES, and
## "gap" leaves a space. Long text is wrapped to the width of the column.
func _page(items: Array) -> void:
	# First wrap everything and add up the height, so a long page can start higher.
	var rows: Array = []  # [style, one line of text]
	var height := 0.0
	for item: Array in items:
		var style: String = item[0]
		if style == "gap":
			rows.append(["gap", ""])
			height += PAGE_GAP
			continue
		for line: String in _wrap(item[1], PAGE_STYLES[style][0], PAGE_WIDTH):
			rows.append([style, line])
			height += PAGE_STYLES[style][2]
	var y := minf(PAGE_TOP, PAGE_BOTTOM - height)
	for row: Array in rows:
		var style: String = row[0]
		if style == "gap":
			y += PAGE_GAP
			continue
		var text: String = row[1]
		var size: int = PAGE_STYLES[style][0]
		var line_height: float = PAGE_STYLES[style][2]
		# The baseline sits a little below the middle of the line's space.
		var baseline := y + line_height * 0.5 + size * 0.36
		draw_string(font, Vector2(PAGE_X, baseline), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, WHITE if PAGE_STYLES[style][1] else MUTED)
		if style == "row_current":
			# The same underline as the current mode in the top line.
			var width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
			draw_line(Vector2(PAGE_X, baseline + 10.0), Vector2(PAGE_X + width, baseline + 10.0), WHITE, 2.0)
		y += line_height


## Splits text into lines no wider than width, breaking between words. A single word that
## is too wide on its own (a long folder path) is broken between letters.
func _wrap(text: String, size: int, width: float) -> PackedStringArray:
	var lines := PackedStringArray()
	var line := ""
	for word in text.split(" "):
		var longer := word if line == "" else line + " " + word
		if font.get_string_size(longer, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x <= width:
			line = longer
			continue
		if line != "":
			lines.append(line)
		line = word
		while font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x > width and line.length() > 1:
			var cut := line.length() - 1
			while cut > 1 and font.get_string_size(line.left(cut), HORIZONTAL_ALIGNMENT_LEFT, -1, size).x > width:
				cut -= 1
			lines.append(line.left(cut))
			line = line.substr(cut)
	lines.append(line)
	return lines
