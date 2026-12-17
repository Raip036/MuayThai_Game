extends Node2D
## The coach: head and shoulders, holding two focus mitts, with a speech bubble.
##
## This node only draws and animates. pad_drill.gd tells it what to do:
##   say(text, mood, seconds)   put words in the speech bubble
##   show_call(names)           show a whole combination in the bubble until it is over
##   call_at(index)             mark which step of that combination is being asked for now
##   present(step)              hold up the mitt for a strike ({} = both mitts at rest)
##   hit(info)                  a punch landed: the mitt kicks back
##   throw_shot(seconds, mitt)  swing a mitt (0 left of screen, 1 right) at the player's head
##   shot_result(slipped)       the swing has arrived
##
## (0, 0) is the middle of his chest, just under the chin. He faces you, so his left hand is on the
## right of the screen. As in real pad work, your lead (left) hand goes across to his left
## mitt, on the right of the screen, and your rear hand goes to the mitt on the left.
## How the mitt is held shows the punch: where it is, how it is squashed and its slant
## (see present).

const BODY_BOTTOM := 290.0  # where the drawing of his body stops
const IMPACT_SECONDS := 0.3  # how long the ring from a punch stays on a mitt
const BUBBLE_WIDTH := 380.0
const BUBBLE_BOTTOM := -196.0  # just above his hair
const TEXT_SIZE := 22
const CALL_SIZE := 28  # the combination is read at a glance between punches, so it is bigger
const CALL_LINE := 38.0  # height of one line of the combination

const WHITE := Color(1, 1, 1)
const SKIN := Color(0.84, 0.64, 0.49)
const SKIN_DARK := Color(0.7, 0.5, 0.37)
const HAIR := Color(0.27, 0.18, 0.13)
const DARK := Color(0.078, 0.078, 0.078)  # eyes, eyebrows, mouth and the bubble text
const DONE := Color(0.68, 0.68, 0.68)  # steps of the combination already thrown
const SHIRT := Color(0.4, 0.4, 0.4)
const LEATHER := Color(0.22, 0.22, 0.22)
const PAD_RED := Color(0.78, 0.2, 0.18)
const LEFT_COLOUR := Color(1.0, 0.76, 0.28)
const RIGHT_COLOUR := Color(0.33, 0.66, 1.0)
const HEAD := Vector2(0, -62)
const REST: Array[Vector2] = [Vector2(-128, 96), Vector2(128, 96)]
const SHOULDER: Array[Vector2] = [Vector2(-118, 150), Vector2(118, 150)]

# Two mitts: 0 is on the left of the screen, 1 on the right. Each has a position, a shape
# (x and y stretch, used to show it turned sideways or face down), a turn (an angle, for a
# mitt held at a slant) and a size.
var pos: Array[Vector2] = [REST[0], REST[1]]
var target_pos: Array[Vector2] = [REST[0], REST[1]]
var shape: Array[Vector2] = [Vector2.ONE, Vector2.ONE]
var target_shape: Array[Vector2] = [Vector2.ONE, Vector2.ONE]
var turn: Array[float] = [0.0, 0.0]
var target_turn: Array[float] = [0.0, 0.0]
var size: Array[float] = [1.0, 1.0]
var target_size: Array[float] = [1.0, 1.0]
var push: Array[float] = [0.0, 0.0]  # how far a punch has knocked the mitt back
var push_vel: Array[float] = [0.0, 0.0]
var active := -1  # which mitt is being held up as the target, -1 for none
var active_colour := LEFT_COLOUR
var impacts: Array[Dictionary] = []

var shot_mitt := -1  # which mitt is swinging at the player, -1 for none
var shot_time := 0.0
var shot_seconds := 1.0

var bubble := ""
var bubble_mood := "neutral"
var bubble_left := 0.0
# The combination being worked through, as step names ("jab", "slip left"), and which one
# is being asked for now. -1 while it is only being read out, before the first pad comes up.
var called: Array[String] = []
var called_at := -1
var talk := 0.0  # seconds of mouth movement left
var blink := 0.0
var clock := 0.0

