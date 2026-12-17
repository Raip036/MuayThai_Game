## Tests for the choosing rules of the menu (menu.gd).
##
## What is checked:
##   the four cards are in the order Hands, Techniques, Pads, Free bag, and Pads is first chosen
##   left and right move one card and stop at the ends
##   every mode name finds its own card
##   the pad level stays between easy and hard
##   only the Pads card shows the level row and names the level keys
##   the "Best" line is empty until there is a score, and Free bag keeps none
##   the cards never overlap or leave the screen, and the chosen one is the larger
##
## The script is loaded with preload and only its constants and static functions are used,
## so no scene and no tracker are needed.
##
## Run from the project folder (the folder that holds godot/ and tracker/):
##   godot --headless --path godot --script res://tests/test_menu.gd
## On a fresh checkout run "godot --headless --path godot --import" once first.
extends SceneTree

const Menu := preload("res://menu.gd")

var passed := 0
var failed := 0


func _init() -> void:
	check("the cards are Hands, Techniques, Pads, Free bag", _order())
	check("Pads is chosen when the game opens", _first_card())
	check("left and right move one card", _moves())
	check("moving stops at the ends and does not wrap", _ends())
	check("every mode finds its own card", _card_of())
	check("the pad level stays between easy and hard", _levels())
	check("only Pads shows the level row", _level_row())
	check("the level keys are named only on the Pads card", _hints())
	check("the best line is empty until there is a score", _best_text())
	check("Free bag keeps no best score", _keeps_best())
	check("the cards do not overlap and stay on the screen", _rects())
	check("the chosen card is the larger one", _chosen_size())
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
		print("ok    %s" % name)
	else:
		failed += 1
		print("FAIL  %s: %s" % [name, problem])


func _order() -> String:
	var names: Array[String] = []
	var modes: Array[String] = []
	for card: Dictionary in Menu.CARDS:
		var title: String = card["name"]
		var mode: String = card["mode"]
		names.append(title)
		modes.append(mode)
	if names != ["Hands", "Techniques", "Pads", "Free bag"]:
		return "names are %s" % str(names)
	# These are main.gd's MODE_KEYS, which is how the menu tells the game what to start.
	if modes != ["hands", "techniques", "pads", "free"]:
		return "modes are %s" % str(modes)
	return ""


func _first_card() -> String:
	var mode: String = Menu.mode_key(Menu.FIRST_CARD)
	return "" if mode == "pads" else "it is %s" % mode


func _moves() -> String:
	if Menu.moved(2, -1) != 1:
		return "left from 2 gives %d" % Menu.moved(2, -1)
	if Menu.moved(2, 1) != 3:
		return "right from 2 gives %d" % Menu.moved(2, 1)
	return ""


func _ends() -> String:
	var last: int = Menu.CARDS.size() - 1
	if Menu.moved(0, -1) != 0:
		return "left from the first card gives %d" % Menu.moved(0, -1)
	if Menu.moved(last, 1) != last:
		return "right from the last card gives %d" % Menu.moved(last, 1)
	return ""


func _card_of() -> String:
	for i in Menu.CARDS.size():
		var mode: String = Menu.mode_key(i)
		if Menu.card_of(mode) != i:
			return "%s gives card %d, not %d" % [mode, Menu.card_of(mode), i]
	if Menu.card_of("no such mode") != Menu.FIRST_CARD:
		return "an unknown mode does not give the first card"
	return ""


func _levels() -> String:
	var wanted := {-1: 0, 0: 0, 1: 1, 2: 2, 3: 2, 9: 2}
	for level: int in wanted:
		var want: int = wanted[level]
		if Menu.clamped_level(level, 3) != want:
			return "%d gives %d, not %d" % [level, Menu.clamped_level(level, 3), want]
	return ""


func _level_row() -> String:
	for i in Menu.CARDS.size():
		var mode: String = Menu.mode_key(i)
		if Menu.has_levels(i) != (mode == "pads"):
			return "wrong for %s" % mode
	return ""


func _hints() -> String:
	for i in Menu.CARDS.size():
		var rows: Array = Menu.hint_rows(i)
		if rows.size() != 2:
			return "%s has %d rows of keys, not 2" % [Menu.mode_key(i), rows.size()]
		var words := ""
		for row: Array in rows:
			for pair: Array in row:
				if pair.size() != 2 or pair[0] == "" or pair[1] == "":
					return "%s has a key with nothing after it: %s" % [Menu.mode_key(i), str(pair)]
				words += "%s %s; " % [pair[0], pair[1]]
		if words.contains("level") != Menu.has_levels(i):
			return "wrong for %s: %s" % [Menu.mode_key(i), words]
		for word: String in ["Left  Right choose", "Enter start", "C check-in", "F full screen", "Esc quit"]:
			if not words.contains(word):
				return "%s is missing '%s'" % [Menu.mode_key(i), word]
	return ""


func _best_text() -> String:
	if Menu.best_text(0) != "":
		return "no score gives '%s'" % Menu.best_text(0)
	if Menu.best_text(110) != "Best 110":
		return "110 gives '%s'" % Menu.best_text(110)
	return ""


func _keeps_best() -> String:
	for i in Menu.CARDS.size():
		var mode: String = Menu.mode_key(i)
		if Menu.keeps_best(i) != (mode != "free"):
			return "wrong for %s" % mode
	return ""


func _rects() -> String:
	var screen := Rect2(Vector2.ZERO, Menu.SCREEN)
	for chosen in Menu.CARDS.size():
		var rects: Array[Rect2] = Menu.card_rects(chosen)
		if rects.size() != Menu.CARDS.size():
			return "%d cards for chosen %d" % [rects.size(), chosen]
		for i in rects.size():
			if not screen.encloses(rects[i]):
				return "card %d is off the screen when %d is chosen" % [i, chosen]
			if i > 0 and rects[i].position.x < rects[i - 1].end.x + 1.0:
				return "cards %d and %d touch when %d is chosen" % [i - 1, i, chosen]
	return ""


func _chosen_size() -> String:
	for chosen in Menu.CARDS.size():
		var rects: Array[Rect2] = Menu.card_rects(chosen)
		for i in rects.size():
			if i != chosen and rects[i].get_area() >= rects[chosen].get_area():
				return "card %d is not smaller than the chosen card %d" % [i, chosen]
	return ""
