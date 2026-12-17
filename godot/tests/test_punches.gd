## Tests for the punch list (punches.gd) and the pad combinations (pad_drill.gd).
##
## What is checked:
##   every punch has the right name on screen, for both hands
##   every step of every pad combination is a slip or a punch the game knows
##   with the extra punches off, no Techniques prompt, key or combination uses one
##   with them on, the new prompts, keys and combinations can come up
##   each difficulty level's range of combinations is inside the lists
##
## The scripts are loaded with preload and only their constants and static functions are
## used, so no scene and no tracker are needed.
##
## Run from the project folder (the folder that holds godot/ and tracker/):
##   godot --headless --path godot --script res://tests/test_punches.gd
## On a fresh checkout run "godot --headless --path godot --import" once first.
extends SceneTree

const Punches := preload("res://punches.gd")
const PadDrill := preload("res://pad_drill.gd")
const Trainer := preload("res://trainer.gd")

const NONE: Array[String] = []
## How many times the random picks are repeated. Enough that a combination with a 1 in 20
## chance is all but certain to come up.
const PICKS := 4000

var passed := 0
var failed := 0


func _init() -> void:
	check("names of the four original punches", _original_names())
	check("names of the extra punches", _extra_names())
	check("an unknown technique is named by its hand", _unknown_names())
	check("step names turn back into the same punch", _round_trip())
	check("no two keys throw the same punch, and no key is used twice", _keys())
	check("extra keys do nothing when off, and work when on", _key_switch())
	check("Techniques prompts: the original six when off", _prompts_off())
	check("Techniques prompts: four more when on, by technique", _prompts_on())
	check("extras_in keeps only the extra punches", _extras_in())
	check("the three extra punches land on their name, the rest on the early hit", _lands_on_name())
	check("no lead overhand or lead hammer fist in keys, prompts or combinations", _rear_only())
	check("every combination step is a slip or a known punch", _steps_known())
	check("the original combinations use no extra punch", _base_combos_clean())
	check("every extra combination uses an extra punch", _extra_combos_extra())
	check("the six new combinations are all there", _new_combos_present())
	check("level ranges are inside the lists", _level_ranges())
	check("easy gets at most the first extra combination, hard gets all", _level_extras())
	check("extras off: no level can pick an extra combination", _picks_off())
	check("extras on: every allowed extra combination can be picked", _picks_on())
	check("only some extras on: combinations needing the others are left out", _picks_partial())
	check("the same combination is never picked twice in a row", _no_repeat())
	check("the key hint line has a form without the extra keys", _hints())
	check("a longer call gets longer to read, at every level", _call_times())
	check("the call is written with a capital and commas", _call_words())
	check("the call wraps between steps and loses none", _call_lines())
	print("")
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


## "" when the label is as expected, otherwise a description of the difference.
func _name(technique: String, lead: bool, want: String) -> String:
	var hand := "left" if lead else "right"
	var got: String = Punches.label(technique, lead, hand)
	return "" if got == want else "%s lead=%s gave \"%s\", wanted \"%s\"; " % [technique, lead, got, want]


func _original_names() -> String:
	return (_name("jab", true, "Jab") + _name("cross", false, "Cross")
		+ _name("hook", true, "Lead hook") + _name("hook", false, "Rear hook")
		+ _name("uppercut", true, "Lead uppercut") + _name("uppercut", false, "Rear uppercut"))


func _extra_names() -> String:
	return (_name("shovel", true, "Lead shovel hook") + _name("shovel", false, "Rear shovel hook")
		+ _name("overhand", false, "Rear overhand") + _name("overhand", true, "Lead overhand")
		+ _name("hammer", false, "Rear hammer fist") + _name("hammer", true, "Lead hammer fist"))


func _unknown_names() -> String:
	return _name("punch", true, "Left punch") + _name("punch", false, "Right punch") + _name("elbow", false, "Right punch")


func _round_trip() -> String:
	var problems := ""
	for technique: String in Punches.BASE + Punches.EXTRA:
		for lead: bool in [true, false]:
			if (technique == "jab" and not lead) or (technique == "cross" and lead):
				continue  # a jab is the lead hand and a cross the rear, by definition
			var text: String = Punches.step_name(technique, lead)
			var back: Array = Punches.from_step_name(text)
			if back != [technique, lead]:
				problems += "\"%s\" came back as %s; " % [text, back]
	if not Punches.from_step_name("slip left").is_empty() or not Punches.from_step_name("left punch").is_empty():
		problems += "a name that is not a punch was accepted; "
	return problems


