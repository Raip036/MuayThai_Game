extends SceneTree
## Tests for planner_rules.gd, the rule table behind the training check-in.
##
## Run from the project root (the folder that holds README.md), where $G is the Godot 4
## program:
##   $G --headless --path godot --script res://tests/test_planner.gd
## On a fresh checkout that Godot has never opened, run this once first:
##   $G --headless --path godot --import
##
## Each test prints "ok" or "FAIL" with a reason. The last line is "All N tests passed" or
## "K of N tests passed", and the exit code is the number of failures (0 means all passed).
## A table at the end shows how many of the 576 answer sets land on each rule.
##
## The rule table is small, so most tests check all 576 combinations of answers and not a
## sample. That is what lets the report say "always" and "never" about it.

const PlannerRules := preload("res://planner_rules.gd")

const PLAN_KEYS := ["flags", "kind", "lines", "prompts", "rest_seconds", "rounds", "rule", "title"]
const KINDS := ["standard", "easier", "light", "rest", "see_professional"]
const RULE_IDS := ["R1", "R2", "R3", "R4", "R5", "R6"]
## The best answer to every question. Tests change one or two answers from here.
const ALL_GOOD := {
	"warning": "none", "energy": "good", "nausea": "none", "dizzy": "none",
	"eaten": "yes", "drunk": "yes", "dose_up": "no",
}
## Each question's answers from best to worst, written out here on purpose so the test
## does not just trust the order in planner_rules.gd.
const WORSE_ORDER := {
	"warning": ["none", "yes"],
	"energy": ["good", "ok", "low", "wiped"],
	"nausea": ["none", "bit", "bad"],
	"dizzy": ["none", "little", "yes"],
	"eaten": ["yes", "no"],
	"drunk": ["yes", "little"],
	"dose_up": ["no", "yes"],
}
## The only strings allowed to hold a banned word: banned word -> where it may appear.
## Question 7 has to ask about starting or going up, and the opt-in page has to say who
## the check-in is for.
const QUESTION_7 := 6
const OPT_IN_WHO_FOR := 1

var total := 0
var failures := 0
var sets: Array = []


func _init() -> void:
	sets = PlannerRules.all_answer_sets()
	check("there are exactly 576 answer sets", test_count())
	check("validate accepts every answer set", test_validate_accepts())
	check("validate rejects a missing key", test_validate_missing())
	check("validate rejects an unknown value", test_validate_unknown())
	check("invalid answers give an empty plan", test_invalid_plan())
	check("every plan has exactly the agreed keys", test_plan_shape())
	check("a warning sign always gives see_professional", test_warning_always_wins())
	check("every rule fires for at least one set", test_every_rule_fires())
	check("R1 example: warning sign", test_r1())
	check("R2 examples: sick, dizzy, wiped out", test_r2())
	check("R3 example: four caution flags", test_r3())
	check("R4 examples: two flags, three flags, a little dizzy", test_r4())
	check("R5 example: one caution flag", test_r5())
	check("R6 example: no flags", test_r6())
	check("caution flags use the agreed names", test_flag_names())
	check("easier at level 0 stays at 0 with the easiest level wording", test_easier_at_bottom())
	check("easier at level 2 gives level 1", test_easier_from_top())
	check("standard keeps the usual level", test_standard_level())
	check("out-of-range usual level is clamped", test_level_clamped())
	check("a worse answer never gives a harder plan", test_monotonic())
	check("never more than two prompts", test_prompt_limit())
	check("prompts follow the priority order", test_prompt_examples())
	check("rounds and rest lengths agree with the kind", test_rounds_and_rest())
	check("RULES and PROMPT_RULES describe every rule", test_rule_tables())
	check("no banned word in any player string", test_banned_words())
	check("no dashes or exclamation marks in any player string", test_punctuation())
	print_distribution()
	if failures == 0:
		print("All %d tests passed" % total)
	else:
		print("%d of %d tests passed" % [total - failures, total])
	quit(failures)


