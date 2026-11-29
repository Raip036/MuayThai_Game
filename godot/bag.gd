extends Node2D
## A heavy bag that moves with simple physics instead of a fixed animation.
##
## This node sits at the point where the chain is fixed to the beam. Four springs drive it:
##   angle   the chain swinging like a pendulum
##   tilt    the bag itself, which lags behind the chain and then catches up
##   hop     the bag jumping up when hit from below (uppercut)
##   squash  the bag being pushed away from you (straight punches)
## Each punch type pushes a different mix of these, so each one looks different.

const CHAIN := 92.0
const STRAPS := 34.0
const BAG_W := 128.0
const BAG_H := 330.0
const FLOOR_BELOW := 556.0  # how far below the fixing point the floor is

const BAG_COLOUR := Color(0.74, 0.17, 0.15)
const BAND_COLOUR := Color(0.16, 0.05, 0.06)
const METAL := Color(0.62, 0.65, 0.7)

var angle := 0.0
var angle_vel := 0.0
var tilt := 0.0
var tilt_vel := 0.0
var hop := 0.0
var hop_vel := 0.0
var squash := 0.0
var squash_vel := 0.0
var flash := 0.0
var impacts: Array[Dictionary] = []


## Call this when a punch lands. info is the dictionary from PoseReceiver.strike.
func hit(info: Dictionary) -> void:
	var technique: String = info["technique"]
	var power := 0.4 + 0.6 * float(info["intensity"])
	# On screen you are mirrored: your left hand is on the left, so it pushes the bag right.
	var side := 1.0 if info["hand"] == "left" else -1.0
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
		_:
			squash_vel += 6.0 * power
			angle_vel += side * 1.2 * power
			tilt_vel += side * 1.6 * power
	flash = 1.0
	var colour := Color(1.0, 0.76, 0.28) if info["hand"] == "left" else Color(0.33, 0.66, 1.0)
	var sparks: Array[float] = []
	for i in 9:
		sparks.append(randf_range(0.0, TAU))
	impacts.append({"pos": where + Vector2(0, STRAPS), "age": 0.0, "colour": colour, "power": power, "sparks": sparks})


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
	flash = maxf(flash - delta * 5.0, 0.0)
	for impact in impacts:
		impact["age"] += delta
	impacts = impacts.filter(func(d: Dictionary) -> bool: return d["age"] < 0.4)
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
	var centre_x := top.x + sin(tilt) * (STRAPS + BAG_H * 0.5)
	var scale_now := 1.0 - 0.09 * clampf(squash, -0.6, 1.0)

	# Shadow on the floor. It follows the bag and shrinks a little when the bag hops.
	var lift := clampf(-hop / 60.0, 0.0, 1.0)
	draw_set_transform(Vector2(centre_x, FLOOR_BELOW), 0.0, Vector2(1.0, 0.22))
	draw_circle(Vector2.ZERO, 84.0 * scale_now * (1.0 - 0.25 * lift), Color(0, 0, 0, 0.38 - 0.15 * lift))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	# Fixing plate, then the chain as a line of links.
	draw_rect(Rect2(-26, -10, 52, 10), METAL.darkened(0.3))
	draw_arc(Vector2(0, 5), 6.0, 0, TAU, 16, METAL, 3.0, true)
	var links := 7
	for i in links:
		var p := Vector2(0, 10).lerp(top, (i + 0.5) / links)
		draw_arc(p, 5.0, 0, TAU, 12, METAL if i % 2 == 0 else METAL.darkened(0.25), 2.5, true)

	# Everything from here is drawn in the bag's own space: (0, 0) is where the chain ends.
	draw_set_transform(top, -tilt, Vector2(scale_now, scale_now))
	var body := Rect2(-BAG_W / 2.0, STRAPS, BAG_W, BAG_H)
	for x: float in [-BAG_W * 0.38, 0.0, BAG_W * 0.38]:
		draw_line(Vector2.ZERO, Vector2(x, STRAPS + 6.0), METAL.darkened(0.15), 3.0, true)
	draw_circle(Vector2.ZERO, 6.0, METAL)

	draw_colored_polygon(_rounded(body, 30.0), BAG_COLOUR)
	# Flat shading: a darker right side and a thin light strip on the left make it look round.
	var outline := _rounded(body, 30.0)
	var shade_x := body.position.x + BAG_W * 0.64
	var shade := PackedVector2Array([Vector2(shade_x, body.position.y)])
	shade.append_array(outline.slice(9, 27))  # the two right-hand corners of the outline
	shade.append(Vector2(shade_x, body.end.y))
	draw_colored_polygon(shade, Color(0, 0, 0, 0.2))
	draw_colored_polygon(_rounded(Rect2(body.position.x + 14, body.position.y + 34, 12, BAG_H - 68), 6.0), Color(1, 1, 1, 0.14))
	# Stitched bands near the top and bottom.
	for y: float in [STRAPS + BAG_H * 0.11, STRAPS + BAG_H * 0.83]:
		draw_rect(Rect2(-BAG_W / 2.0, y, BAG_W, 18.0), BAND_COLOUR)
		draw_dashed_line(Vector2(-BAG_W / 2.0 + 6, y + 9), Vector2(BAG_W / 2.0 - 6, y + 9), Color(1, 1, 1, 0.25), 1.5, 6.0)
	if flash > 0.0:
		draw_colored_polygon(_rounded(body, 30.0), Color(1, 1, 1, 0.42 * flash))

	# Impact marks: a ring that grows and sparks that fly out, in the colour of the hand.
	for impact in impacts:
		var k: float = impact["age"] / 0.4
		var colour: Color = impact["colour"]
		var pos: Vector2 = impact["pos"]
		var power: float = impact["power"]
		draw_arc(pos, 14.0 + 70.0 * k * power, 0, TAU, 40, Color(colour, 1.0 - k), 6.0 * (1.0 - k) + 1.0, true)
		draw_circle(pos, 16.0 * (1.0 - k), Color(1, 1, 1, 0.8 * (1.0 - k)))
		for a: float in impact["sparks"]:
			var dir := Vector2(cos(a), sin(a))
			draw_line(pos + dir * (20.0 + 90.0 * k * power), pos + dir * (34.0 + 120.0 * k * power), Color(colour, 1.0 - k), 3.0, true)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