@onready var font: Font = get_parent().font


func say(text: String, mood := "neutral", seconds := 2.5) -> void:
	bubble = text
	bubble_mood = mood
	bubble_left = seconds
	talk = clampf(text.length() * 0.05, 0.4, 1.4)


## Shows a whole combination in the bubble. It stays there while the combination is being
## thrown, so a player who missed the call can look up and see what is left. Praise and
## corrections (say) take the bubble over when the combination ends.
func show_call(names: Array[String]) -> void:
	called = names
	called_at = -1
	say(", ".join(names), "call", 60.0)


## Marks the step being asked for now. Earlier steps turn grey, this one is underlined.
func call_at(index: int, mood := "call") -> void:
	called_at = index
	bubble_mood = mood


func clear_call() -> void:
	called = []
	called_at = -1


func present(step: Dictionary) -> void:
	active = -1
	for i in 2:
		target_pos[i] = REST[i]
		target_shape[i] = Vector2.ONE
		target_turn[i] = 0.0
		target_size[i] = 1.0
	if step.is_empty():
		return
	# Your left hand punches across to the mitt on the right of the screen, and the reverse.
	var i := 1 if step["hand"] == "left" else 0
	var side := -1.0 if i == 0 else 1.0
	active = i
	active_colour = LEFT_COLOUR if step["hand"] == "left" else RIGHT_COLOUR
	match step["technique"]:
		"hook":  # turned side on, near the centre line, so you punch across into it
			target_pos[i] = Vector2(side * 46, 70)
			target_shape[i] = Vector2(0.5, 1.0)
		"uppercut":  # held low and face down, so you punch up into it
			target_pos[i] = Vector2(side * 84, 178)
			target_shape[i] = Vector2(1.0, 0.5)
		# The punch comes across from your other side, so a slanted mitt leans its face
		# towards the centre line, which is where the punch arrives from.
		"shovel":  # low by the centre line and turned 45 degrees, so you dig up and across into it
			target_pos[i] = Vector2(side * 58, 150)
			target_shape[i] = Vector2(0.55, 1.0)
			target_turn[i] = -side * deg_to_rad(45.0)
		"overhand":  # high, beside his head, tipped over so the punch drops onto it
			target_pos[i] = Vector2(side * 158, -34)
			target_shape[i] = Vector2(1.0, 0.6)
			target_turn[i] = -side * deg_to_rad(25.0)
		"hammer":  # flat and face up in front of his chest, so you bring the fist down on it
			target_pos[i] = Vector2(side * 14, 132)
			target_shape[i] = Vector2(1.0, 0.42)
		_:  # straight punches: square on and pushed towards you
			target_pos[i] = Vector2(side * 104, 84)
	target_size[i] = 1.22


func hit(info: Dictionary) -> void:
	# The mitt being held up takes the hit. With none up (warm-up), it goes by hand.
	var i := active if active >= 0 else (1 if info["hand"] == "left" else 0)
	var power := 0.4 + 0.6 * float(info["intensity"])
	push_vel[i] += 9.0 * power
	impacts.append({"mitt": i, "age": 0.0, "power": power,
		"colour": LEFT_COLOUR if info["hand"] == "left" else RIGHT_COLOUR})


func throw_shot(seconds: float, mitt: int) -> void:
	shot_mitt = mitt
	shot_time = 0.0
	shot_seconds = seconds
	active = -1


func shot_result(_slipped: bool) -> void:
	# Slipped or not, the mitts go back to rest. His face and words show which it was.
	shot_mitt = -1
	for i in 2:
		target_pos[i] = REST[i]
		target_size[i] = 1.0


