extends Node2D
## The padman: a close-up trainer holding two focus mitts, with a speech bubble.
##
## This node only draws and animates. pad_drill.gd tells it what to do:
##   say(text, mood, seconds)   put words in the speech bubble
##   present(step)              hold up the mitt for a strike ({} = both mitts at rest)
##   hit(info)                  a punch landed: the mitt kicks back
##   throw_shot(seconds, mitt)  swing a mitt (0 left of screen, 1 right) at the player's head
##   shot_result(slipped)       the swing has arrived
##
## (0, 0) is the centre of the trainer's panel. He faces you, so his left hand is on the
## right of the screen. As in real pad work, your lead (left) hand goes across to his left
## mitt, on the right of the screen, and your rear hand goes to the mitt on the left.

const SIZE := Vector2(392, 612)
const PANEL := Color(0.105, 0.12, 0.16)
const SKIN := Color(0.84, 0.64, 0.49)
const SKIN_DARK := Color(0.7, 0.5, 0.37)
const HAIR := Color(0.1, 0.09, 0.09)
const SHIRT := Color(0.13, 0.3, 0.36)
const LEATHER := Color(0.12, 0.12, 0.14)
const PAD_RED := Color(0.78, 0.2, 0.18)
const LEFT_COLOUR := Color(1.0, 0.76, 0.28)
const RIGHT_COLOUR := Color(0.33, 0.66, 1.0)
const HEAD := Vector2(0, -62)
const REST: Array[Vector2] = [Vector2(-128, 96), Vector2(128, 96)]
const SHOULDER: Array[Vector2] = [Vector2(-118, 150), Vector2(118, 150)]

# Two mitts: 0 is on the left of the screen, 1 on the right. Each has a position, a shape
# (x and y stretch, used to show it turned sideways or face down) and a size.
var pos: Array[Vector2] = [REST[0], REST[1]]
var target_pos: Array[Vector2] = [REST[0], REST[1]]
var shape: Array[Vector2] = [Vector2.ONE, Vector2.ONE]
var target_shape: Array[Vector2] = [Vector2.ONE, Vector2.ONE]
var size: Array[float] = [1.0, 1.0]
var target_size: Array[float] = [1.0, 1.0]
var push: Array[float] = [0.0, 0.0]  # how far a punch has knocked the mitt back
var push_vel: Array[float] = [0.0, 0.0]
var flash: Array[float] = [0.0, 0.0]
var active := -1  # which mitt is being held up as the target, -1 for none
var active_colour := LEFT_COLOUR
var impacts: Array[Dictionary] = []

var shot_mitt := -1  # which mitt is swinging at the player, -1 for none
var shot_time := 0.0
var shot_seconds := 1.0

var bubble := ""
var bubble_mood := "neutral"
var bubble_left := 0.0
var bubble_age := 0.0
var talk := 0.0  # seconds of mouth movement left
var blink := 0.0
var clock := 0.0


func say(text: String, mood := "neutral", seconds := 2.5) -> void:
	bubble = text
	bubble_mood = mood
	bubble_left = seconds
	bubble_age = 0.0
	talk = clampf(text.length() * 0.05, 0.4, 1.4)


func present(step: Dictionary) -> void:
	active = -1
	for i in 2:
		target_pos[i] = REST[i]
		target_shape[i] = Vector2.ONE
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
		_:  # straight punches: square on and pushed towards you
			target_pos[i] = Vector2(side * 104, 84)
	target_size[i] = 1.22


func hit(info: Dictionary) -> void:
	# The mitt being held up takes the hit. With none up (warm-up), it goes by hand.
	var i := active if active >= 0 else (1 if info["hand"] == "left" else 0)
	var power := 0.4 + 0.6 * float(info["intensity"])
	push_vel[i] += 9.0 * power
	flash[i] = 1.0
	var sparks: Array[float] = []
	for j in 8:
		sparks.append(randf_range(0.0, TAU))
	impacts.append({"mitt": i, "age": 0.0, "power": power, "sparks": sparks,
		"colour": LEFT_COLOUR if info["hand"] == "left" else RIGHT_COLOUR})


func throw_shot(seconds: float, mitt: int) -> void:
	shot_mitt = mitt
	shot_time = 0.0
	shot_seconds = seconds
	active = -1


func shot_result(slipped: bool) -> void:
	if shot_mitt >= 0 and not slipped:
		flash[shot_mitt] = 1.0
	shot_mitt = -1
	for i in 2:
		target_pos[i] = REST[i]
		target_size[i] = 1.0


