extends Node
## Runs a planned session from the training check-in, and writes the log.
##
## A plan (made by planner_rules.gd) is a list of rounds with a rest between them. Once the
## player accepts it on the plan page, this node steps through
##     get ready -> round 1 -> rest -> round 2 -> ... -> last round -> done
## on timers, so the player can stand back from the laptop and never touch a key.
##
## How it fits with the other files:
##   pages.gd   calls propose() when the plan page is shown, then accept() or decline().
##   main.gd    plays each round: this node calls game.start_round(config) and waits for
##              the round_finished signal. main.gd clears its score at every round start,
##              so the totals for the session are added up here.
##   store.gd   keeps the log. One record per check-in, written again (same "id") after
##              each round, so a session that is cut short still leaves a true record.
##   hud.gd     asks lines(), top_left() and top_right() what to write.
##
## The player can always stop: Esc ends the round cleanly and goes to the done page.
## Closing the window in the middle of a session is logged as "quit" (game_closing).
##
## What "ended_by" can be in the log:
##   finished           every round was played to the end
##   stopped            the player pressed Esc during the session
##   declined           the plan had rounds but the player pressed Esc on the plan page
##   rest               the plan was a rest day, so there was nothing to start
##   see_professional   the plan was the "speak to someone" page, nothing to start
##   quit               the window was closed before the session ended

const Store := preload("res://store.gd")

enum Phase { IDLE, GET_READY, ROUND, REST, DONE }

const GET_READY_SECONDS := 5.0

var phase := Phase.IDLE
var plan := {}
var record := {}  # the log entry for this check-in
var undecided := false  # the plan page is showing and nothing has been chosen yet
var index := 0  # the round being played, or the next one during get ready and rest
var timer := 0.0  # seconds left of get ready or rest
var end_reason := ""  # set when the player or the window asks the session to end early
var tips_shown: Array[String] = []
var mode_before := 0
var level_before := 1
var quit_when_done := false  # test argument --quit-when-done

@onready var game: Node2D = get_parent()
@onready var drill: Node = get_node("../PadDrill")


func _ready() -> void:
	game.round_finished.connect(_on_round_finished)


## True from the moment a plan is accepted until its done page is closed. While it is
## true main.gd sends every key except the punch keys to key_pressed() below.
func active() -> bool:
	return phase != Phase.IDLE


## The plan page is on screen. The record is made now and saved once the player chooses.
func propose(answers: Dictionary, new_plan: Dictionary) -> void:
	plan = new_plan
	var stamp: String = Store.now_stamp()
	record = {
		# The id is the start time plus the milliseconds the game has been running, so two
		# check-ins made in the same second still get different ids in the log.
		"v": 1, "id": "%s-%d" % [stamp, Time.get_ticks_msec()], "started": stamp, "ended": "",
		"answers": answers.duplicate(),
		"plan": {
			"kind": plan["kind"], "rule": plan["rule"], "rounds": plan["rounds"],
			"rest_seconds": plan["rest_seconds"], "prompts": plan["prompts"],
		},
		"accepted": false,
		"rounds": [],
		"rounds_completed": 0, "score": 0,
		# Until the session ends properly, "quit" is the true answer to "how did it end".
		"ended_by": "quit",
	}
	undecided = true


## The player left the plan page without starting: a rest day, a "speak to someone" page,
## or a session they chose not to do. It is still logged, so the history is complete.
func decline() -> void:
	undecided = false
	var kind: String = plan["kind"]
	_close_record(kind if plan["rounds"].is_empty() else "declined")
	if quit_when_done:
		get_tree().quit()


## Enter on the plan page: start the session. A rest day or a "speak to someone" plan has
## no rounds and can never be started. pages.gd already ignores Enter on those pages, and
## this check makes sure of it whoever the caller is.
func accept() -> void:
	if plan.is_empty() or plan["rounds"].is_empty():
		return
	undecided = false
	record["accepted"] = true
	Store.append_session(record)
	mode_before = game.mode
	level_before = drill.level
	index = 0
	end_reason = ""
	tips_shown.clear()
	phase = Phase.GET_READY
	timer = GET_READY_SECONDS
	_note_tip(0)
	game.open_page()


func _process(delta: float) -> void:
	if phase != Phase.GET_READY and phase != Phase.REST:
		return
	timer -= delta
	if timer <= 0.0:
		_start_round()


func _start_round() -> void:
	phase = Phase.ROUND
	game.start_round(plan["rounds"][index])


func _on_round_finished(result: Dictionary) -> void:
	# Ordinary rounds send this signal too. Only rounds this node started count.
	if phase != Phase.ROUND:
		return
	var config: Dictionary = plan["rounds"][index]
	record["rounds"].append({
		"mode": config["mode"], "level": config["level"],
		"seconds_planned": config["seconds"], "seconds_done": result["seconds"],
		"score": result["score"], "completed": result["completed"],
	})
	record["score"] += int(result["score"])
	if result["completed"]:
		record["rounds_completed"] += 1
	index += 1
	# Saved after every round, so the log is right even if the game is closed in a rest.
	Store.append_session(record)
	if end_reason != "":
		_finish(end_reason)
	elif index >= plan["rounds"].size():
		_finish("finished")
	else:
		phase = Phase.REST
		timer = float(plan["rest_seconds"])
		_note_tip(1)
		game.open_page()


