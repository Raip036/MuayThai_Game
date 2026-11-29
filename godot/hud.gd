extends Node2D
## Draws everything that is not the player or the bag: top bar, the cards on the right,
## pop-up texts and the end-of-round summary. It only reads values from the game (main.gd).

const TEXT := Color(0.91, 0.93, 0.96)
const MUTED := Color(0.54, 0.57, 0.64)
const PANEL := Color(0.105, 0.12, 0.16)
const LINE := Color(1, 1, 1, 0.08)
const ACCENT := Color(1.0, 0.76, 0.28)
const GOOD := Color(0.36, 0.86, 0.56)

const COLUMN_X := 932.0
const COLUMN_W := 316.0

var pops: Array[Dictionary] = []

@onready var game: Node2D = get_parent()
@onready var drill: Node = get_node("../PadDrill")
@onready var font: Font = ThemeDB.fallback_font


## Shows a short message that floats up from the bag and fades.
func pop(text: String, colour: Color) -> void:
	for p in pops:
		p["lift"] += 44.0  # older messages move up out of the way
	pops.append({"text": text, "colour": colour, "age": 0.0, "lift": 0.0})


func _process(delta: float) -> void:
	for p in pops:
		p["age"] += delta
	pops = pops.filter(func(p: Dictionary) -> bool: return p["age"] < 1.0)
	queue_redraw()


func _text(text: String, pos: Vector2, size: int, colour: Color, align := HORIZONTAL_ALIGNMENT_LEFT, width := -1.0) -> void:
	draw_string(font, pos, text, align, width, size, colour)


func _fit(text: String, width: float, size: int) -> int:
	# Largest font size, up to `size`, at which the text fits in `width`.
	while size > 12 and font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x > width:
		size -= 2
	return size


func _card(rect: Rect2, colour := PANEL, radius := 14, border := LINE) -> void:
	var box := StyleBoxFlat.new()
	box.bg_color = colour
	box.set_corner_radius_all(radius)
	box.border_color = border
	box.set_border_width_all(1)
	draw_style_box(box, rect)


func _bar(rect: Rect2, fraction: float, colour: Color) -> void:
	_card(rect, Color(1, 1, 1, 0.07), int(rect.size.y / 2), Color(0, 0, 0, 0))
	var w := rect.size.x * clampf(fraction, 0.0, 1.0)
	if w >= rect.size.y:
		_card(Rect2(rect.position, Vector2(w, rect.size.y)), colour, int(rect.size.y / 2), Color(0, 0, 0, 0))


func _draw() -> void:
	_top_bar()
	_prompt_card(Rect2(COLUMN_X, 72, COLUMN_W, 164))
	_score_card(Rect2(COLUMN_X, 248, COLUMN_W, 104))
	_tally_card(Rect2(COLUMN_X, 364, COLUMN_W, 176))
	_history_card(Rect2(COLUMN_X, 552, COLUMN_W, 124))
	_text("Space  start    Tab  mode    1 2 3  pad difficulty    Q W  jab cross    A S  hooks    Z X  uppercuts    Arrows  slip    F  full screen    Esc  quit",
		Vector2(0, 706), 13, MUTED, HORIZONTAL_ALIGNMENT_CENTER, 1280)
	_pops()
	if game.hurt > 0.0:
		# A shot landed on you: the whole screen flashes red.
		draw_rect(Rect2(-20, -20, 1320, 760), Color(1.0, 0.15, 0.15, 0.35 * game.hurt))
	if game.state == game.State.FINISHED:
		_summary()


func _top_bar() -> void:
	_text("MUAY THAI SIMULATOR", Vector2(32, 40), 19, TEXT)
	_text("prototype 2", Vector2(262, 40), 14, MUTED)

	# Mode tabs. The current one is filled.
	for i in 4:
		var rect := Rect2(484 + i * 120, 18, 112, 32)
		var active: bool = game.mode == i
		_card(rect, ACCENT if active else PANEL, 16, Color(0, 0, 0, 0) if active else LINE)
		_text(game.MODE_NAMES[i], Vector2(rect.position.x, 40), 14, Color(0.1, 0.08, 0.02) if active else MUTED,
			HORIZONTAL_ALIGNMENT_CENTER, rect.size.x)

	var connected: bool = PoseReceiver.connected
	var rect := Rect2(1048, 18, 200, 32)
	_card(rect, PANEL, 16)
	draw_circle(Vector2(1068, 34), 5.0, GOOD if connected else ACCENT)
	var status := "Tracker  %d fps" % roundi(PoseReceiver.pose_rate) if connected else "No tracker, keys work"
	_text(status, Vector2(1082, 39), 14, TEXT if connected else MUTED)