## Every test returns "" for a pass, or the reason it failed.
func check(test_name: String, reason: String) -> void:
	total += 1
	if reason == "":
		print("ok   %s" % test_name)
	else:
		failures += 1
		print("FAIL %s -> %s" % [test_name, reason])


## A copy of ALL_GOOD with some answers changed.
func answers_with(changes: Dictionary) -> Dictionary:
	var answers: Dictionary = ALL_GOOD.duplicate()
	answers.merge(changes, true)
	return answers


## Checks one plan against what a rule should give. count 0 means no rounds.
func expect_plan(answers: Dictionary, usual: int, rule: String, kind: String, count: int, mode: String, seconds: int, level: int, rest: int) -> String:
	var plan: Dictionary = PlannerRules.plan(answers, usual)
	var where: String = " for %s" % str(answers)
	if plan.get("rule") != rule:
		return "rule %s, expected %s%s" % [plan.get("rule"), rule, where]
	if plan["kind"] != kind:
		return "kind %s, expected %s%s" % [plan["kind"], kind, where]
	var rounds: Array = plan["rounds"]
	if rounds.size() != count:
		return "%d rounds, expected %d%s" % [rounds.size(), count, where]
	if plan["rest_seconds"] != rest:
		return "rest %d, expected %d%s" % [plan["rest_seconds"], rest, where]
	for one: Dictionary in rounds:
		if one != {"mode": mode, "seconds": seconds, "level": level}:
			return "round %s, expected %s %d s level %d%s" % [str(one), mode, seconds, level, where]
	return ""


## Runs expect_plan on several answer sets that should all give the same plan.
func expect_all(changes_list: Array, usual: int, rule: String, kind: String, count: int, mode: String, seconds: int, level: int, rest: int) -> String:
	for changes: Dictionary in changes_list:
		var reason: String = expect_plan(answers_with(changes), usual, rule, kind, count, mode, seconds, level, rest)
		if reason != "":
			return reason
	return ""


func test_count() -> String:
	return "" if sets.size() == 576 else "got %d" % sets.size()


func test_validate_accepts() -> String:
	var seen := {}
	for answers: Dictionary in sets:
		if not PlannerRules.validate(answers):
			return "rejected %s" % str(answers)
		seen[str(answers)] = true
	# 576 sets that are all the same would pass the count test, so check they differ.
	return "" if seen.size() == sets.size() else "only %d different sets" % seen.size()


func test_validate_missing() -> String:
	for key: String in ALL_GOOD:
		var answers: Dictionary = ALL_GOOD.duplicate()
		answers.erase(key)
		if PlannerRules.validate(answers):
			return "accepted answers with no %s" % key
	return "" if not PlannerRules.validate({}) else "accepted empty answers"


func test_validate_unknown() -> String:
	for key: String in ALL_GOOD:
		if PlannerRules.validate(answers_with({key: "banana"})):
			return "accepted %s = banana" % key
	# "little" is a real value for other questions but not for energy.
	if PlannerRules.validate(answers_with({"energy": "little"})):
		return "accepted energy = little"
	return "" if not PlannerRules.validate(answers_with({"eaten": 1})) else "accepted a number"


func test_invalid_plan() -> String:
	var plan: Dictionary = PlannerRules.plan(answers_with({"nausea": "terrible"}))
	return "" if plan.is_empty() else "got %s" % str(plan)


func test_plan_shape() -> String:
	for answers: Dictionary in sets:
		var plan: Dictionary = PlannerRules.plan(answers)
		var keys: Array = plan.keys()
		keys.sort()
		if keys != PLAN_KEYS:
			return "keys %s for %s" % [str(keys), str(answers)]
		if not KINDS.has(plan["kind"]):
			return "unknown kind %s" % plan["kind"]
		if not RULE_IDS.has(plan["rule"]):
			return "unknown rule %s" % plan["rule"]
		if plan["title"] == "" or plan["lines"].size() < 1 or plan["lines"].size() > 3:
			return "title or lines wrong for %s" % str(answers)
		if plan["flags"] != PlannerRules.caution_flags(answers):
			return "flags differ from caution_flags for %s" % str(answers)
		if typeof(plan["rest_seconds"]) != TYPE_INT:
			return "rest_seconds is not an int"
	return ""