func _process(delta: float) -> void:
	clock += delta
	bubble_left -= delta
	bubble_age += delta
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
		size[i] = lerpf(size[i], target_size[i], follow)
		# Spring for the knock-back.
		push_vel[i] += (-420.0 * push[i] - 22.0 * push_vel[i]) * delta
		push[i] += push_vel[i] * delta
		flash[i] = maxf(flash[i] - delta * 5.0, 0.0)
	for impact in impacts:
		impact["age"] += delta
	impacts = impacts.filter(func(d: Dictionary) -> bool: return d["age"] < 0.35)
	queue_redraw()


func _ellipse(centre: Vector2, radius: Vector2, colour: Color) -> void:
	draw_set_transform(centre, 0.0, radius)
	draw_circle(Vector2.ZERO, 1.0, colour)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _draw() -> void:
	var box := StyleBoxFlat.new()
	box.bg_color = PANEL
	box.set_corner_radius_all(14)
	box.border_color = Color(1, 1, 1, 0.08)
	box.set_border_width_all(1)
	draw_style_box(box, Rect2(-SIZE / 2.0, SIZE))
	# Ring ropes behind him.
	for y: float in [-40.0, 40.0, 120.0]:
		draw_line(Vector2(-SIZE.x / 2 + 1, y), Vector2(SIZE.x / 2 - 1, y), Color(1, 1, 1, 0.05), 5.0)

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
	var bottom := SIZE.y / 2.0 - 1.0
	draw_colored_polygon(PackedVector2Array([
		Vector2(-176, bottom), Vector2(-166, 172), Vector2(-120, 124), Vector2(-48, 100),
		Vector2(48, 100), Vector2(120, 124), Vector2(166, 172), Vector2(176, bottom)]), SHIRT)
	# Neck, then the collar of the shirt over it.
	draw_rect(Rect2(-30, 20, 60, 92), SKIN_DARK)
	draw_colored_polygon(PackedVector2Array([Vector2(-48, 100), Vector2(0, 132), Vector2(48, 100),
		Vector2(40, 96), Vector2(0, 118), Vector2(-40, 96)]), SHIRT.lightened(0.18))
	draw_string(ThemeDB.fallback_font, Vector2(-60, 216), "COACH", HORIZONTAL_ALIGNMENT_CENTER, 120, 20, Color(1, 1, 1, 0.3))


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
			draw_line(eye - Vector2(14, 0), eye + Vector2(14, 0), HAIR, 3.0, true)
		else:
			_ellipse(eye, Vector2(15, 10), Color(0.97, 0.97, 0.95))
			draw_circle(eye + look, 6.5, Color(0.2, 0.13, 0.08))
			draw_circle(eye + look + Vector2(-2, -2), 2.0, Color(1, 1, 1, 0.8))
		# Eyebrows tilt down in the middle when he is not happy, lift when he is.
		var inner := -2.0 if angry else (-12.0 if mood == "good" else -8.0)
		draw_line(eye + Vector2(-side * 16, -22 + inner + 8), eye + Vector2(side * 18, -22), HAIR, 6.0, true)
	draw_line(HEAD + Vector2(0, -4), HEAD + Vector2(-7, 22), SKIN_DARK, 4.0, true)
	draw_line(HEAD + Vector2(-7, 22), HEAD + Vector2(6, 24), SKIN_DARK, 4.0, true)

	var mouth := HEAD + Vector2(0, 52)
	if talk > 0.0:
		var open := 5.0 + 11.0 * absf(sin(clock * 17.0))
		_ellipse(mouth, Vector2(20, open), Color(0.25, 0.08, 0.08))
	elif mood == "good":
		draw_arc(mouth - Vector2(0, 12), 24.0, deg_to_rad(25), deg_to_rad(155), 16, Color(0.35, 0.12, 0.1), 5.0, true)
	elif mood == "bad":
		draw_arc(mouth + Vector2(0, 18), 22.0, deg_to_rad(215), deg_to_rad(325), 16, Color(0.35, 0.12, 0.1), 5.0, true)
	else:
		draw_line(mouth - Vector2(18, 0), mouth + Vector2(18, 0), Color(0.35, 0.12, 0.1), 5.0, true)


func _mitt_centre(i: int) -> Vector2:
	return pos[i]


