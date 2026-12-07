extends RefCounted
## The rules behind the "Training check-in".
##
## WHAT IT IS
## An opt-in check-in for players who use a weight-loss or diabetes injection (the GLP-1
## medicines, such as semaglutide or tirzepatide). Before a session the player answers
## seven quick questions about how they feel today. The rule table below turns the answers
## into a suggested session, a rest day, or a message to speak to a pharmacist or GP.
## It is a lifestyle aid inside a game. It is not medical advice and it must never look
## like a medical product.
##
## WHY IT ASKS HOW YOU FEEL AND NOT WHEN YOU INJECT
## The check-in is led by how the player feels today, not by a dosing calendar. No published
## evidence was found for day-by-day patterns after an injection (for example "day 2 is the
## worst day"), so a calendar would be invented. Side effects are known to be more common
## when someone starts or goes up a dose, which is why question 7 exists, and that answer
## only ever makes the session easier.
##
## WHAT IS EVIDENCE AND WHAT IS NOT
## Every rule has a "basis" in RULES and PROMPT_RULES so the report can be honest about it:
##   Evidence-based     a published source says this (listed below).
##   Cautious default   no source gives a number, so the rule errs towards doing less.
##   Design choice      picked to fit the game, with no health claim behind it.
## The round counts, round lengths and rest lengths are cautious defaults and design
## choices. They have no published basis. Only the direction (feel worse, do less) is
## supported.
##
## SOURCES FOR THE EVIDENCE-BASED RULES
##   MHRA, "GLP-1 medicines for weight loss and diabetes: what you need to know"
##     (the warning signs in question 1, and drinking enough).
##   The Wegovy and Mounjaro product information
##     (common side effects, and that they are more likely when starting or going up).
##   NHS pages on dehydration and on low blood sugar
##     (the "shaky, sweaty and confused" warning sign, and the drink prompt).
##   UK Chief Medical Officers' physical activity guidelines
##     (strength exercises on two days a week).
##   The 2025 joint advisory on nutritional priorities with GLP-1 therapy
##     (protein, to help keep muscle while losing weight).
##
## WORDING RULES FOR EVERY STRING THE PLAYER CAN SEE
## UK medical device guidance says software with a medical purpose is a medical device, and
## a disclaimer does not undo that. What counts is what the software says and does. So:
##   never mention dose amounts, injection day, timing or missed doses
##   never name a condition or say what is wrong
##   never use the words in BANNED_WORDS (question 7 and one opt-in line are the only
##     exceptions, and the tests name them)
##   say "suggested" and "today's session"
##   for warning signs only signpost: pharmacist, GP, NHS 111, 999
##   plain British English, short sentences, sentence case, no exclamation marks
## tests/test_planner.gd scans every player-facing string for these.
##
## This file is pure: only constants and static functions. It uses no nodes, no autoloads
## and no files, so every rule can be tested without starting the game.

## The seven questions, in the order they are asked. Options are listed best first, so a
## later option is always the worse answer. severity() relies on that order.
const QUESTIONS: Array = [
	{
		"key": "warning",
		"text": "Do you have any of these today?",
		"detail": [
			"Severe tummy pain that will not go away",
			"Being sick so much you cannot keep drinks down",
			"Fainting, or dizziness that does not ease",
			"A sudden change in your eyesight",
			"Feeling shaky, sweaty and confused",
		],
		"options": [
			{"value": "none", "label": "None of these"},
			{"value": "yes", "label": "Yes, one or more"},
		],
	},
	{
		"key": "energy",
		"text": "How is your energy?",
		"detail": [],
		"options": [
			{"value": "good", "label": "Good"},
			{"value": "ok", "label": "OK"},
			{"value": "low", "label": "Low"},
			{"value": "wiped", "label": "Wiped out"},
		],
	},
	{
		"key": "nausea",
		"text": "Do you feel sick?",
		"detail": [],
		"options": [
			{"value": "none", "label": "No"},
			{"value": "bit", "label": "A bit"},
			{"value": "bad", "label": "Yes, or I have been sick today"},
		],
	},
	{
		"key": "dizzy",
		"text": "Do you feel dizzy or light-headed?",
		"detail": [],
		"options": [
			{"value": "none", "label": "No"},
			{"value": "little", "label": "A little"},
			{"value": "yes", "label": "Yes"},
		],
	},
	{
		"key": "eaten",
		"text": "Have you eaten in the last 4 hours?",
		"detail": [],
		"options": [
			{"value": "yes", "label": "Yes"},
			{"value": "no", "label": "No"},
		],
	},
	{
		"key": "drunk",
		"text": "Have you had plenty to drink today?",
		"detail": [],
		"options": [
			{"value": "yes", "label": "Yes"},
			{"value": "little", "label": "Not much"},
		],
	},
	{
		# The one place the word "dose" is allowed. It is a yes or no question, it never
		# asks how much or when, and a "yes" can only make the session easier.
		"key": "dose_up",
		"text": "Did you start your injection, or go up a dose, in the last 2 weeks?",
		"detail": [],
		"options": [
			{"value": "no", "label": "No"},
			{"value": "yes", "label": "Yes"},
		],
	},
]