func _prompt_card(rect: Rect2) -> void:
	_card(rect)
	var x := rect.position.x + 20
	var inner := rect.size.x - 40
	var label := ""
	var big := ""
	var sub := ""
	var colour := TEXT
	if game.mode == game.Mode.FREE:
		label = "FREE BAG"
		sub = "Every punch is named and counted"
		big = "HIT THE BAG"
		colour = MUTED
		if not game.history.is_empty() and game.history[0]["age"] < 1.2:
			big = game.history[0]["label"]
			colour = game.history[0]["colour"]
	elif game.state == game.State.READY:
		label = game.MODE_NAMES[game.mode]
		big = "READY"
		sub = "Press Space for a %d second round" % int(game.round_seconds())
		if game.mode == game.Mode.PADS:
			label = "PADS    difficulty: %s" % drill.level_name()
			sub = "Keys 1 2 3 change difficulty. Space starts."
	elif game.mode == game.Mode.PADS and game.state == game.State.PLAYING:
		_combination(rect)
		return
	elif game.state == game.State.PLAYING:
		label = "THROW"
		big = game.wanted.get("label", "")
		colour = game.hand_colour(game.wanted.get("hand", "left"))
	else:
		label = "ROUND OVER"
		big = "SCORE %d" % game.score
		sub = "Press Space to play again"

	_text(label, Vector2(x, rect.position.y + 32), 14, MUTED)
	var size := _fit(big, inner, 52)
	_text(big, Vector2(x, rect.position.y + 98), size, colour)
	if game.mode != game.Mode.FREE and game.state == game.State.PLAYING:
		# Time left to answer this prompt.
		_bar(Rect2(x, rect.end.y - 34, inner, 10), game.prompt_left / game.prompt_total, colour)
	else:
		_text(sub, Vector2(x, rect.end.y - 24), 14, MUTED)


func _combination(rect: Rect2) -> void:
	# Pad mode: the combination as a row of chips. Done ones are green, the current one is
	# outlined in the colour of the hand to throw.
	var x := rect.position.x + 20
	var inner := rect.size.x - 40
	_text("COMBINATION", Vector2(x, rect.position.y + 32), 14, MUTED)
	_text(drill.level_name(), Vector2(x, rect.position.y + 32), 14, ACCENT, HORIZONTAL_ALIGNMENT_RIGHT, inner)
	var cx := x
	var cy := rect.position.y + 48
	for i in drill.steps.size():
		var step: Dictionary = drill.steps[i]
		var word: String = step["label"]
		var w := font.get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x + 22
		if cx + w > x + inner:
			cx = x
			cy += 36
		var chip := Rect2(cx, cy, w, 28)
		var colour: Color = ACCENT if step["type"] == "slip" else game.hand_colour(step["hand"])
		if i < drill.index:
			_card(chip, GOOD, 14, Color(0, 0, 0, 0))
			_text(word, Vector2(cx, cy + 20), 15, Color(0.05, 0.12, 0.08), HORIZONTAL_ALIGNMENT_CENTER, w)
		elif i == drill.index:
			_card(chip, Color(colour, 0.16), 14, colour)
			_text(word, Vector2(cx, cy + 20), 15, colour, HORIZONTAL_ALIGNMENT_CENTER, w)
		else:
			_card(chip, Color(1, 1, 1, 0.05), 14, Color(0, 0, 0, 0))
			_text(word, Vector2(cx, cy + 20), 15, MUTED, HORIZONTAL_ALIGNMENT_CENTER, w)
		cx += w + 8
	_bar(Rect2(x, rect.end.y - 26, inner, 10), drill.step_fraction(), ACCENT)


func _score_card(rect: Rect2) -> void:
	_card(rect)
	var third := rect.size.x / 3.0
	var last := "TIME"
	var last_value := "%d" % ceili(maxf(game.round_left, 0.0))
	if game.mode == game.Mode.FREE:
		last = "PUNCHES"
		last_value = str(game.total_punches)
	elif game.state != game.State.PLAYING:
		last_value = "%d" % int(game.round_seconds())
	var cells := [["SCORE", str(game.score), TEXT], ["COMBO", "x%d" % game.combo, ACCENT if game.combo >= 3 else TEXT], [last, last_value, TEXT]]
	for i in 3:
		var cx := rect.position.x + third * i
		_text(cells[i][0], Vector2(cx, rect.position.y + 32), 13, MUTED, HORIZONTAL_ALIGNMENT_CENTER, third)
		_text(cells[i][1], Vector2(cx, rect.position.y + 78), 38, cells[i][2], HORIZONTAL_ALIGNMENT_CENTER, third)
		if i > 0:
			draw_line(Vector2(cx, rect.position.y + 20), Vector2(cx, rect.end.y - 20), LINE, 1.0)