func _process(delta: float) -> void:
	clock += delta
	bubble_left -= delta
	talk = maxf(talk - delta, 0.0)
	blink -= delta
	if blink < -3.5:
		blink = 0.12

	if shot_mitt >= 0:
		# The swing: pull back for the first 45 percent, then come at the player fast.
		shot_time += delta
		var k := clampf(shot_time / shot_seconds, 0.0, 1.0)
		var side := -1.0 if shot_mitt == 0 else 1.0
		if k < 0.45:
			target_pos[shot_mitt] = REST[shot_mitt] + Vector2(side * 24, -34)
			target_size[shot_mitt] = 0.82
		else:
			var go := pow((k - 0.45) / 0.55, 2.2)
			pos[shot_mitt] = (REST[shot_mitt] + Vector2(side * 24, -34)).lerp(Vector2(0, 60), go)
			size[shot_mitt] = lerpf(0.82, 2.5, go)
			target_pos[shot_mitt] = pos[shot_mitt]
			target_size[shot_mitt] = size[shot_mitt]

	var follow := 1.0 - exp(-delta * 13.0)
	for i in 2:
		# A tiny idle bob so the trainer never looks frozen.
		var bob := Vector2(0, sin(clock * 2.1 + i * 1.7) * 3.0)
		pos[i] = pos[i].lerp(target_pos[i] + bob, follow)
		shape[i] = shape[i].lerp(target_shape[i], follow)
		turn[i] = lerpf(turn[i], target_turn[i], follow)
		size[i] = lerpf(size[i], target_size[i], follow)
		# Spring for the knock-back.
		push_vel[i] += (-420.0 * push[i] - 22.0 * push_vel[i]) * delta
		push[i] += push_vel[i] * delta
	for impact in impacts:
		impact["age"] += delta
	impacts = impacts.filter(func(d: Dictionary) -> bool: return d["age"] < IMPACT_SECONDS)
	queue_redraw()


func _ellipse(centre: Vector2, radius: Vector2, colour: Color) -> void:
	draw_set_transform(centre, 0.0, radius)
	draw_circle(Vector2.ZERO, 1.0, colour)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _draw() -> void:
	_body()
	_face()
	# The mitt that is swinging at you is drawn last so it passes in front of everything.
	var order := [1, 0] if shot_mitt == 0 else [0, 1]
	for i: int in order:
		_arm(i)
	for i: int in order:
		_mitt(i)
	_bubble()


func _body() -> void:
	# Neck first, then the shirt over the bottom of it.
	draw_rect(Rect2(-30, 20, 60, 92), SKIN_DARK)
	draw_colored_polygon(PackedVector2Array([
		Vector2(-176, BODY_BOTTOM), Vector2(-166, 172), Vector2(-120, 124), Vector2(-48, 100),
		Vector2(48, 100), Vector2(120, 124), Vector2(166, 172), Vector2(176, BODY_BOTTOM)]), SHIRT)