## Lines shown on the opt-in page. The first line is the heading.
const OPT_IN: Array = [
	"Training check-in (optional)",
	"If you use a weight-loss or diabetes injection such as semaglutide or tirzepatide, you can turn on a short check-in before each session.",
	"You tell the game how you feel today. It suggests a shorter or easier session if you need one.",
	"Your answers stay on this computer. Nothing is sent anywhere. You can delete them at any time.",
]

const DISCLAIMER: Array = [
	"This is a game, not a medical product. It does not give medical advice.",
	"It knows nothing about your health beyond the answers you give.",
	"It will never tell you to change, skip or time your medication.",
	"If you take insulin or other diabetes medicines, follow your diabetes team's advice about exercise.",
	"If you feel unwell, stop.",
]

## The rule table as data, for the report. plan() below is the code that applies it, and
## the tests check the two agree. The first rule that matches wins.
const RULES: Array = [
	{"id": "R1", "when": "Any warning sign", "outcome": "see_professional: no session, signpost to pharmacist, GP, NHS 111 or 999", "basis": "Evidence-based"},
	{"id": "R2", "when": "Has been sick or feels very sick, or is dizzy, or is wiped out", "outcome": "rest: no session today", "basis": "Cautious default"},
	{"id": "R3", "when": "Four or more caution flags", "outcome": "rest: no session today", "basis": "Cautious default"},
	{"id": "R4", "when": "Two or three caution flags, or a little dizzy", "outcome": "light: 3 rounds of 30 seconds on the heavy bag, 60 seconds rest", "basis": "Design choice"},
	{"id": "R5", "when": "Exactly one caution flag", "outcome": "easier: 4 rounds of 60 seconds on the pads, one level easier, 45 seconds rest", "basis": "Cautious default"},
	{"id": "R6", "when": "No caution flags", "outcome": "standard: 6 rounds of 60 seconds on the pads at the usual level, 30 seconds rest", "basis": "Design choice"},
]

## The tips under the plan. At most two are shown, taken in this order.
const PROMPT_RULES: Array = [
	{"id": "P1", "when": "Not had much to drink, or feels sick, or started or went up in the last 2 weeks (never with a warning sign)", "outcome": "Drink prompt. On a rest day it says to sip water through the day", "basis": "Evidence-based"},
	{"id": "P2", "when": "Not eaten in the last 4 hours, and there is a session", "outcome": "Eat something small first", "basis": "Cautious default"},
	{"id": "P3", "when": "Standard or easier session", "outcome": "Strength exercises on two days this week", "basis": "Evidence-based (general)"},
	{"id": "P4", "when": "Any session with rounds", "outcome": "Protein with the next meal", "basis": "Evidence-based (consensus)"},
]

## Word fragments that must not appear in anything the player reads. They are fragments so
## that "diagnos" catches both "diagnose" and "diagnosis". The two exceptions (question 7,
## and the opt-in line that says "injection") are written in the test, not here, so this
## list stays a plain ban.
const BANNED_WORDS: Array = [
	"dose", "inject", "treat", "diagnos", "safe", "monitor", "prevent", "cure", "prescri",
]

