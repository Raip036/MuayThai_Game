extends SceneTree
## Tests for the "Get in position" screen (setup.gd): what it says about made-up bodies.
## Run from the godot folder:
##   godot --headless --script res://tests/test_setup.gd

const Setup := preload("res://setup.gd")

var passed := 0
var failed := 0


func _init() -> void:
	check("a body in the middle with hands up is ready", _ready_body())
	check("no shoulders means stand in front of the camera", _nobody())
	check("hips out of the picture means step back", _no_hips())
	check("hips the tracker is unsure of do not count", _unsure_hips())
	check("standing too close means step back", _too_close())
	check("standing too far away means come closer", _too_far())
	check("standing at the side means move to the middle", _at_the_side())
	check("hands out of the picture means hold them up", _no_hands())
	check("a point at the very edge counts as cut off", _edge())
	check("too few points is not ready and does not crash", _short_list())
	print("")
	if failed == 0:
		print("All %d tests passed" % passed)
	else:
		print("%d of %d tests FAILED" % [failed, passed + failed])
	quit(1 if failed > 0 else 0)


## problem is "" when the test passed, or a sentence saying what was wrong.
func check(name: String, problem: String) -> void:
	if problem == "":
		passed += 1
		print("ok    ", name)
	else:
		failed += 1
		print("FAIL  ", name, ": ", problem)


## A body standing in the middle of the picture, head to hips, hands by the chin.
## width is the shoulder width and middle is where the body is, left to right.
func body(width := 0.2, middle := 0.5) -> Array:
	var points: Array = []
	for i in 33:
		points.append(Vector2(middle, 0.5))
	points[Setup.NOSE] = Vector2(middle, 0.2)
	points[Setup.LEFT_SHOULDER] = Vector2(middle - width / 2.0, 0.35)
	points[Setup.RIGHT_SHOULDER] = Vector2(middle + width / 2.0, 0.35)
	points[Setup.LEFT_WRIST] = Vector2(middle - width / 3.0, 0.3)
	points[Setup.RIGHT_WRIST] = Vector2(middle + width / 3.0, 0.3)
	points[Setup.LEFT_HIP] = Vector2(middle - width / 3.0, 0.8)
	points[Setup.RIGHT_HIP] = Vector2(middle + width / 3.0, 0.8)
	return points


func all_sure() -> Array:
	var sure: Array = []
	for i in 33:
		sure.append(0.95)
	return sure


## Checks one answer: whether it is ready and a word its advice must contain.
func expect(answer: Dictionary, ready: bool, word: String) -> String:
	var is_ready: bool = answer["ready"]
	var advice: String = answer["advice"]
	if is_ready != ready:
		return "ready is %s, advice '%s'" % [is_ready, advice]
	if not advice.contains(word):
		return "advice is '%s', expected it to say '%s'" % [advice, word]
	return ""


func _ready_body() -> String:
	var answer: Dictionary = Setup.position_check(body(), all_sure())
	if not (answer["head"] and answer["hips"] and answer["hands"]):
		return "not everything is ticked: %s" % str(answer)
	return expect(answer, true, "Hold it")


func _nobody() -> String:
	var sure := all_sure()
	sure[Setup.LEFT_SHOULDER] = 0.1
	var answer: Dictionary = Setup.position_check(body(), sure)
	if answer["head"]:
		return "the head is ticked without shoulders"
	return expect(answer, false, "in front of the camera")


func _no_hips() -> String:
	var points := body()
	points[Setup.LEFT_HIP] = Vector2(0.45, 1.1)
	points[Setup.RIGHT_HIP] = Vector2(0.55, 1.1)
	var answer: Dictionary = Setup.position_check(points, all_sure())
	if answer["hips"]:
		return "hips below the picture are ticked"
	return expect(answer, false, "Step back")


func _unsure_hips() -> String:
	var sure := all_sure()
	sure[Setup.RIGHT_HIP] = 0.2
	var answer: Dictionary = Setup.position_check(body(), sure)
	if answer["hips"]:
		return "hips are ticked with one the tracker is unsure of"
	return expect(answer, false, "Step back")


func _too_close() -> String:
	return expect(Setup.position_check(body(0.6), all_sure()), false, "Step back")


func _too_far() -> String:
	return expect(Setup.position_check(body(0.04), all_sure()), false, "closer")


func _at_the_side() -> String:
	return expect(Setup.position_check(body(0.2, 0.15), all_sure()), false, "middle")


func _no_hands() -> String:
	var sure := all_sure()
	sure[Setup.LEFT_WRIST] = 0.1
	var answer: Dictionary = Setup.position_check(body(), sure)
	if answer["hands"]:
		return "hands are ticked with one hand missing"
	return expect(answer, false, "hands up")


func _edge() -> String:
	var points := body()
	points[Setup.NOSE] = Vector2(0.5, 0.005)
	if Setup.in_picture(points, all_sure(), Setup.NOSE):
		return "a nose at the top edge counts as in the picture"
	if not Setup.in_picture(body(), all_sure(), Setup.NOSE):
		return "a nose well inside the picture does not count"
	return ""


func _short_list() -> String:
	var answer: Dictionary = Setup.position_check([], [])
	return expect(answer, false, "in front of the camera")
