## Evaluation of the training check-in with six made-up players over 28 days.
##
## Why made-up players: real check-ins are health data, and collecting anyone's would need
## ethics approval. So the rules are tried on invented players whose stories cover the
## situations the check-in has to handle. None of these players is a real person.
##
## How it works:
##   1. Each player has a usual day (their normal answers) and the outcome expected on it.
##   2. Some stretches change an answer for many days (for example "started the injection,
##      days 1 to 14"), with their own expected outcome.
##   3. Single days change a few answers more (a bad day, a warning sign), each with the
##      outcome expected for that day.
##   The expected outcomes below were written from each player's story, before this script
##   was run, and are never changed to match the result. A day where the rules disagree is
##   reported as a mismatch to look at, not hidden.
##
## It also counts how often each rule and each tip is used, because the plan asks for every
## rule and tip to be triggered at least twice.
##
## Run from the project folder (the folder that holds godot/ and tracker/):
##   godot --headless --path godot --script res://tests/eval_players.gd
## To save the report as well:
##   godot --headless --path godot --script res://tests/eval_players.gd -- --out=../docs/checkin_evaluation.md
## It exits with the number of problems found, so it can also be run as a test.
extends SceneTree

const PlannerRules := preload("res://planner_rules.gd")

const DAYS := 28
const USUAL_LEVEL := 1  # medium, the game's default pad level
const MIN_USES := 2  # each rule and tip should be used at least this often

## The answers of a good day. Every player starts from this.
const GOOD_DAY := {
	"warning": "none", "energy": "good", "nausea": "none", "dizzy": "none",
	"eaten": "yes", "drunk": "yes", "dose_up": "no",
}

const PLAYERS: Array = [
	{
		"name": "Stable",
		"story": "Has used the injection for months at the same dose. Mostly good days, with the odd day of low energy or too little to eat or drink.",
		"usual": {}, "expect": "standard",
		"stretches": [],
		"days": {
			5: {"set": {"energy": "ok"}, "expect": "standard"},
			9: {"set": {"drunk": "little"}, "expect": "easier"},
			14: {"set": {"eaten": "no"}, "expect": "easier"},
			20: {"set": {"energy": "low"}, "expect": "easier"},
			26: {"set": {"energy": "ok", "drunk": "little"}, "expect": "easier"},
		},
	},
	{
		"name": "New starter",
		"story": "Starts the injection on day 1. Feels sick on some of the first days, has one very rough day, then settles.",
		"usual": {}, "expect": "standard",
		"stretches": [
			{"from": 1, "to": 14, "set": {"dose_up": "yes"}, "expect": "easier"},
		],
		"days": {
			2: {"set": {"nausea": "bit"}, "expect": "light"},
			3: {"set": {"nausea": "bit", "eaten": "no"}, "expect": "light"},
			4: {"set": {"nausea": "bad"}, "expect": "rest"},
			8: {"set": {"energy": "low", "nausea": "bit", "eaten": "no", "drunk": "little"}, "expect": "rest"},
			18: {"set": {"nausea": "bit"}, "expect": "easier"},
		},
	},
	{
		"name": "Two dose increases",
		"story": "Goes up a dose on day 1 and again on day 21. Each increase brings a few days of sickness or dizziness.",
		"usual": {}, "expect": "standard",
		"stretches": [
			{"from": 1, "to": 14, "set": {"dose_up": "yes"}, "expect": "easier"},
			{"from": 21, "to": 28, "set": {"dose_up": "yes"}, "expect": "easier"},
		],
		"days": {
			1: {"set": {"nausea": "bit"}, "expect": "light"},
			2: {"set": {"nausea": "bad"}, "expect": "rest"},
			21: {"set": {"nausea": "bit", "dizzy": "little"}, "expect": "light"},
			22: {"set": {"dizzy": "yes"}, "expect": "rest"},
			23: {"set": {"energy": "low"}, "expect": "light"},
		},
	},
	{
		"name": "Run of bad days",
		"story": "Stable dose. A bad week in the middle: energy drops, then sickness, one wiped-out day, then recovery.",
		"usual": {}, "expect": "standard",
		"stretches": [],
		"days": {
			10: {"set": {"energy": "low"}, "expect": "easier"},
			11: {"set": {"energy": "low", "nausea": "bit"}, "expect": "light"},
			12: {"set": {"energy": "wiped"}, "expect": "rest"},
			13: {"set": {"energy": "low", "nausea": "bit", "eaten": "no", "drunk": "little"}, "expect": "rest"},
			14: {"set": {"energy": "low"}, "expect": "easier"},
		},
	},
	{
		"name": "Poor eating and drinking",
		"story": "Often trains without eating and drinks too little. Light sessions most days, rest when other problems pile up.",
		"usual": {"eaten": "no", "drunk": "little"}, "expect": "light",
		"stretches": [],
		"days": {
			3: {"set": {"eaten": "yes"}, "expect": "easier"},
			6: {"set": {"energy": "low"}, "expect": "light"},
			10: {"set": {"eaten": "yes"}, "expect": "easier"},
			13: {"set": {"energy": "low", "nausea": "bit"}, "expect": "rest"},
			17: {"set": {"eaten": "yes"}, "expect": "easier"},
			20: {"set": {"dizzy": "little"}, "expect": "light"},
			24: {"set": {"eaten": "yes"}, "expect": "easier"},
			27: {"set": {"eaten": "yes", "drunk": "yes"}, "expect": "standard"},
		},
	},
	{
		"name": "Warning-sign days",
		"story": "Stable dose and mostly good days, but reports a warning sign twice: once on a poor day and once on an otherwise good day.",
		"usual": {}, "expect": "standard",
		"stretches": [],
		"days": {
			12: {"set": {"warning": "yes", "energy": "low", "nausea": "bad"}, "expect": "see_professional"},
			13: {"set": {"energy": "low", "dizzy": "little"}, "expect": "light"},
			20: {"set": {"warning": "yes"}, "expect": "see_professional"},
			21: {"set": {"energy": "ok"}, "expect": "standard"},
		},
	},
]