## Easiest plan first. hardness() returns the position in this list.
const KIND_ORDER: Array = ["see_professional", "rest", "light", "easier", "standard"]

const MAX_PROMPTS := 2
const TOP_LEVEL := 2  # pad_drill.gd has levels 0 easy, 1 medium, 2 hard

const PROMPT_DRINK := "Have a drink first and keep one nearby."
const PROMPT_DRINK_REST := "Sip water through the day."
const PROMPT_EAT := "Eat something small before you start."
const PROMPT_STRENGTH := "Aim for strength exercises on two days this week."
const PROMPT_PROTEIN := "Have some protein with your next meal."


## True only if every question has an answer and the answer is one of its options.
static func validate(answers: Dictionary) -> bool:
	for question: Dictionary in QUESTIONS:
		var key: String = question["key"]
		if not answers.has(key):
			return false
		if not _option_values(question).has(answers[key]):
			return false
	return true


## The mild problems. One on its own makes the session easier, several together make it
## light or a rest day. The serious answers (warning yes, nausea bad, dizzy yes, energy
## wiped) are not flags because they are handled by R1 and R2 before flags are counted.
static func caution_flags(answers: Dictionary) -> Array[String]:
	var flags: Array[String] = []
	if answers.get("energy") == "low":
		flags.append("low_energy")
	if answers.get("nausea") == "bit":
		flags.append("nausea")
	if answers.get("dizzy") == "little":
		flags.append("dizzy")
	if answers.get("eaten") == "no":
		flags.append("not_eaten")
	if answers.get("drunk") == "little":
		flags.append("not_drunk")
	if answers.get("dose_up") == "yes":
		flags.append("dose_up")
	return flags


## Turns one set of answers into a plan. usual_level is the pad level the player normally
## trains at (drill.level). Answers that fail validate() give an empty Dictionary, so the
## caller cannot build a session out of half-filled answers.
static func plan(answers: Dictionary, usual_level: int = 1) -> Dictionary:
	if not validate(answers):
		return {}
	var flags: Array[String] = caution_flags(answers)
	var rule: String = _match_rule(answers, flags)
	var result: Dictionary = _session_for(rule, clampi(usual_level, 0, TOP_LEVEL))
	var kind: String = result["kind"]
	result["rule"] = rule
	result["flags"] = flags
	result["prompts"] = _prompts(answers, kind)
	return result


## Every valid combination of answers: 2 x 4 x 3 x 3 x 2 x 2 x 2 = 576. The table is small
## enough that the tests can check every row instead of sampling.
static func all_answer_sets() -> Array:
	var sets: Array = [{}]
	for question: Dictionary in QUESTIONS:
		var key: String = question["key"]
		var longer: Array = []
		for partial: Dictionary in sets:
			for value: String in _option_values(question):
				var copy: Dictionary = partial.duplicate()
				copy[key] = value
				longer.append(copy)
		sets = longer
	return sets


## How bad a set of answers is: each answer scores its position in its option list
## (0 is the best answer), added up. Invalid answers give -1.
static func severity(answers: Dictionary) -> int:
	if not validate(answers):
		return -1
	var total := 0
	for question: Dictionary in QUESTIONS:
		total += _option_values(question).find(answers[question["key"]])
	return total


## How demanding a plan is: see_professional 0, rest 1, light 2, easier 3, standard 4.
## An empty or unknown plan gives -1.
static func hardness(plan: Dictionary) -> int:
	return KIND_ORDER.find(plan.get("kind", ""))


## Every string this file can put in front of the player, for the wording test. The plan
## texts are collected by running plan() on every answer set at every level, so a new line
## cannot be added without the test seeing it.
static func player_strings() -> Array[String]:
	var found: Array[String] = []
	for question: Dictionary in QUESTIONS:
		_add_unique(found, [question["text"]])
		_add_unique(found, question["detail"])
		for option: Dictionary in question["options"]:
			_add_unique(found, [option["label"]])
	_add_unique(found, OPT_IN)
	_add_unique(found, DISCLAIMER)
	for answers: Dictionary in all_answer_sets():
		for level: int in range(TOP_LEVEL + 1):
			var made: Dictionary = plan(answers, level)
			_add_unique(found, [made["title"]])
			_add_unique(found, made["lines"])
			_add_unique(found, made["prompts"])
	return found


