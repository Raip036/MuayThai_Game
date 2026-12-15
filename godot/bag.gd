extends Node2D
## A heavy bag that moves with simple physics instead of a fixed animation.
##
## This node sits at the point where the chain is fixed to the ceiling. Four springs drive it:
##   angle   the chain swinging like a pendulum
##   tilt    the bag itself, which lags behind the chain and then catches up
##   hop     the bag jumping up when hit from below (uppercut)
##   squash  the bag being pushed away from you (straight punches)
## Each punch type pushes a different mix of these, so each one looks different.
##
## The bag hangs on a chain, so it cannot be pushed further down. A punch that comes down
## on it (overhand, hammer fist) pushes hop the other way: the chain stops it at once and
## it gives the small bounce of the chain going tight. See the hop lines in _process.

const CHAIN := 92.0
const STRAPS := 34.0
const BAG_W := 128.0
const BAG_H := 330.0
const IMPACT_SECONDS := 0.3  # how long the ring from a punch stays on the bag

const BAG_COLOUR := Color(0.78, 0.2, 0.18)
const BAND_COLOUR := Color(0.16, 0.05, 0.06)
const METAL := Color(0.56, 0.56, 0.56)

var angle := 0.0
var angle_vel := 0.0
var tilt := 0.0
var tilt_vel := 0.0
var hop := 0.0
var hop_vel := 0.0
var squash := 0.0
var squash_vel := 0.0
var impacts: Array[Dictionary] = []


## Call this when a punch lands. info is the dictionary from PoseReceiver.strike.
## already_landed: the bag has already reacted to this punch's early hit, and the punch
## has now been named. Only add what the type of punch changes.
func hit(info: Dictionary, already_landed := false) -> void:
	var technique: String = info["technique"]
	var power := 0.4 + 0.6 * float(info["intensity"])
	# On screen you are mirrored: your left hand is on the left, so it pushes the bag right.
	var side := 1.0 if info["hand"] == "left" else -1.0
	if already_landed:
		match technique:
			"hook":  # a hook swings the bag sideways more than the first push did
				angle_vel += side * 1.2 * power
				tilt_vel += side * 2.6 * power
			"uppercut":  # an uppercut makes it hop
				hop_vel -= 520.0 * power
			"shovel":  # half of each: some swing and a smaller hop
				angle_vel += side * 0.7 * power
				tilt_vel += side * 1.6 * power
				hop_vel -= 300.0 * power
			# An overhand and a hammer fist have no early hit, so they never come this way.
			# A shovel hook usually has none either and then takes the full push below.
		return
	var where := Vector2(-side * 16.0, BAG_H * 0.28)
	match technique:
		"jab":
			squash_vel += 7.0 * power
			angle_vel += side * 0.5 * power
			tilt_vel += side * 0.8 * power
		"cross":
			squash_vel += 11.0 * power
			angle_vel += side * 0.9 * power
			tilt_vel += side * 1.4 * power
		"hook":
			angle_vel += side * 2.4 * power
			tilt_vel += side * 4.2 * power
			squash_vel += 3.0 * power
			where = Vector2(-side * BAG_W * 0.46, BAG_H * 0.3)
		"uppercut":
			hop_vel -= 520.0 * power
			angle_vel += side * 0.7 * power
			tilt_vel += side * 2.4 * power
			where = Vector2(-side * 22.0, BAG_H * 0.9)
		"shovel":  # up and across at 45 degrees: between a hook and an uppercut, lower on the bag
			hop_vel -= 300.0 * power
			angle_vel += side * 1.5 * power
			tilt_vel += side * 3.2 * power
			squash_vel += 2.0 * power
			where = Vector2(-side * BAG_W * 0.36, BAG_H * 0.62)
		"overhand":  # over the top, down and across: a heavy dent high on the bag
			hop_vel += 420.0 * power
			squash_vel += 9.0 * power
			angle_vel += side * 1.7 * power
			# It lands above the middle, so the top goes first and the bottom lags behind.
			tilt_vel -= side * 1.2 * power
			where = Vector2(-side * 30.0, BAG_H * 0.1)
		"hammer":  # straight down on the top of the bag: a jolt on the chain, hardly any swing
			hop_vel += 800.0 * power
			squash_vel += 4.0 * power
			angle_vel += side * 0.3 * power
			where = Vector2(-side * 12.0, BAG_H * 0.03)
		_:
			squash_vel += 6.0 * power
			angle_vel += side * 1.2 * power
			tilt_vel += side * 1.6 * power
	var colour := Color(1.0, 0.76, 0.28) if info["hand"] == "left" else Color(0.33, 0.66, 1.0)
	impacts.append({"pos": where + Vector2(0, STRAPS), "age": 0.0, "colour": colour, "power": power})