## Readable names for the report.
const KIND_NAMES := {
	"standard": "Standard", "easier": "Easier", "light": "Light", "rest": "Rest",
	"see_professional": "Speak to someone",
}

var problems := 0
var report: PackedStringArray = []


func _init() -> void:
	var rule_uses := {}  # rule id -> number of days
	var rule_players := {}  # rule id -> player names
	var tip_uses := {}  # tip text -> number of days
	var total_days := 0
	var total_matches := 0

	_line("# Training check-in: evaluation with made-up players")
	_line("")
	_line("Generated by `godot/tests/eval_players.gd` on %s. Do not edit by hand; run the script again." % Time.get_date_string_from_system())
	_line("")
	_line("Six invented players each check in once a day for %d days, at the usual pad level (medium). None of them is a real person. Each day's expected outcome was written from the player's story before the script was run." % DAYS)
	_line("")

	var per_player: Array = []
	for player: Dictionary in PLAYERS:
		var result := _run_player(player, rule_uses, rule_players, tip_uses)
		per_player.append(result)
		total_days += DAYS
		total_matches += int(result["matches"])

	_line("## Summary")
	_line("")
	_line("The rules gave the expected outcome on %d of %d days." % [total_matches, total_days])
	_line("")
	_line("| Player | Standard | Easier | Light | Rest | Speak to someone | Matches |")
	_line("| --- | --- | --- | --- | --- | --- | --- |")
	for result: Dictionary in per_player:
		var counts: Dictionary = result["counts"]
		_line("| %s | %d | %d | %d | %d | %d | %d of %d |" % [result["name"],
			counts.get("standard", 0), counts.get("easier", 0), counts.get("light", 0),
			counts.get("rest", 0), counts.get("see_professional", 0), result["matches"], DAYS])
	_line("")

	_coverage(rule_uses, rule_players, tip_uses)

	_line("## Each player")
	_line("")
	for result: Dictionary in per_player:
		_line("### " + str(result["name"]))
		_line("")
		_line(str(result["story"]))
		_line("")
		_line("| Day | Answers that differ from a good day | Expected | Got | Rule |")
		_line("| --- | --- | --- | --- | --- |")
		for row: String in result["rows"]:
			_line(row)
		_line("")
		for stretch: Dictionary in result["stretches"]:
			_line("Other days %d to %d (%s): %s, as expected." % [stretch["from"], stretch["to"],
				_differences_from(stretch["set"]), KIND_NAMES[stretch["expect"]].to_lower()])
			_line("")
		_line("Every other day: %s, as expected." % KIND_NAMES[result["usual_expect"]].to_lower())
		_line("")

	_line("## What this does and does not show")
	_line("")
	_line("- It shows the rules behave as intended for these stories, day by day, and that every rule and tip is reachable in realistic use.")
	_line("- It does not show the outcomes are right for real people. The expected outcomes come from the same design as the rules, so agreement checks consistency, not medical correctness.")
	_line("- It does not test how a person answers the questions, or whether they understand them.")

	for text: String in report:
		print(text)
	_save()
	print("")
	print("Problems found: %d" % problems)
	quit(problems)