func _keys() -> String:
	var problems := ""
	var seen := {}
	for key: int in Punches.KEYS.keys() + Punches.EXTRA_KEYS.keys():
		var punch: Array = Punches.KEYS[key] if Punches.KEYS.has(key) else Punches.EXTRA_KEYS[key]
		if seen.has(punch):
			problems += "%s is on two keys; " % [punch]
		seen[punch] = true
	for key: int in Punches.EXTRA_KEYS:
		if Punches.KEYS.has(key):
			problems += "key %s is in both lists; " % OS.get_keycode_string(key)
		# Keys the game already uses for something else (see main.gd).
		if key in [KEY_F, KEY_C, KEY_SPACE, KEY_TAB, KEY_ESCAPE, KEY_1, KEY_2, KEY_3, KEY_LEFT, KEY_RIGHT, KEY_ENTER]:
			problems += "key %s is taken; " % OS.get_keycode_string(key)
		if not Punches.is_extra(Punches.EXTRA_KEYS[key][0]):
			problems += "key %s is not an extra punch; " % OS.get_keycode_string(key)
	for key: int in Punches.KEYS:
		if Punches.is_extra(Punches.KEYS[key][0]):
			problems += "key %s throws an extra punch but is always on; " % OS.get_keycode_string(key)
	return problems


func _key_switch() -> String:
	var problems := ""
	var want := {KEY_D: ["shovel", true], KEY_G: ["shovel", false], KEY_E: ["overhand", false], KEY_R: ["hammer", false]}
	for key: int in want:
		if not Punches.key_punch(key, NONE).is_empty():
			problems += "%s works with extras off; " % OS.get_keycode_string(key)
		if Punches.key_punch(key, Punches.EXTRA) != want[key]:
			problems += "%s gave %s; " % [OS.get_keycode_string(key), Punches.key_punch(key, Punches.EXTRA)]
	if Punches.key_punch(KEY_Q, NONE) != ["jab", true] or Punches.key_punch(KEY_X, Punches.EXTRA) != ["uppercut", false]:
		problems += "an original key changed; "
	# Only the shovel hook on: its keys work and the other two do not.
	if Punches.key_punch(KEY_D, ["shovel"]).is_empty() or not Punches.key_punch(KEY_E, ["shovel"]).is_empty():
		problems += "keys do not follow the list of extras; "
	if not Punches.key_punch(KEY_F, Punches.EXTRA).is_empty():
		problems += "F throws a punch; "
	return problems


func _prompts_off() -> String:
	var prompts: Array = Punches.prompts(NONE)
	if prompts != Punches.PROMPTS or prompts.size() != 6:
		return "got %s" % [prompts]
	for prompt: Array in prompts:
		if Punches.is_extra(prompt[0]):
			return "%s is an extra punch" % [prompt]
	return ""


func _prompts_on() -> String:
	var problems := ""
	var all: Array = Punches.prompts(Punches.EXTRA)
	for want: Array in [["shovel", true], ["shovel", false], ["overhand", false], ["hammer", false]]:
		if not all.has(want):
			problems += "%s is missing; " % [want]
	if all.size() != 10:
		problems += "%d prompts, wanted 10; " % all.size()
	var some: Array = Punches.prompts(["overhand"])
	if some.size() != 7 or not some.has(["overhand", false]) or some.has(["hammer", false]):
		problems += "with only the overhand on got %s; " % [some]
	# Every prompt must have a name to show.
	for prompt: Array in all:
		if Punches.label(prompt[0], prompt[1], "left").ends_with(" punch"):
			problems += "%s has no name; " % [prompt]
	return problems


func _extras_in() -> String:
	var problems := ""
	if Punches.extras_in(["jab", "cross", "hook", "uppercut"]) != NONE:
		problems += "the base four gave extras; "
	if Punches.extras_in(["jab", "cross", "hook", "uppercut", "shovel", "overhand", "hammer"]) != Punches.EXTRA:
		problems += "all seven did not give all three; "
	if Punches.extras_in(["hammer", "jab", "elbow"]) != (["hammer"] as Array[String]):
		problems += "a mixed list was read wrongly; "
	return problems


func _lands_on_name() -> String:
	var problems := ""
	for technique: String in ["jab", "cross", "hook", "uppercut", "punch"]:
		if Punches.lands_on_name(technique):
			problems += technique + " should land on its early hit; "
	for technique: String in ["shovel", "overhand", "hammer"]:
		if not Punches.lands_on_name(technique):
			problems += technique + " should wait for its name; "
	return problems


