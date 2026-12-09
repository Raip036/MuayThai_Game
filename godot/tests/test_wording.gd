## Wording checks for the check-in screens.
##
## test_planner.gd checks every string in planner_rules.gd. The pages and the session runner
## add their own text (key hints, page headings, the done page), so this file reads their
## source code and checks every piece of text in quotes that a player could see.
##
## What counts as player text: a string in double quotes that holds a space. Code names such
## as "pads", "see_professional" or "user://" have no space and are skipped.
##
## Run from the project folder (the folder that holds godot/ and tracker/):
##   godot --headless --path godot --script res://tests/test_wording.gd
## On a fresh checkout run "godot --headless --path godot --import" once first.
extends SceneTree

const PlannerRules := preload("res://planner_rules.gd")

## The files whose text belongs to the check-in.
const FILES: Array = ["res://pages.gd", "res://session.gd"]

var passed := 0
var failed := 0


func _init() -> void:
	var texts := {}  # text -> "file:line"
	for path: String in FILES:
		_collect(path, texts)
	check("found the check-in text", "" if texts.size() >= 20 else "only %d strings found" % texts.size())
	check("no banned word", _banned(texts))
	check("no exclamation marks", _marks(texts, [char(0x21)]))
	check("no long dashes", _marks(texts, [char(0x2014), char(0x2013)]))
	check("no medication words", _words(texts, ["medic", "medicine", "insulin", "semaglutide", "tirzepatide"]))
	check("sentence case", _sentence_case(texts))
	print("")
	print("Checked %d pieces of text in %s" % [texts.size(), ", ".join(FILES)])
	if failed == 0:
		print("All %d tests passed" % passed)
	else:
		print("%d of %d tests passed" % [passed, passed + failed])
	quit(failed)


func check(name: String, problem: String) -> void:
	if problem == "":
		passed += 1
		print("ok   " + name)
	else:
		failed += 1
		print("FAIL " + name + " -> " + problem)


## Every string in double quotes that holds a space, with where it was found.
func _collect(path: String, into: Dictionary) -> void:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		into["(missing file " + path + ")"] = path
		return
	var number := 0
	while not file.eof_reached():
		var line := file.get_line()
		number += 1
		var code := line.strip_edges()
		if code.begins_with("#"):
			continue  # comments are for the reader of the code, not the player
		var parts := line.split("\"")
		# Odd parts sit between quotes. Lines with escaped quotes are rare here and still split
		# into readable pieces.
		for i in range(1, parts.size(), 2):
			var text: String = parts[i]
			if text.contains(" ") and not text.begins_with("%") and not text.contains("://"):
				into[text] = "%s:%d" % [path.get_file(), number]


func _banned(texts: Dictionary) -> String:
	return _words(texts, PlannerRules.BANNED_WORDS)


func _words(texts: Dictionary, words: Array) -> String:
	var found: Array = []
	for text: String in texts:
		var lower := text.to_lower()
		for word: String in words:
			if lower.contains(word):
				found.append("\"%s\" (%s) has \"%s\"" % [text, texts[text], word])
	return "; ".join(found)


func _marks(texts: Dictionary, marks: Array) -> String:
	var found: Array = []
	for text: String in texts:
		for mark: String in marks:
			if text.contains(mark):
				found.append("\"%s\" (%s)" % [text, texts[text]])
	return "; ".join(found)


## Sentence case: text starts with a capital letter or a digit. Pieces that start with a
## space follow a key name in a hint line ("Esc" + "  cancel") and are skipped.
func _sentence_case(texts: Dictionary) -> String:
	var found: Array = []
	for text: String in texts:
		if text.begins_with(" "):
			continue
		var trimmed := text.strip_edges()
		if trimmed.length() < 4 or not trimmed[0].is_valid_identifier():
			continue
		var first := trimmed[0]
		if first != first.to_upper() and not first.is_valid_int():
			found.append("\"%s\" (%s)" % [text, texts[text]])
	return "; ".join(found)
