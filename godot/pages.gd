extends Node
## The pages of the training check-in: which page is open, what it says and what each key
## does on it. This node draws nothing and keeps no clock.
##
## How it fits with the other files:
##   planner_rules.gd  holds every question, the opt-in text, the disclaimer and the rules
##                     that turn seven answers into a plan. This file only shows them.
##   store.gd          saves whether the check-in is turned on, and deletes the history.
##   main.gd           sends key presses here while a page is open (key_pressed), and hides
##                     the bag or the coach so the right half is free for the text.
##   hud.gd            asks lines() what to write and draws it, wrapped, in the right half.
##   session.gd        is told the plan (propose), and then whether the player accepted it
##                     (accept) or not (decline). It writes the log and runs the rounds.
##
## The order of pages: opt-in (first time only) -> home -> seven questions -> plan.
## From home the player can also open their history: a list of past check-ins read from
## the log, newest first.
## Turning the check-in on or off is saved at once (settings.json). Answers are not saved
## while the questions are being asked: Esc on a question throws them away. They are
## written to the log by session.gd when the player leaves the plan page.
##
## A page is a list of [style, text] pairs. The styles are drawn by hud.gd:
##   "heading"      medium, white          "text"   small, white
##   "row"          medium, grey           "muted"  small, grey
##   "row_current"  medium, white, underlined       "gap"  an empty space

const PlannerRules := preload("res://planner_rules.gd")
const Store := preload("res://store.gd")

enum Page { OPT_IN, HOME, QUESTION, PLAN, HISTORY }

const HOME_ROWS := ["Start check-in", "My history", "Delete my history", "Turn check-in off"]
const HISTORY_SHOWN := 8  # past check-ins on the history page; more would not fit the half
## How each kind of plan reads in the history list.
const KIND_NAMES := {
	"standard": "Standard session",
	"easier": "Easier session",
	"light": "Light session",
	"rest": "Rest day",
	"see_professional": "No session, speak to a pharmacist or GP",
}
const MONTHS := ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
const KEY_GAP := "      "  # between two key hints on one line

var showing := false
var page := Page.OPT_IN
var row := 0  # the row or option that is underlined, -1 for none
var question := 0
var answers := {}
var plan := {}
var settings := {}
var confirming_delete := false
var note := ""  # one line under the home rows, for example "History deleted"
var preview := false  # opened with --page for a screenshot: the plan page does nothing
var history: Array = []  # past check-ins, newest first, read when the history page opens

@onready var game: Node2D = get_parent()
@onready var drill: Node = get_node("../PadDrill")
@onready var session: Node = get_node("../Session")


## The C key. Shows the opt-in page until the player has turned the check-in on.
func open_checkin() -> void:
	# Read from disk every time, so the page is right even if the file was changed by hand.
	settings = Store.load_settings()
	preview = false
	if settings["planner"]["opted_in"]:
		_go_home()
	else:
		page = Page.OPT_IN
	_show()


func close() -> void:
	showing = false
	game.close_page()


func _show() -> void:
	showing = true
	game.open_page()


func _go_home() -> void:
	page = Page.HOME
	row = 0
	confirming_delete = false
	note = ""


func _ask(number: int) -> void:
	page = Page.QUESTION
	question = number
	# No option is underlined to begin with, so pressing Enter again and again cannot
	# answer for the player. Going back shows the answer that was given.
	var key: String = PlannerRules.QUESTIONS[number]["key"]
	row = _option_values(number).find(answers.get(key, ""))


func _option_values(number: int) -> Array:
	var values: Array = []
	for option: Dictionary in PlannerRules.QUESTIONS[number]["options"]:
		values.append(option["value"])
	return values


func key_pressed(key: int) -> void:
	match page:
		Page.OPT_IN:
			_opt_in_key(key)
		Page.HOME:
			_home_key(key)
		Page.QUESTION:
			_question_key(key)
		Page.PLAN:
			_plan_key(key)
		Page.HISTORY:
			_history_key(key)


func _is_enter(key: int) -> bool:
	return key == KEY_ENTER or key == KEY_KP_ENTER


func _opt_in_key(key: int) -> void:
	if key == KEY_ESCAPE:
		close()
	elif _is_enter(key) and not preview:
		settings["planner"]["opted_in"] = true
		settings["planner"]["notice_date"] = Store.today()
		Store.save_settings(settings)
		_go_home()


func _home_key(key: int) -> void:
	if confirming_delete:
		# Only Enter and Esc do anything until the question is answered.
		if _is_enter(key):
			Store.delete_sessions()
			note = "History deleted"
			confirming_delete = false
		elif key == KEY_ESCAPE:
			confirming_delete = false
		return
	match key:
		KEY_ESCAPE:
			close()
		KEY_UP:
			row = posmod(row - 1, HOME_ROWS.size())
			note = ""
		KEY_DOWN:
			row = posmod(row + 1, HOME_ROWS.size())
			note = ""
		KEY_ENTER, KEY_KP_ENTER:
			if preview:
				return
			if row == 0:
				answers = {}
				_ask(0)
			elif row == 1:
				_open_history()
			elif row == 2:
				note = ""
				confirming_delete = true
			else:
				settings["planner"]["opted_in"] = false
				Store.save_settings(settings)
				close()