func _process(delta: float) -> void:
	# Small fixed steps keep the springs stable whatever the frame rate.
	var steps := clampi(ceili(delta / 0.004), 1, 12)
	var h := delta / steps
	for i in steps:
		angle_vel += (-24.0 * sin(angle) - 1.5 * angle_vel) * h
		angle += angle_vel * h
		tilt_vel += (-70.0 * (tilt - angle) - 5.5 * tilt_vel) * h
		tilt += tilt_vel * h
		hop_vel += (-300.0 * hop - 11.0 * hop_vel) * h
		hop += hop_vel * h
		if hop > 0.0:  # the chain goes tight: a small bounce, it cannot stretch
			hop = 0.0
			hop_vel *= -0.35
		squash_vel += (-380.0 * squash - 17.0 * squash_vel) * h
		squash += squash_vel * h
	angle = clampf(angle, -0.9, 0.9)
	tilt = clampf(tilt, -1.1, 1.1)
	for impact in impacts:
		impact["age"] += delta
	impacts = impacts.filter(func(d: Dictionary) -> bool: return d["age"] < IMPACT_SECONDS)
	queue_redraw()


func _rounded(rect: Rect2, radius: float) -> PackedVector2Array:
	var points := PackedVector2Array()
	radius = minf(radius, minf(rect.size.x, rect.size.y) / 2.0 - 0.5)
	var corners := [
		[rect.position + Vector2(radius, radius), PI],
		[Vector2(rect.end.x - radius, rect.position.y + radius), PI * 1.5],
		[rect.end - Vector2(radius, radius), 0.0],
		[Vector2(rect.position.x + radius, rect.end.y - radius), PI * 0.5],
	]
	for corner: Array in corners:
		var centre: Vector2 = corner[0]
		var start: float = corner[1]
		for i in 9:
			var a := start + (PI / 2.0) * i / 8.0
			points.append(centre + Vector2(cos(a), sin(a)) * radius)
	return points


func _draw() -> void:
	# Where the top of the bag hangs: end of the chain, lifted by any hop.
	var top := Vector2(sin(angle), cos(angle)) * CHAIN + Vector2(0, hop)
	var scale_now := 1.0 - 0.09 * clampf(squash, -0.6, 1.0)

	# The mount is a short line, and the chain a thin line down from it.
	draw_line(Vector2(-26, 0), Vector2(26, 0), METAL, 3.0)
	draw_line(Vector2.ZERO, top, METAL, 2.0, true)

	# Everything from here is drawn in the bag's own space: (0, 0) is where the chain ends.
	draw_set_transform(top, -tilt, Vector2(scale_now, scale_now))
	var body := Rect2(-BAG_W / 2.0, STRAPS, BAG_W, BAG_H)
	for x: float in [-BAG_W * 0.38, 0.0, BAG_W * 0.38]:
		draw_line(Vector2.ZERO, Vector2(x, STRAPS + 6.0), METAL, 2.0, true)

	draw_colored_polygon(_rounded(body, 30.0), BAG_COLOUR)
	# Two dark bands near the top and bottom.
	for y: float in [STRAPS + BAG_H * 0.11, STRAPS + BAG_H * 0.83]:
		draw_rect(Rect2(-BAG_W / 2.0, y, BAG_W, 18.0), BAND_COLOUR)

	# Each punch leaves one ring that grows for a moment, in the colour of the hand.
	for impact in impacts:
		var k: float = impact["age"] / IMPACT_SECONDS
		var colour: Color = impact["colour"]
		var pos: Vector2 = impact["pos"]
		var power: float = impact["power"]
		draw_arc(pos, 14.0 + 70.0 * k * power, 0, TAU, 40, colour, 2.0, true)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