func test_warning_always_wins() -> String:
	var checked := 0
	for answers: Dictionary in sets:
		if answers["warning"] != "yes":
			continue
		checked += 1
		for usual: int in [0, 1, 2]:
			var plan: Dictionary = PlannerRules.plan(answers, usual)
			if plan["kind"] != "see_professional" or plan["rule"] != "R1":
				return "%s gave %s" % [str(answers), plan["kind"]]
			if not plan["rounds"].is_empty() or not plan["prompts"].is_empty():
				return "%s gave rounds or prompts" % str(answers)
	return "" if checked == 288 else "checked %d sets, expected 288" % checked


func test_every_rule_fires() -> String:
	var counts: Dictionary = rule_counts()
	for id: String in RULE_IDS:
		if counts[id] == 0:
			return "%s never fires" % id
	return ""


func test_r1() -> String:
	return expect_plan(answers_with({"warning": "yes"}), 1, "R1", "see_professional", 0, "", 0, 0, 0)


func test_r2() -> String:
	return expect_all([{"nausea": "bad"}, {"dizzy": "yes"}, {"energy": "wiped"}],
		1, "R2", "rest", 0, "", 0, 0, 0)


func test_r3() -> String:
	return expect_all([
		{"energy": "low", "nausea": "bit", "eaten": "no", "drunk": "little"},
		{"energy": "low", "nausea": "bit", "dizzy": "little", "eaten": "no", "drunk": "little", "dose_up": "yes"},
	], 1, "R3", "rest", 0, "", 0, 0, 0)


func test_r4() -> String:
	return expect_all([
		{"eaten": "no", "drunk": "little"},
		{"energy": "low", "nausea": "bit", "dose_up": "yes"},
		{"dizzy": "little"},
	], 2, "R4", "light", 3, "free", 30, 0, 60)


func test_r5() -> String:
	return expect_all([{"eaten": "no"}, {"energy": "low"}, {"dose_up": "yes"}],
		1, "R5", "easier", 4, "pads", 60, 0, 45)


func test_r6() -> String:
	# "OK" energy is not a caution flag, so it still gets the standard session.
	return expect_all([{}, {"energy": "ok"}], 1, "R6", "standard", 6, "pads", 60, 1, 30)


func test_flag_names() -> String:
	var worst_mild: Dictionary = answers_with({
		"energy": "low", "nausea": "bit", "dizzy": "little", "eaten": "no", "drunk": "little", "dose_up": "yes",
	})
	var flags: Array[String] = PlannerRules.caution_flags(worst_mild)
	var expected: Array[String] = ["low_energy", "nausea", "dizzy", "not_eaten", "not_drunk", "dose_up"]
	if flags != expected:
		return "got %s" % str(flags)
	if not PlannerRules.caution_flags(ALL_GOOD).is_empty():
		return "flags for the best answers"
	# The serious answers are handled by R2 and are not flags.
	var serious: Dictionary = answers_with({"energy": "wiped", "nausea": "bad", "dizzy": "yes"})
	return "" if PlannerRules.caution_flags(serious).is_empty() else "serious answers counted as flags"


func test_easier_at_bottom() -> String:
	var answers: Dictionary = answers_with({"eaten": "no"})
	var reason: String = expect_plan(answers, 0, "R5", "easier", 4, "pads", 60, 0, 45)
	if reason != "":
		return reason
	var line: String = PlannerRules.plan(answers, 0)["lines"][0]
	if not line.contains("at the easiest level") or line.contains("one level easier"):
		return "line was: %s" % line
	return ""