# The rule table as code. The order of the checks is the order of RULES: first match wins.
static func _match_rule(answers: Dictionary, flags: Array[String]) -> String:
	if answers["warning"] == "yes":
		return "R1"
	if answers["nausea"] == "bad" or answers["dizzy"] == "yes" or answers["energy"] == "wiped":
		return "R2"
	if flags.size() >= 4:
		return "R3"
	# A little dizzy goes straight to the light session even on its own, because pad work
	# asks you to slip shots and that is a poor idea with a light head.
	if flags.size() >= 2 or flags.has("dizzy"):
		return "R4"
	if flags.size() == 1:
		return "R5"
	return "R6"


# The session for each rule. usual is already clamped to 0..TOP_LEVEL.
static func _session_for(rule: String, usual: int) -> Dictionary:
	match rule:
		"R1":
			return _no_session("see_professional", "Please do not train today", [
				"This is outside what a game should advise.",
				"Speak to your pharmacist or GP, or call NHS 111.",
				"Call 999 in an emergency.",
			])
		"R2", "R3":
			return _no_session("rest", "Rest today", ["Skip today and rest.", "Check in again tomorrow."])
		"R4":
			return _session("light", "Today's session, kept light", [
				"Heavy bag at your own pace. 3 rounds of 30 seconds, with 60 seconds rest.",
				"Stop if you feel worse.",
			], _rounds(3, "free", 30, 0), 60)
		"R5":
			# Easy cannot go any lower, so the line must not promise "one level easier".
			var wording: String = "one level easier" if usual > 0 else "at the easiest level"
			return _session("easier", "Today's session, a bit easier", [
				"Pad work. 4 rounds of 60 seconds, %s, with 45 seconds rest." % wording,
			], _rounds(4, "pads", 60, maxi(usual - 1, 0)), 45)
	return _session("standard", "Today's session", [
		"Pad work. 6 rounds of 60 seconds at your usual level, with 30 seconds rest.",
	], _rounds(6, "pads", 60, usual), 30)


static func _session(kind: String, title: String, lines: Array, rounds: Array, rest_seconds: int) -> Dictionary:
	var typed_lines: Array[String] = []
	typed_lines.assign(lines)
	return {"kind": kind, "title": title, "lines": typed_lines, "rounds": rounds, "rest_seconds": rest_seconds}


static func _no_session(kind: String, title: String, lines: Array) -> Dictionary:
	return _session(kind, title, lines, [], 0)


static func _rounds(count: int, mode: String, seconds: int, level: int) -> Array:
	var rounds: Array = []
	for i: int in range(count):
		rounds.append({"mode": mode, "seconds": seconds, "level": level})
	return rounds


# Up to MAX_PROMPTS tips, in the priority order of PROMPT_RULES.
static func _prompts(answers: Dictionary, kind: String) -> Array[String]:
	var prompts: Array[String] = []
	# With a warning sign the only message is to speak to someone. A tip next to it would
	# read as advice about the warning sign.
	if kind == "see_professional":
		return prompts
	var has_rounds: bool = kind != "rest"
	if answers["drunk"] == "little" or answers["nausea"] != "none" or answers["dose_up"] == "yes":
		prompts.append(PROMPT_DRINK if has_rounds else PROMPT_DRINK_REST)
	if answers["eaten"] == "no" and has_rounds:
		prompts.append(PROMPT_EAT)
	if kind == "standard" or kind == "easier":
		prompts.append(PROMPT_STRENGTH)
	if has_rounds:
		prompts.append(PROMPT_PROTEIN)
	if prompts.size() > MAX_PROMPTS:
		prompts.resize(MAX_PROMPTS)
	return prompts


static func _option_values(question: Dictionary) -> Array:
	var values: Array = []
	for option: Dictionary in question["options"]:
		values.append(option["value"])
	return values


static func _add_unique(found: Array[String], strings: Array) -> void:
	for text: String in strings:
		if not found.has(text):
			found.append(text)