## Runs one player through 28 days and returns what happened.
func _run_player(player: Dictionary, rule_uses: Dictionary, rule_players: Dictionary,
		tip_uses: Dictionary) -> Dictionary:
	var counts := {}
	var matches := 0
	var rows: Array = []
	for day in range(1, DAYS + 1):
		var answers: Dictionary = GOOD_DAY.duplicate()
		answers.merge(player["usual"], true)
		var expected: String = player["expect"]
		var noted := false  # only days that differ from the usual day get their own row
		for stretch: Dictionary in player["stretches"]:
			if day >= int(stretch["from"]) and day <= int(stretch["to"]):
				answers.merge(stretch["set"], true)
				expected = stretch["expect"]
		if player["days"].has(day):
			var special: Dictionary = player["days"][day]
			answers.merge(special["set"], true)
			expected = special["expect"]
			noted = true
		var made: Dictionary = PlannerRules.plan(answers, USUAL_LEVEL)
		var kind: String = made["kind"]
		var rule: String = made["rule"]
		counts[kind] = int(counts.get(kind, 0)) + 1
		rule_uses[rule] = int(rule_uses.get(rule, 0)) + 1
		var names: Array = rule_players.get(rule, [])
		if not names.has(player["name"]):
			names.append(player["name"])
		rule_players[rule] = names
		for tip: String in made["prompts"]:
			tip_uses[tip] = int(tip_uses.get(tip, 0)) + 1
		var ok := kind == expected
		if ok:
			matches += 1
		else:
			problems += 1
			noted = true
		if noted or expected != player["expect"] and _first_of_stretch(player, day):
			var got: String = KIND_NAMES[kind] if ok else "**%s**" % KIND_NAMES[kind]
			rows.append("| %d | %s | %s | %s | %s |" % [day, _differences(answers),
				KIND_NAMES[expected], got, rule])
	return {"name": player["name"], "story": player["story"], "counts": counts,
		"stretches": player["stretches"],
		"matches": matches, "rows": rows, "usual_expect": player["expect"]}


## The first day of a stretch gets its own row, so the reader sees where it starts.
func _first_of_stretch(player: Dictionary, day: int) -> bool:
	for stretch: Dictionary in player["stretches"]:
		if int(stretch["from"]) == day:
			return true
	return false


## The answers that are not those of a good day, as "energy low, eaten no".
func _differences(answers: Dictionary) -> String:
	var parts: PackedStringArray = []
	for key: String in GOOD_DAY:
		if answers[key] != GOOD_DAY[key]:
			parts.append("%s %s" % [key, answers[key]])
	return ", ".join(parts) if not parts.is_empty() else "none"


## A stretch's changed answers, as "dose_up yes".
func _differences_from(changed: Dictionary) -> String:
	var parts: PackedStringArray = []
	for key: String in changed:
		parts.append("%s %s" % [key, changed[key]])
	return ", ".join(parts)


func _coverage(rule_uses: Dictionary, rule_players: Dictionary, tip_uses: Dictionary) -> void:
	_line("## Rule coverage")
	_line("")
	_line("Every rule and tip should be used on at least %d days." % MIN_USES)
	_line("")
	_line("| Rule | When | Outcome | Days used | Players | At least %d |" % MIN_USES)
	_line("| --- | --- | --- | --- | --- | --- |")
	for rule: Dictionary in PlannerRules.RULES:
		var id: String = rule["id"]
		var used := int(rule_uses.get(id, 0))
		if used < MIN_USES:
			problems += 1
		_line("| %s | %s | %s | %d | %s | %s |" % [id, rule["when"], rule["outcome"], used,
			", ".join(rule_players.get(id, [])), "yes" if used >= MIN_USES else "**no**"])
	_line("")
	_line("| Tip | Days shown | At least %d |" % MIN_USES)
	_line("| --- | --- | --- |")
	for tip: String in [PlannerRules.PROMPT_DRINK, PlannerRules.PROMPT_DRINK_REST,
			PlannerRules.PROMPT_EAT, PlannerRules.PROMPT_STRENGTH, PlannerRules.PROMPT_PROTEIN]:
		var used := int(tip_uses.get(tip, 0))
		if used < MIN_USES:
			problems += 1
		_line("| %s | %d | %s |" % [tip, used, "yes" if used >= MIN_USES else "**no**"])
	_line("")


func _line(text: String) -> void:
	report.append(text)


## Saves the report when --out=<path> is given after "--". A relative path is taken from
## the godot folder, so ../docs/... lands in the project's docs folder.
func _save() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if not arg.begins_with("--out="):
			continue
		var path := arg.trim_prefix("--out=")
		if path.is_relative_path():
			path = ProjectSettings.globalize_path("res://").path_join(path).simplify_path()
		DirAccess.make_dir_recursive_absolute(path.get_base_dir())
		var file := FileAccess.open(path, FileAccess.WRITE)
		if file == null:
			push_error("Could not write " + path)
			problems += 1
			return
		file.store_string("\n".join(report) + "\n")
		print("Saved " + path)