func _open_history() -> void:
	# Read the log every time, so the list includes the session that just ended.
	history = Store.load_sessions()
	history.reverse()
	page = Page.HISTORY


## Esc or Backspace go back to the home page, with "My history" still underlined.
func _history_key(key: int) -> void:
	if key == KEY_ESCAPE or key == KEY_BACKSPACE:
		_go_home()
		row = 1


func _question_key(key: int) -> void:
	var count: int = PlannerRules.QUESTIONS[question]["options"].size()
	if key == KEY_ESCAPE:
		answers = {}
		close()
	elif key == KEY_BACKSPACE:
		if question > 0:
			_ask(question - 1)
		elif not preview:
			_go_home()
	elif key == KEY_UP:
		# From "nothing underlined" (-1) Up goes to the last option and Down to the first.
		row = count - 1 if row < 0 else posmod(row - 1, count)
	elif key == KEY_DOWN:
		row = posmod(row + 1, count)
	elif _is_enter(key):
		if row >= 0:
			_answer(row)
	elif key >= KEY_1 and key < KEY_1 + count:
		_answer(key - KEY_1)
	elif key >= KEY_KP_1 and key < KEY_KP_1 + count:
		_answer(key - KEY_KP_1)


func _answer(option: int) -> void:
	if preview:
		return
	var asked: Dictionary = PlannerRules.QUESTIONS[question]
	answers[asked["key"]] = asked["options"][option]["value"]
	if question + 1 < PlannerRules.QUESTIONS.size():
		_ask(question + 1)
		return
	# The last answer: work out the plan and hand it to the session, which keeps the log.
	plan = PlannerRules.plan(answers, drill.level)
	session.propose(answers, plan)
	page = Page.PLAN


func _plan_key(key: int) -> void:
	var has_rounds: bool = not plan["rounds"].is_empty()
	if key == KEY_ESCAPE:
		showing = false
		if not preview:
			session.decline()
		game.close_page()
	elif _is_enter(key) and has_rounds and not preview:
		# Only a plan with rounds can be started. A rest day or a "speak to someone" page
		# has no rounds, so Enter does nothing there.
		showing = false
		session.accept()


## What hud.gd writes in the right half, top to bottom.
func lines() -> Array:
	match page:
		Page.OPT_IN:
			return _opt_in_lines()
		Page.HOME:
			return _home_lines()
		Page.QUESTION:
			return _question_lines()
		Page.HISTORY:
			return _history_lines()
	return _plan_lines()


func _opt_in_lines() -> Array:
	var out: Array = []
	# The opt-in lines are short paragraphs, so each gets a space after it.
	for i in PlannerRules.OPT_IN.size():
		out.append(["heading" if i == 0 else "text", PlannerRules.OPT_IN[i]])
		out.append(["gap", ""])
	for line: String in PlannerRules.DISCLAIMER:
		out.append(["muted", line])
	out.append(["gap", ""])
	out.append(["muted", "Enter  turn the check-in on" + KEY_GAP + "Esc  close"])
	return out


func _home_lines() -> Array:
	var out: Array = [["heading", "Training check-in"], ["gap", ""]]
	for i in HOME_ROWS.size():
		out.append(["row_current" if i == row else "row", HOME_ROWS[i]])
	out.append(["gap", ""])
	if confirming_delete:
		out.append(["text", "Delete all saved check-ins? Enter to delete, Esc to keep"])
	elif note != "":
		out.append(["text", note])
	else:
		out.append(["muted", "Up Down  move" + KEY_GAP + "Enter  choose" + KEY_GAP + "Esc  close"])
	out.append(["gap", ""])
	out.append(["muted", "Your check-ins are kept on this computer only, in " + Store.data_path()])
	out.append(["gap", ""])
	out.append(["muted", PlannerRules.DISCLAIMER[0]])
	return out


func _question_lines() -> Array:
	var asked: Dictionary = PlannerRules.QUESTIONS[question]
	var options: Array = asked["options"]
	var out: Array = [
		["muted", "Question %d of %d" % [question + 1, PlannerRules.QUESTIONS.size()]],
		["heading", asked["text"]],
	]
	if not asked["detail"].is_empty():
		out.append(["gap", ""])
	for detail: String in asked["detail"]:
		out.append(["text", detail])
	out.append(["gap", ""])
	for i in options.size():
		out.append(["row_current" if i == row else "row", "%d  %s" % [i + 1, options[i]["label"]]])
	out.append(["gap", ""])
	var numbers := "1 or 2" if options.size() == 2 else "1 to %d" % options.size()
	out.append(["muted", numbers + "  answer" + KEY_GAP + "Backspace  back" + KEY_GAP + "Esc  cancel"])
	return out