func test_easier_from_top() -> String:
	var answers: Dictionary = answers_with({"eaten": "no"})
	var reason: String = expect_plan(answers, 2, "R5", "easier", 4, "pads", 60, 1, 45)
	if reason != "":
		return reason
	var line: String = PlannerRules.plan(answers, 2)["lines"][0]
	return "" if line.contains("one level easier") else "line was: %s" % line


func test_standard_level() -> String:
	for usual: int in [0, 1, 2]:
		var reason: String = expect_plan(ALL_GOOD, usual, "R6", "standard", 6, "pads", 60, usual, 30)
		if reason != "":
			return reason
	# With no second argument the usual level is 1 (medium).
	var default_level: int = PlannerRules.plan(ALL_GOOD)["rounds"][0]["level"]
	return "" if default_level == 1 else "default level %d" % default_level


func test_level_clamped() -> String:
	var one_flag: Dictionary = answers_with({"eaten": "no"})
	var cases: Array = [
		[ALL_GOOD, 7, "R6", "standard", 6, 2, 30],
		[ALL_GOOD, -3, "R6", "standard", 6, 0, 30],
		[one_flag, 7, "R5", "easier", 4, 1, 45],
		[one_flag, -3, "R5", "easier", 4, 0, 45],
	]
	for c: Array in cases:
		var reason: String = expect_plan(c[0], c[1], c[2], c[3], c[4], "pads", 60, c[5], c[6])
		if reason != "":
			return reason
	var line: String = PlannerRules.plan(one_flag, -3)["lines"][0]
	return "" if line.contains("at the easiest level") else "line was: %s" % line


## The property that matters most: feeling worse can never lead to being asked to do more.
## For every set, every question and every worse option of that question (not only the
## next one), the new plan must be no harder than the old one.
func test_monotonic() -> String:
	var compared := 0
	for answers: Dictionary in sets:
		var before: int = PlannerRules.hardness(PlannerRules.plan(answers))
		for key: String in WORSE_ORDER:
			var order: Array = WORSE_ORDER[key]
			for i: int in range(order.find(answers[key]) + 1, order.size()):
				var worse: Dictionary = answers.duplicate()
				worse[key] = order[i]
				var after: int = PlannerRules.hardness(PlannerRules.plan(worse))
				compared += 1
				if after > before or after < 0:
					return "%s then %s = %s got harder (%d to %d)" % [str(answers), key, order[i], before, after]
				if PlannerRules.severity(worse) <= PlannerRules.severity(answers):
					return "severity did not rise for %s = %s" % [key, order[i]]
	return "" if compared > 0 else "nothing was compared"


func test_prompt_limit() -> String:
	for answers: Dictionary in sets:
		for usual: int in [0, 1, 2]:
			var plan: Dictionary = PlannerRules.plan(answers, usual)
			if plan["prompts"].size() > 2:
				return "%d prompts for %s" % [plan["prompts"].size(), str(answers)]
	return ""


func test_prompt_examples() -> String:
	var drink := "Have a drink first and keep one nearby."
	var eat := "Eat something small before you start."
	var strength := "Aim for strength exercises on two days this week."
	var protein := "Have some protein with your next meal."
	var cases: Array = [
		[{}, [strength, protein]],  # standard: P3, P4
		[{"dose_up": "yes"}, [drink, strength]],  # easier: P1, P3
		[{"eaten": "no"}, [eat, strength]],  # easier: P2, P3
		[{"eaten": "no", "drunk": "little"}, [drink, eat]],  # light: P1, P2
		[{"dizzy": "little"}, [protein]],  # light with nothing else: P4 only
		[{"energy": "wiped"}, []],  # rest, nothing to say
		[{"nausea": "bad", "eaten": "no"}, ["Sip water through the day."]],  # rest: P1 reworded, no P2
		[{"warning": "yes", "drunk": "little", "eaten": "no"}, []],  # never with a warning sign
	]
	for c: Array in cases:
		var got: Array = PlannerRules.plan(answers_with(c[0]))["prompts"]
		if got != c[1]:
			return "%s gave %s" % [str(c[0]), str(got)]
	return ""