func _face() -> void:
	var mood := bubble_mood if bubble_left > 0.0 else "neutral"
	for side: float in [-1.0, 1.0]:
		_ellipse(HEAD + Vector2(side * 80, 6), Vector2(14, 22), SKIN_DARK)
	_ellipse(HEAD, Vector2(80, 98), SKIN)
	# Short hair: the top of the head, down to a hairline.
	var hair := PackedVector2Array()
	for i in 17:
		var a := deg_to_rad(188.0 + 164.0 * i / 16.0)
		hair.append(HEAD + Vector2(cos(a) * 83.0, sin(a) * 101.0))
	hair.append_array([HEAD + Vector2(70, -40), HEAD + Vector2(44, -62), HEAD + Vector2(0, -56),
		HEAD + Vector2(-44, -62), HEAD + Vector2(-70, -40)])
	draw_colored_polygon(hair, HAIR)

	# Eyes follow the mitt that matters, otherwise they look at you.
	var look := Vector2.ZERO
	var watch := shot_mitt if shot_mitt >= 0 else active
	if watch >= 0:
		look = (pos[watch] - HEAD).normalized() * 5.0
	var angry := mood == "bad" or mood == "shout" or shot_mitt >= 0
	for side: float in [-1.0, 1.0]:
		var eye := HEAD + Vector2(side * 30, -14)
		if blink > 0.0:
			draw_line(eye - Vector2(14, 0), eye + Vector2(14, 0), DARK, 3.0, true)
		else:
			_ellipse(eye, Vector2(15, 10), WHITE)
			draw_circle(eye + look, 6.5, DARK)
		# Eyebrows tilt down in the middle when he is not happy, lift when he is.
		var inner := -2.0 if angry else (-12.0 if mood == "good" else -8.0)
		draw_line(eye + Vector2(-side * 16, -22 + inner + 8), eye + Vector2(side * 18, -22), DARK, 6.0, true)
	draw_line(HEAD + Vector2(0, -4), HEAD + Vector2(-7, 22), SKIN_DARK, 4.0, true)
	draw_line(HEAD + Vector2(-7, 22), HEAD + Vector2(6, 24), SKIN_DARK, 4.0, true)

	var mouth := HEAD + Vector2(0, 52)
	if talk > 0.0:
		var open := 5.0 + 11.0 * absf(sin(clock * 17.0))
		_ellipse(mouth, Vector2(20, open), DARK)
	elif mood == "good":
		draw_arc(mouth - Vector2(0, 12), 24.0, deg_to_rad(25), deg_to_rad(155), 16, DARK, 5.0, true)
	elif mood == "bad":
		draw_arc(mouth + Vector2(0, 18), 22.0, deg_to_rad(215), deg_to_rad(325), 16, DARK, 5.0, true)
	else:
		draw_line(mouth - Vector2(18, 0), mouth + Vector2(18, 0), DARK, 5.0, true)


func _mitt_scale(i: int) -> Vector2:
	# A punch pushes the mitt away from you, which looks like it getting smaller.
	return shape[i] * size[i] * (1.0 - 0.14 * clampf(push[i], -0.5, 1.0))


func _arm(i: int) -> void:
	var elbow := SHOULDER[i].lerp(pos[i], 0.5) + Vector2((-1.0 if i == 0 else 1.0) * 34, 40)
	draw_line(SHOULDER[i], elbow, SHIRT, 40.0, true)
	draw_circle(elbow, 18.0, SKIN_DARK)
	draw_line(elbow, pos[i], SKIN_DARK, 30.0 * minf(size[i], 1.4), true)


func _mitt(i: int) -> void:
	# Squash first, then turn, so a mitt held at a slant keeps its squashed shape.
	# draw_set_transform would do it the other way round and the slant would not show.
	draw_set_transform_matrix(Transform2D(turn[i], _mitt_scale(i), 0.0, pos[i]))
	if i == active:
		# A ring in the colour of the hand you should throw. It pulses in and out.
		var pulse := 0.5 + 0.5 * sin(clock * 9.0)
		draw_arc(Vector2.ZERO, 64.0 + 5.0 * pulse, 0, TAU, 48, active_colour, 6.0, true)
	draw_circle(Vector2.ZERO, 56.0, LEATHER)
	draw_circle(Vector2.ZERO, 38.0, PAD_RED)
	draw_circle(Vector2.ZERO, 10.0, WHITE)
	# Each punch leaves one ring that grows for a moment, in the colour of the hand.
	for impact in impacts:
		if impact["mitt"] != i:
			continue
		var k: float = impact["age"] / IMPACT_SECONDS
		var colour: Color = impact["colour"]
		var power: float = impact["power"]
		draw_arc(Vector2.ZERO, 30.0 + 70.0 * k * power, 0, TAU, 40, colour, 2.0, true)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _bubble() -> void:
	if bubble_left <= 0.0 or bubble == "":
		return
	if not called.is_empty() and (bubble_mood == "call" or bubble_mood == "shout"):
		_call_bubble()
		return
	# A plain white box that grows upwards when the words need a second line.
	var text_width := BUBBLE_WIDTH - 40.0
	var text_height := font.get_multiline_string_size(bubble, HORIZONTAL_ALIGNMENT_CENTER, text_width, TEXT_SIZE).y
	var rect := _bubble_box(text_height)
	draw_multiline_string(font, Vector2(rect.position.x + 20.0, rect.position.y + 14.0 + font.get_ascent(TEXT_SIZE)),
		bubble, HORIZONTAL_ALIGNMENT_CENTER, text_width, TEXT_SIZE, -1, DARK)