## The tracker's model only knows the rear overhand and the rear hammer fist.
func _rear_only() -> String:
	var problems := ""
	for punch: Array in Punches.prompts(Punches.EXTRA) + Punches.KEYS.values() + Punches.EXTRA_KEYS.values():
		if punch[0] in ["overhand", "hammer"] and punch[1]:
			problems += "lead %s in a prompt or key; " % punch[0]
	for number: int in _total():
		for item: String in PadDrill.combo(number):
			var step: Dictionary = PadDrill.make_step(item)
			if step.get("type") == "strike" and step["technique"] in ["overhand", "hammer"] and step["lead"]:
				problems += "\"%s\" in combination %d; " % [item, number]
	return problems


func _total() -> int:
	return PadDrill.COMBOS.size() + PadDrill.EXTRA_COMBOS.size()


## The extra techniques a combination needs.
func _extras_of(number: int) -> Array:
	var out: Array = []
	for item: String in PadDrill.combo(number):
		var step: Dictionary = PadDrill.make_step(item)
		if step.get("type") == "strike" and Punches.is_extra(step["technique"]):
			out.append(step["technique"])
	return out


func _steps_known() -> String:
	var problems := ""
	for number: int in _total():
		if PadDrill.combo(number).is_empty():
			problems += "combination %d is empty; " % number
		for item: String in PadDrill.combo(number):
			var step: Dictionary = PadDrill.make_step(item)
			if step.is_empty():
				problems += "\"%s\" in combination %d is not known; " % [item, number]
			elif step["type"] == "slip":
				if absf(step["dir"]) != 1.0:
					problems += "\"%s\" has no side; " % item
			else:
				var technique: String = step["technique"]
				if not (Punches.BASE.has(technique) or Punches.EXTRA.has(technique)):
					problems += "\"%s\" is technique %s; " % [item, technique]
				if step["hand"] != ("left" if step["lead"] else "right"):
					problems += "\"%s\" has the wrong hand; " % item
				# The call the coach makes must read as the name used everywhere else.
				if item != Punches.step_name(technique, step["lead"]):
					problems += "\"%s\" is not written as \"%s\"; " % [item, Punches.step_name(technique, step["lead"])]
				if item.begins_with("rear") and step["lead"]:
					problems += "\"%s\" was read as the lead hand; " % item
	return problems


func _base_combos_clean() -> String:
	for number: int in PadDrill.COMBOS.size():
		if not _extras_of(number).is_empty():
			return "combination %d uses %s" % [number, _extras_of(number)]
	return ""


func _extra_combos_extra() -> String:
	for number: int in range(PadDrill.COMBOS.size(), _total()):
		if _extras_of(number).is_empty():
			return "extra combination %d uses no extra punch" % number
	return ""


func _new_combos_present() -> String:
	var problems := ""
	var have: Array = []
	for combination: Array in PadDrill.EXTRA_COMBOS:
		have.append(", ".join(PackedStringArray(combination)))
	for want: String in ["jab, rear overhand", "slip right, rear overhand", "jab, cross, lead hook, rear overhand",
			"lead shovel hook, lead hook", "jab, rear shovel hook, lead hook", "jab, cross, rear hammer fist"]:
		if not have.has(want):
			problems += "\"%s\" is missing; " % want
	return problems


func _level_ranges() -> String:
	var problems := ""
	for level: int in PadDrill.LEVELS.size():
		var first: int = PadDrill.LEVELS[level]["first"]
		var last: int = PadDrill.LEVELS[level]["last"]
		var extras: int = PadDrill.LEVELS[level]["extras"]
		if first < 0 or last >= PadDrill.COMBOS.size() or first > last:
			problems += "level %d has first %d and last %d; " % [level, first, last]
		if extras < 0 or extras > PadDrill.EXTRA_COMBOS.size():
			problems += "level %d has %d extras; " % [level, extras]
		for number: int in PadDrill.extra_choices(level, Punches.EXTRA):
			if number < PadDrill.COMBOS.size() or number >= _total():
				problems += "level %d offers combination %d; " % [level, number]
	return problems


func _level_extras() -> String:
	var problems := ""
	var easy: Array = PadDrill.extra_choices(0, Punches.EXTRA)
	if easy.size() > 1 or (easy.size() == 1 and easy[0] != PadDrill.COMBOS.size()):
		problems += "easy offers %s; " % [easy]
	var counts: Array = []
	for level: int in PadDrill.LEVELS.size():
		counts.append(PadDrill.extra_choices(level, Punches.EXTRA).size())
	if counts[2] != PadDrill.EXTRA_COMBOS.size():
		problems += "hard offers %d of %d; " % [counts[2], PadDrill.EXTRA_COMBOS.size()]
	if counts[0] > counts[1] or counts[1] > counts[2]:
		problems += "a harder level offers fewer: %s; " % [counts]
	return problems