func _tally_card(rect: Rect2) -> void:
	_card(rect)
	var x := rect.position.x + 20
	_text("PUNCH TYPES", Vector2(x, rect.position.y + 32), 13, MUTED)
	var most := 1
	for key: String in ["jab", "cross", "hook", "uppercut"]:
		most = maxi(most, game.tally[key])
	var y := rect.position.y + 60
	for key: String in ["jab", "cross", "hook", "uppercut"]:
		var count: int = game.tally[key]
		_text(key.capitalize(), Vector2(x, y), 16, TEXT)
		_bar(Rect2(x + 92, y - 11, 150, 10), float(count) / most, ACCENT)
		_text(str(count), Vector2(rect.end.x - 60, y), 16, TEXT, HORIZONTAL_ALIGNMENT_RIGHT, 40)
		y += 25
	var foot := "Unclear punches  %d" % game.tally["punch"]
	if game.mode == game.Mode.PADS:
		foot = "Combos %d     Sloppy %d     Slips %d of %d" % [drill.combos_done, drill.sloppy, drill.slips_made, drill.slips_total]
	elif game.mode != game.Mode.FREE:
		foot = "Correct %d     Wrong %d     Missed %d" % [game.correct, game.wrong, game.missed]
	_text(foot, Vector2(x, rect.end.y - 14), 13, MUTED)


func _history_card(rect: Rect2) -> void:
	_card(rect)
	var x := rect.position.x + 20
	_text("LAST PUNCHES", Vector2(x, rect.position.y + 32), 13, MUTED)
	_text("power", Vector2(rect.end.x - 100, rect.position.y + 32), 13, MUTED, HORIZONTAL_ALIGNMENT_RIGHT, 80)
	if game.history.is_empty():
		_text("None yet", Vector2(x, rect.position.y + 62), 15, MUTED)
		return
	var y := rect.position.y + 58
	for i in mini(game.history.size(), 3):
		var item: Dictionary = game.history[i]
		var fade := 1.0 - 0.25 * i
		draw_circle(Vector2(x + 5, y - 5), 5.0, Color(item["colour"], fade))
		_text(item["label"], Vector2(x + 20, y), 15, Color(TEXT, fade))
		_bar(Rect2(rect.end.x - 100, y - 10, 80, 8), item["intensity"], Color(item["colour"], fade))
		y += 24


func _pops() -> void:
	for p in pops:
		var age: float = p["age"]
		var rise := 70.0 * (1.0 - pow(1.0 - age, 3.0))  # fast at first, then easing to a stop
		var size := int(34 + 10 * maxf(0.0, 1.0 - age * 6.0))  # a quick punch in size as it appears
		var pos := Vector2(520, 596 - rise - p["lift"])
		var alpha := clampf(2.0 - age * 2.0, 0.0, 1.0)
		draw_string_outline(font, pos, p["text"], HORIZONTAL_ALIGNMENT_CENTER, 400, size, 8, Color(0.05, 0.06, 0.08, alpha))
		_text(p["text"], pos, size, Color(p["colour"], alpha), HORIZONTAL_ALIGNMENT_CENTER, 400)


func _summary() -> void:
	draw_rect(Rect2(520, 60, 400, 640), Color(0.07, 0.078, 0.1, 0.8))
	var rect := Rect2(540, 220, 360, 260)
	_card(rect, PANEL, 18, Color(ACCENT, 0.5))
	_text("ROUND OVER", Vector2(rect.position.x, rect.position.y + 44), 15, MUTED, HORIZONTAL_ALIGNMENT_CENTER, rect.size.x)
	_text(str(game.score), Vector2(rect.position.x, rect.position.y + 112), 64, ACCENT, HORIZONTAL_ALIGNMENT_CENTER, rect.size.x)
	var rows := [
		["Accuracy", "%.0f%%" % game.accuracy()],
		["Average reaction", "%.2f s" % game.average_reaction()],
		["Best combo", "x%d" % game.best_combo],
	]
	if game.mode == game.Mode.PADS:
		rows = [
			["Combinations", "%d done, %d failed" % [drill.combos_done, drill.combos_failed]],
			["Clean strikes", "%d of %d" % [drill.clean, drill.clean + drill.sloppy]],
			["Slips", "%d of %d" % [drill.slips_made, drill.slips_total]],
		]
	var y := rect.position.y + 154
	for row: Array in rows:
		_text(row[0], Vector2(rect.position.x + 36, y), 16, MUTED)
		_text(row[1], Vector2(rect.end.x - 216, y), 16, TEXT, HORIZONTAL_ALIGNMENT_RIGHT, 180)
		y += 28
	_text("Space to play again", Vector2(rect.position.x, rect.end.y - 18), 13, MUTED, HORIZONTAL_ALIGNMENT_CENTER, rect.size.x)