func test_rounds_and_rest() -> String:
	for answers: Dictionary in sets:
		var plan: Dictionary = PlannerRules.plan(answers)
		var kind: String = plan["kind"]
		var no_session: bool = kind == "rest" or kind == "see_professional"
		if no_session and (not plan["rounds"].is_empty() or plan["rest_seconds"] != 0):
			return "%s has rounds or rest seconds" % kind
		if not no_session and (plan["rounds"].is_empty() or plan["rest_seconds"] <= 0):
			return "%s has no rounds or no rest" % kind
		for one: Dictionary in plan["rounds"]:
			if not ["pads", "free"].has(one["mode"]) or one["seconds"] <= 0 or one["level"] < 0 or one["level"] > 2:
				return "bad round %s" % str(one)
	return ""


func test_rule_tables() -> String:
	var bases: Array = ["Evidence-based", "Cautious default", "Design choice"]
	var ids: Array = []
	for rule: Dictionary in PlannerRules.RULES:
		ids.append(rule["id"])
		if not bases.has(rule["basis"]) or rule["when"] == "" or rule["outcome"] == "":
			return "RULES row %s is incomplete" % rule["id"]
	if ids != RULE_IDS:
		return "RULES ids are %s" % str(ids)
	ids = []
	for rule: Dictionary in PlannerRules.PROMPT_RULES:
		ids.append(rule["id"])
		var basis: String = rule["basis"]
		# Prompt bases may add a note in brackets, such as "Evidence-based (general)".
		if not bases.has(basis.get_slice(" (", 0)) or rule["when"] == "" or rule["outcome"] == "":
			return "PROMPT_RULES row %s is incomplete" % rule["id"]
	return "" if ids == ["P1", "P2", "P3", "P4"] else "PROMPT_RULES ids are %s" % str(ids)


func test_banned_words() -> String:
	var question_7: String = PlannerRules.QUESTIONS[QUESTION_7]["text"]
	var who_for: String = PlannerRules.OPT_IN[OPT_IN_WHO_FOR]
	var allowed := {"dose": [question_7], "inject": [question_7, who_for]}
	var strings: Array[String] = PlannerRules.player_strings()
	if strings.size() < 40:
		return "player_strings only returned %d strings" % strings.size()
	for text: String in strings:
		for word: String in PlannerRules.BANNED_WORDS:
			if text.to_lower().contains(word) and not allowed.get(word, []).has(text):
				return "\"%s\" in: %s" % [word, text]
	# Make sure the scan is looking at the plan texts and not only the questions.
	for needed: String in ["Rest today", "Please do not train today", "Sip water through the day.", "Call 999 in an emergency."]:
		if not strings.has(needed):
			return "player_strings is missing: %s" % needed
	return ""


func test_punctuation() -> String:
	# Built from character codes so this file does not contain the characters it bans.
	var banned: Array = [char(0x2014), char(0x2013), char(0x21)]
	for text: String in PlannerRules.player_strings():
		for mark: String in banned:
			if text.contains(mark):
				return "U+%04X in: %s" % [mark.unicode_at(0), text]
		if text != text.strip_edges() or text == "":
			return "empty or padded string: [%s]" % text
	return ""


func rule_counts() -> Dictionary:
	var counts := {}
	for id: String in RULE_IDS:
		counts[id] = 0
	for answers: Dictionary in sets:
		counts[PlannerRules.plan(answers)["rule"]] += 1
	return counts


## For the report: how the 576 possible check-ins are shared between the rules.
func print_distribution() -> void:
	var counts: Dictionary = rule_counts()
	print("")
	print("Rule  Outcome            Sets  Share")
	for rule: Dictionary in PlannerRules.RULES:
		var id: String = rule["id"]
		var outcome: String = rule["outcome"]
		var count: int = counts[id]
		print("%-5s %-17s %5d  %4.1f%%" % [id, outcome.get_slice(":", 0), count, 100.0 * count / sets.size()])
	print("%-5s %-17s %5d" % ["", "total", sets.size()])
	print("")