## The white box and its pointer, tall enough for text of the given height.
func _bubble_box(text_height: float) -> Rect2:
	var rect := Rect2(-BUBBLE_WIDTH / 2.0, BUBBLE_BOTTOM - text_height - 28.0, BUBBLE_WIDTH, text_height + 28.0)
	var box := StyleBoxFlat.new()
	box.bg_color = WHITE
	box.set_corner_radius_all(12)
	draw_style_box(box, rect)
	draw_colored_polygon(PackedVector2Array([
		Vector2(-14, BUBBLE_BOTTOM - 1), Vector2(14, BUBBLE_BOTTOM - 1), Vector2(0, BUBBLE_BOTTOM + 16)]), WHITE)
	return rect


## The step names as they are written in the bubble: "Jab," "cross," "lead hook".
static func call_words(names: Array[String]) -> Array[String]:
	var words: Array[String] = []
	for i in names.size():
		var word := names[i]
		if i == 0:
			word = word[0].to_upper() + word.substr(1)
		if i < names.size() - 1:
			word += ","
		words.append(word)
	return words


## Breaks the words into lines no wider than max_width. A step name such as "lead hook" is
## never split across two lines. widths holds the width of each word, gap the space between.
## Returns one list of word numbers for each line.
static func call_lines(widths: Array[float], gap: float, max_width: float) -> Array:
	var lines: Array = []
	var line: Array[int] = []
	var used := 0.0
	for i in widths.size():
		var extra := widths[i] if line.is_empty() else gap + widths[i]
		if not line.is_empty() and used + extra > max_width:
			lines.append(line)
			line = []
			used = 0.0
			extra = widths[i]
		line.append(i)
		used += extra
	if not line.is_empty():
		lines.append(line)
	return lines


## The combination in the bubble: steps already done in grey, the one being asked for now
## underlined, the rest in dark text. Before the first pad comes up nothing is marked.
func _call_bubble() -> void:
	var words := call_words(called)
	var widths: Array[float] = []
	for word in words:
		widths.append(font.get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1, CALL_SIZE).x)
	var gap := font.get_string_size(" ", HORIZONTAL_ALIGNMENT_LEFT, -1, CALL_SIZE).x
	var lines := call_lines(widths, gap, BUBBLE_WIDTH - 40.0)
	var rect := _bubble_box(lines.size() * CALL_LINE)
	var y := rect.position.y + 14.0 + font.get_ascent(CALL_SIZE)
	for line: Array in lines:
		var width := -gap
		for i: int in line:
			width += gap + widths[i]
		var x := -width / 2.0
		for i: int in line:
			var colour := DONE if i < called_at else DARK
			draw_string(font, Vector2(x, y), words[i], HORIZONTAL_ALIGNMENT_LEFT, -1, CALL_SIZE, colour)
			if i == called_at:
				# The underline stops before the comma, so it sits under the name only.
				var name_width := font.get_string_size(words[i].trim_suffix(","), HORIZONTAL_ALIGNMENT_LEFT, -1, CALL_SIZE).x
				draw_line(Vector2(x, y + 7.0), Vector2(x + name_width, y + 7.0), DARK, 3.0)
			x += widths[i] + gap
		y += CALL_LINE