func _picks_off() -> String:
	for level: int in PadDrill.LEVELS.size():
		if not PadDrill.extra_choices(level, NONE).is_empty():
			return "level %d offers extra combinations with extras off" % level
		var last := -1
		for i: int in PICKS:
			var pick: int = PadDrill.pick_combo(level, i % 40, last, NONE)
			if pick < PadDrill.LEVELS[level]["first"] or pick > PadDrill.LEVELS[level]["last"]:
				return "level %d picked combination %d" % [level, pick]
			last = pick
	return ""


func _picks_on() -> String:
	var problems := ""
	for level: int in PadDrill.LEVELS.size():
		var seen := {}
		var last := -1
		for i: int in PICKS:
			var pick: int = PadDrill.pick_combo(level, i % 40, last, Punches.EXTRA)
			if pick < 0 or pick >= _total():
				return "level %d picked combination %d" % [level, pick]
			seen[pick] = true
			last = pick
		for number: int in PadDrill.extra_choices(level, Punches.EXTRA):
			if not seen.has(number):
				problems += "level %d never picked extra combination %d; " % [level, number]
		for number: int in range(PadDrill.COMBOS.size(), _total()):
			if seen.has(number) and not PadDrill.extra_choices(level, Punches.EXTRA).has(number):
				problems += "level %d picked extra combination %d, which it does not use; " % [level, number]
		# The ordinary combinations must still come up.
		var ordinary := 0
		for number: int in seen:
			if number < PadDrill.COMBOS.size():
				ordinary += 1
		if ordinary == 0:
			problems += "level %d only picked extra combinations; " % level
	return problems


func _picks_partial() -> String:
	var problems := ""
	for extras: Array in [["shovel"], ["overhand"], ["hammer"], ["shovel", "hammer"]]:
		var last := -1
		for i: int in PICKS:
			var pick: int = PadDrill.pick_combo(2, i % 40, last, extras)
			for technique: String in _extras_of(pick):
				if not extras.has(technique):
					return "with %s on, combination %d needs %s" % [extras, pick, technique]
			last = pick
		if PadDrill.extra_choices(2, extras).is_empty():
			problems += "with %s on, hard has no extra combination; " % [extras]
	return problems


func _no_repeat() -> String:
	for extras: Array in [NONE, Punches.EXTRA]:
		for level: int in PadDrill.LEVELS.size():
			var last := -1
			for i: int in PICKS:
				var pick: int = PadDrill.pick_combo(level, i % 40, last, extras)
				if pick == last:
					return "level %d picked combination %d twice running" % [level, pick]
				last = pick
	return ""


func _hints() -> String:
	var problems := ""
	if Punches.key_hints(NONE) != ([""] as Array[String]):
		problems += "with extras off the line changes; "
	var on: Array = Punches.key_hints(Punches.EXTRA)
	if on.size() < 2 or on[-1] != "":
		problems += "with extras on there is no way to leave the keys out; "
	for i: int in range(1, on.size()):
		if on[i].length() > on[i - 1].length():
			problems += "the forms are not longest first; "
	return problems


func _call_times() -> String:
	for level: int in PadDrill.LEVELS.size():
		if PadDrill.call_time(level, 1) != float(PadDrill.LEVELS[level]["call"]):
			return "level %d: a one-step call does not get the base time" % level
		for count: int in range(2, 8):
			if PadDrill.call_time(level, count) <= PadDrill.call_time(level, count - 1):
				return "level %d: %d steps get no longer than %d" % [level, count, count - 1]
		if level > 0 and PadDrill.call_time(level, 4) >= PadDrill.call_time(level - 1, 4):
			return "level %d is not quicker than the level below" % level
	return ""


func _call_words() -> String:
	var names: Array[String] = ["jab", "slip left", "lead hook"]
	var want: Array[String] = ["Jab,", "slip left,", "lead hook"]
	var got: Array[String] = Trainer.call_words(names)
	return "" if got == want else "got %s" % str(got)


func _call_lines() -> String:
	# Seven words of width 100 with a gap of 10, in a box 340 wide: three fit on a line.
	var widths: Array[float] = [100.0, 100.0, 100.0, 100.0, 100.0, 100.0, 100.0]
	var lines: Array = Trainer.call_lines(widths, 10.0, 340.0)
	if str(lines) != "[[0, 1, 2], [3, 4, 5], [6]]":
		return "got %s" % str(lines)
	# One word wider than the box still gets a line of its own and is not dropped.
	var wide: Array[float] = [500.0, 50.0]
	if str(Trainer.call_lines(wide, 10.0, 340.0)) != "[[0], [1]]":
		return "a wide word was lost: %s" % str(Trainer.call_lines(wide, 10.0, 340.0))
	return ""