func _mitt_scale(i: int) -> Vector2:
	# A punch pushes the mitt away from you, which looks like it getting smaller.
	return shape[i] * size[i] * (1.0 - 0.14 * clampf(push[i], -0.5, 1.0))


func _arm(i: int) -> void:
	var elbow := SHOULDER[i].lerp(pos[i], 0.5) + Vector2((-1.0 if i == 0 else 1.0) * 34, 40)
	draw_line(SHOULDER[i], elbow, SHIRT.darkened(0.15), 40.0, true)
	draw_circle(elbow, 18.0, SKIN_DARK)
	draw_line(elbow, pos[i], SKIN_DARK, 30.0 * minf(size[i], 1.4), true)


func _mitt(i: int) -> void:
	draw_set_transform(_mitt_centre(i), 0.0, _mitt_scale(i))
	if i == active:
		# A pulsing ring in the colour of the hand you should throw.
		var pulse := 0.5 + 0.5 * sin(clock * 9.0)
		draw_arc(Vector2.ZERO, 64.0 + 5.0 * pulse, 0, TAU, 48, Color(active_colour, 0.55 + 0.45 * pulse), 6.0, true)
	draw_circle(Vector2.ZERO, 56.0, LEATHER)
	draw_arc(Vector2.ZERO, 56.0, 0, TAU, 48, Color(1, 1, 1, 0.14), 3.0, true)
	draw_circle(Vector2.ZERO, 38.0, PAD_RED)
	draw_arc(Vector2.ZERO, 38.0, 0, TAU, 40, PAD_RED.darkened(0.3), 3.0, true)
	draw_circle(Vector2.ZERO, 10.0, Color(0.96, 0.96, 0.94))
	if flash[i] > 0.0:
		draw_circle(Vector2.ZERO, 56.0, Color(1, 1, 1, 0.55 * flash[i]))
	for impact in impacts:
		if impact["mitt"] != i:
			continue
		var k: float = impact["age"] / 0.35
		var colour: Color = impact["colour"]
		var power: float = impact["power"]
		draw_arc(Vector2.ZERO, 30.0 + 70.0 * k * power, 0, TAU, 40, Color(colour, 1.0 - k), 6.0 * (1.0 - k) + 1.0, true)
		for a: float in impact["sparks"]:
			var dir := Vector2(cos(a), sin(a))
			draw_line(dir * (50.0 + 60.0 * k * power), dir * (64.0 + 90.0 * k * power), Color(colour, 1.0 - k), 3.0, true)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _bubble() -> void:
	if bubble_left <= 0.0 or bubble == "":
		return
	var font := ThemeDB.fallback_font
	var colour := Color(0.96, 0.97, 0.99)
	var edge := Color(1, 1, 1, 0.0)
	match bubble_mood:
		"good":
			edge = Color(0.36, 0.86, 0.56)
		"bad":
			edge = Color(1.0, 0.42, 0.42)
		"shout":
			edge = Color(1.0, 0.76, 0.28)
	# It pops in slightly bigger and settles.
	var grow := 1.0 + 0.12 * maxf(0.0, 1.0 - bubble_age * 8.0)
	var rect := Rect2(-176, -280, 352, 72)
	draw_set_transform(rect.get_center(), 0.0, Vector2(grow, grow))
	var local := Rect2(-rect.size / 2.0, rect.size)
	var tail := PackedVector2Array([Vector2(-14, local.end.y - 2), Vector2(18, local.end.y - 2), Vector2(-2, local.end.y + 24)])
	if edge.a > 0.0:
		draw_colored_polygon(PackedVector2Array([tail[0] + Vector2(-5, 0), tail[1] + Vector2(5, 0), tail[2] + Vector2(0, 7)]), edge)
	var box := StyleBoxFlat.new()
	box.bg_color = colour
	box.set_corner_radius_all(20)
	box.border_color = edge
	box.set_border_width_all(4 if edge.a > 0.0 else 0)
	draw_style_box(box, local)
	draw_colored_polygon(tail, colour)
	var text_size := 30 if bubble_mood == "shout" else 24
	while text_size > 13 and font.get_string_size(bubble, HORIZONTAL_ALIGNMENT_LEFT, -1, text_size).x > local.size.x - 36:
		text_size -= 1
	draw_string(font, Vector2(local.position.x, text_size * 0.36), bubble, HORIZONTAL_ALIGNMENT_CENTER,
		local.size.x, text_size, Color(0.08, 0.09, 0.12))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