func _plan_lines() -> Array:
	var out: Array = [["muted", "Suggested for today"], ["heading", plan["title"]], ["gap", ""]]
	for line: String in plan["lines"]:
		out.append(["text", line])
	if not plan["prompts"].is_empty():
		out.append(["gap", ""])
	for tip: String in plan["prompts"]:
		out.append(["muted", "Tip: " + tip])
	out.append(["gap", ""])
	if plan["rounds"].is_empty():
		out.append(["muted", "Esc  close"])
	else:
		out.append(["muted", "Enter  start this session" + KEY_GAP + "Esc  play freely instead"])
	return out


func _history_lines() -> Array:
	var out: Array = [["heading", "My history"], ["gap", ""]]
	if history.is_empty():
		out.append(["text", "No check-ins saved yet."])
	for record: Dictionary in history.slice(0, HISTORY_SHOWN):
		out.append(["text", history_line(record)])
	if history.size() > HISTORY_SHOWN:
		out.append(["gap", ""])
		out.append(["muted", "Showing the last %d of %d check-ins" % [HISTORY_SHOWN, history.size()]])
	out.append(["gap", ""])
	out.append(["muted", "Esc  back"])
	return out


## One past check-in as one line, for example
## "7 Dec 17:15   Easier session, 4 of 4 rounds, score 312".
## Numbers come back from the log as floats, so they are turned into whole numbers here.
static func history_line(record: Dictionary) -> String:
	var plan_saved: Dictionary = record.get("plan", {})
	var kind: String = plan_saved.get("kind", "")
	var text: String = KIND_NAMES.get(kind, "Check-in")
	var planned: int = plan_saved.get("rounds", []).size()
	var ended: String = record.get("ended_by", "")
	if planned > 0:
		if not record.get("accepted", false):
			text += ", played freely instead"
		else:
			var done := int(record.get("rounds_completed", 0))
			text += ", %d of %d rounds, score %d" % [done, planned, int(record.get("score", 0))]
			if ended == "stopped":
				text += ", stopped early"
			elif ended == "quit":
				text += ", game closed"
	return _when(str(record.get("started", ""))) + "   " + text


## "2026-12-07T17:15:20" -> "7 Dec 17:15". Anything else is shown as it is.
static func _when(stamp: String) -> String:
	var parts := stamp.split("T")
	var date := parts[0].split("-")
	if date.size() != 3 or parts.size() < 2:
		return stamp
	var month := clampi(int(date[1]), 1, 12)
	return "%d %s %s" % [int(date[2]), MONTHS[month - 1], parts[1].substr(0, 5)]


## Seven option values in question order, separated by commas, as a set of answers.
## Returns an empty Dictionary if the text does not fit the questions.
func parse_answers(text: String) -> Dictionary:
	var values := text.split(",")
	var parsed := {}
	if values.size() != PlannerRules.QUESTIONS.size():
		return parsed
	for i in values.size():
		parsed[PlannerRules.QUESTIONS[i]["key"]] = values[i].strip_edges()
	return parsed if PlannerRules.validate(parsed) else {}


## Test argument --checkin=<answers>: the whole check-in with no pages. A plan with rounds
## is accepted and run, anything else is logged as it would be after Esc on the plan page.
func run_checkin(text: String) -> void:
	answers = parse_answers(text)
	if answers.is_empty():
		push_error("--checkin needs seven valid answers, got: " + text)
		if session.quit_when_done:
			get_tree().quit(1)
		return
	plan = PlannerRules.plan(answers, drill.level)
	session.propose(answers, plan)
	if plan["rounds"].is_empty():
		session.decline()
	else:
		session.accept()


## Test argument --page=<name>: opens one page so a screenshot can be taken. The page is
## a preview: Esc, the arrows and Backspace still work, but every key that would save,
## delete or start something does nothing, so a screenshot run cannot change saved data.
func open_named(page_name: String) -> void:
	settings = Store.load_settings()
	preview = true
	if page_name == "optin":
		page = Page.OPT_IN
	elif page_name == "home":
		_go_home()
	elif page_name == "history":
		_open_history()
	elif page_name.begins_with("question"):
		answers = {}
		_ask(clampi(int(page_name.trim_prefix("question")) - 1, 0, PlannerRules.QUESTIONS.size() - 1))
	elif page_name.begins_with("plan:"):
		answers = parse_answers(page_name.trim_prefix("plan:"))
		if answers.is_empty():
			push_error("--page=plan: needs seven valid answers")
			return
		plan = PlannerRules.plan(answers, drill.level)
		page = Page.PLAN
	else:
		push_error("Unknown page: " + page_name)
		return
	_show()