func key_pressed(key: int) -> void:
	match key:
		KEY_ESCAPE:
			if phase == Phase.DONE:
				close()
			else:
				stop("stopped")
		KEY_ENTER, KEY_KP_ENTER:
			if phase == Phase.DONE:
				close()
		KEY_SPACE:
			if phase == Phase.REST:
				_start_round()


## Ends the session early. A round in play is ended through main.gd so that its result is
## still counted: the signal comes back to _on_round_finished, which finishes the session.
func stop(reason: String) -> void:
	if phase == Phase.ROUND:
		end_reason = reason
		game.stop_round()
	elif phase == Phase.GET_READY or phase == Phase.REST:
		_finish(reason)


func _finish(ended_by: String) -> void:
	phase = Phase.DONE
	_close_record(ended_by)
	game.open_page()
	if quit_when_done:
		get_tree().quit()


## Closes the done page and puts the game back in the mode and pad level it had before
## the session, on that mode's ordinary ready screen.
func close() -> void:
	phase = Phase.IDLE
	game.return_to(mode_before, level_before)


## The window is being closed. Whatever was going on is logged as "quit".
func game_closing() -> void:
	if undecided:
		undecided = false
		_close_record("quit")
	elif phase != Phase.IDLE and phase != Phase.DONE:
		stop("quit")


func _close_record(ended_by: String) -> void:
	record["ended"] = Store.now_stamp()
	record["ended_by"] = ended_by
	Store.append_session(record)
	print("SESSION RESULT: kind=%s rule=%s rounds=%d/%d score=%d ended_by=%s" % [
		plan["kind"], plan["rule"], record["rounds_completed"], plan["rounds"].size(),
		record["score"], ended_by])


func _note_tip(number: int) -> void:
	var tip := _tip(number)
	if tip != "" and not tips_shown.has(tip):
		tips_shown.append(tip)


func _tip(number: int) -> String:
	var prompts: Array = plan["prompts"]
	return prompts[number] if number < prompts.size() else ""


## The protein tip, if the plan had it and no earlier page has shown it. The second tip
## is normally shown in the first rest, so a session that is stopped before its first rest
## would otherwise never show it. The other tips are about before or during the session
## and would make no sense on the done page.
func _late_tip() -> String:
	for tip: String in plan["prompts"]:
		if tip.to_lower().contains("protein") and not tips_shown.has(tip):
			return tip
	return ""


func _mode_name(number: int) -> String:
	return "Pads" if plan["rounds"][number]["mode"] == "pads" else "Free bag"


func _minutes(seconds: float) -> String:
	var whole := ceili(maxf(seconds, 0.0))
	return "%d:%02d" % [whole / 60, whole % 60]


## Left of the top line, after the word "Session".
func top_left() -> Array:
	var total: int = plan["rounds"].size()
	if phase == Phase.DONE:
		return ["Complete" if record["ended_by"] == "finished" else "Stopped"]
	return ["Round %d of %d" % [index + 1, total], _mode_name(index)]


## Right of the top line. Empty during a round, when the HUD shows the round's own time
## and score there.
func top_right() -> String:
	match phase:
		Phase.GET_READY:
			return "Starts in %s" % _minutes(timer)
		Phase.REST:
			return "Rest %s" % _minutes(timer)
		Phase.DONE:
			return "Score %d" % record["score"]
	return ""


## The page hud.gd writes in the right half between rounds. Same [style, text] pairs as
## pages.gd, plus "big" for the one large line.
func lines() -> Array:
	var total: int = plan["rounds"].size()
	var out: Array = []
	match phase:
		Phase.GET_READY:
			out.append(["muted", "Get ready"])
			out.append(["big", "Round 1 of %d" % total])
			out.append(["heading", "Starts in %d" % ceili(maxf(timer, 0.0))])
			_add_tip(out, _tip(0))
			out.append(["gap", ""])
			out.append(["muted", "Esc  stop the session"])
		Phase.REST:
			var last: Dictionary = record["rounds"][-1]
			out.append(["muted", "Rest"])
			out.append(["big", _minutes(timer)])
			out.append(["heading", "Round %d score %d" % [index, last["score"]]])
			out.append(["heading", "Next: round %d of %d" % [index + 1, total]])
			_add_tip(out, _tip(1))
			out.append(["gap", ""])
			out.append(["muted", "Space  skip the rest      Esc  stop the session"])
		Phase.DONE:
			out.append(["muted", "Session complete" if record["ended_by"] == "finished" else "Session stopped"])
			out.append(["big", "Score %d" % record["score"]])
			out.append(["heading", "Rounds %d of %d completed" % [record["rounds_completed"], total]])
			_add_tip(out, _late_tip())
			out.append(["gap", ""])
			out.append(["muted", "Enter  close"])
	return out


func _add_tip(out: Array, tip: String) -> void:
	if tip != "":
		out.append(["gap", ""])
		out.append(["muted", "Tip: " + tip])
