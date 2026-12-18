extends Node2D
## The game rules. Drawing is done by the child nodes: Skeleton, Bag, Trainer and Hud.
## The screen is two halves: you on the left, the bag or the coach on the right.
##
## The game opens on a menu of four cards, one for each mode (menu.gd). Tab also changes
## the mode once you are out of the menu. The four modes:
##   Free bag     no prompts and no timer. Every punch is named and counted. Use this to
##                check the tracker is naming your punches correctly.
##   Hands        the screen calls Left or Right.
##   Techniques   the screen calls Jab, Cross, Lead hook and so on.
##   Pads         a coach holds focus mitts, calls combinations and throws shots for you
##                to slip. The rules for this mode are in pad_drill.gd.
##
## Keys in the menu: Left and Right = choose a card, Up and Down or 1 2 3 = pad level,
## Enter or Space = start, C = training check-in, F = full screen on or off, Esc = quit.
## Keys in the game: Space = start or reset, Tab = change mode, M = back to the menu (not
## while a timed round is running), F = full screen on or off, Esc = quit,
## C = training check-in (optional, see pages.gd and session.gd).
## While a check-in page is open or a check-in session is running, Esc closes the page or
## stops the session and does not quit, and Space, Tab, M and 1 2 3 do nothing here.
## Test punches without a camera: Q jab, W cross, A lead hook, S rear hook,
## Z lead uppercut, X rear uppercut. Left and right arrow keys slip.
## In pad mode, keys 1, 2, 3 choose easy, medium or hard before the round.
##
## Extra punches (shovel hook, overhand, hammer fist) are switched on only when the
## tracker says its model can name them, or when the game is started with
##     godot --path . -- --extra-punches
## Then Techniques asks for them, the coach calls combinations with them, and four more
## keys throw them: D lead shovel hook, G rear shovel hook, E rear overhand,
## R rear hammer fist. Switched off, the game plays as it did with four punches.
## The names and keys of every punch are in punches.gd.

enum Mode { FREE, HANDS, TECHNIQUES, PADS }
# PAGE was added for the training check-in: the right half shows a page of text (a
# check-in page, or the get ready, rest and done pages of a session) and no round is in
# play. MENU was added after it for the menu of cards (menu.gd), which covers the whole
# screen, and SETUP for the "Get in position" screen (setup.gd) that comes before it.
# New states go at the end so the older ones keep their numbers.
enum State { READY, PLAYING, FINISHED, PAGE, MENU, SETUP }

## Sent when a round ends, with the same numbers as the ROUND RESULT line. session.gd
## listens to it to add up a planned session.
signal round_finished(result: Dictionary)

const Store := preload("res://store.gd")
const Punches := preload("res://punches.gd")

const MODE_NAMES := ["Free bag", "Hands", "Techniques", "Pads"]
const MODE_KEYS := ["free", "hands", "techniques", "pads"]  # the names used in round configs and results
const ROUND_SECONDS := 30.0
const PADS_ROUND_SECONDS := 60.0
const KEYBOARD_INTENSITY := 0.6
# From the menu a round starts after this many seconds, so there is time to step back
# from the keyboard and see yourself on screen before the clock runs.
const GET_READY_SECONDS := 5.0
const HURT_SECONDS := 0.3  # how long the red frame shows after a shot lands on you

# The few colours the game uses. The other scripts repeat the ones they need.
const BACKGROUND := Color(0.078, 0.078, 0.078)
const DIVIDER := Color(0.2, 0.2, 0.2)
const MUTED := Color(0.56, 0.56, 0.56)
const LEFT_COLOUR := Color(1.0, 0.76, 0.28)
const RIGHT_COLOUR := Color(0.33, 0.66, 1.0)
const BAD := Color(1.0, 0.42, 0.42)

var mode := Mode.FREE
var state := State.PLAYING
var round_left := 0.0
# Round length set by start_round() for a session round. 0 means "use the normal length",
# and for Free bag it means "no timer", which is how the mode behaves outside a session.
var custom_seconds := 0.0
var get_ready := 0.0  # seconds until a round chosen in the menu starts by itself, 0 when not counting
var state_before_page := State.READY  # what to go back to when a check-in page closes
# True from when a check-in is opened from the menu until the menu is back on screen. A
# session changes state_before_page between its rounds, so this is what remembers that
# the game should return to the menu when the session is over.
var menu_behind := false
var new_best := false  # the round that just finished beat the saved best score
var prompt_left := 0.0
var prompt_total := 2.0
var prompt_started := 0.0
var wanted := {}  # what the screen is asking for: {"label", "hand"} or {"label", "technique", "lead"}

var score := 0
var correct := 0
var wrong := 0
var missed := 0
var combo := 0
var best_combo := 0
var total_punches := 0
var reaction_times: Array[float] = []
var hurt := 0.0  # 1 when a shot has just landed on you, back to 0 after HURT_SECONDS

# The extra punches in use now: some of "shovel", "overhand", "hammer", or none. Empty
# means the game plays with the original four. Set by _update_extra_punches().
var extra_punches: Array[String] = []
var extras_forced := false  # the game was started with --extra-punches

# A short line of text the HUD shows for a moment: the punch you just threw in free bag,
# or "Wrong hand" and "Too slow" in the prompt modes.
var message := ""
var message_colour := MUTED
var message_left := 0.0

# One font for all the text. The other scripts read it from here so it is only made once.
var font := SystemFont.new()

@onready var skeleton: Node2D = $Skeleton
@onready var bag: Node2D = $Bag
@onready var trainer: Node2D = $Trainer
@onready var drill: Node = $PadDrill
@onready var sfx: Node = $Sfx
@onready var pages: Node = $Pages
@onready var session: Node = $Session
@onready var menu: Node2D = $Menu
@onready var setup: Node2D = $Setup


func _init() -> void:
	font.font_names = PackedStringArray(["Helvetica Neue", "Helvetica", "Arial"])


func _ready() -> void:
	PoseReceiver.hit.connect(_on_hit)
	PoseReceiver.strike.connect(_on_strike)
	PoseReceiver.techniques_changed.connect(_update_extra_punches)
	extras_forced = "--extra-punches" in OS.get_cmdline_user_args()
	_update_extra_punches(PoseReceiver.techniques)
	_data_dir_argument()
	_set_mode(Mode.FREE)
	# For testing:  godot --path . -- --mode=techniques --autostart
	for arg in OS.get_cmdline_user_args():
		if arg == "--mode=hands":
			_set_mode(Mode.HANDS)
		elif arg == "--mode=techniques":
			_set_mode(Mode.TECHNIQUES)
		elif arg == "--mode=pads":
			_set_mode(Mode.PADS)
	if _menu_wanted():
		# The menu goes up before the check-in arguments are read, so that a page opened
		# by --checkin or --page together with --menu closes back to the menu.
		if mode != Mode.FREE:
			menu.choose_mode(MODE_KEYS[mode])
		open_menu()
		# A normal start goes through "Get in position" first. The test argument --menu
		# goes straight to the menu, and --setup asks for the position screen by name.
		var args := OS.get_cmdline_user_args()
		if "--setup" in args or not "--menu" in args:
			open_setup()
	elif "--autostart" in OS.get_cmdline_user_args() and mode != Mode.FREE:
		_start_round()
	_checkin_arguments()


## The game opens on the menu, except when it was started with one of the test arguments
## that go straight to a mode, a round or a check-in page. Those behave as they did
## before there was a menu. --menu asks for the menu whatever else is given.
func _menu_wanted() -> bool:
	var args := OS.get_cmdline_user_args()
	if "--menu" in args:
		return true
	for arg in args:
		if arg == "--autostart" or arg.begins_with("--mode=") or arg.begins_with("--checkin=") or arg.begins_with("--page="):
			return false
	return true


## Test arguments for the training check-in, after "--" like the ones above:
##   --data-dir=<path>     where settings, best scores and the session log go (a user://
##                         or absolute path). Read by _data_dir_argument().
##   --fast                the game clock runs 8 times faster
##   --quit-when-done      quit when a session reaches its done page
##   --checkin=<answers>   skip the pages and run a check-in with these answers
##   --page=<name>         open one page: optin, home, question1 to question7, plan:<answers>
## <answers> is seven option values in question order, for example
## none,good,none,none,yes,yes,no
func _checkin_arguments() -> void:
	var args := OS.get_cmdline_user_args()
	if "--fast" in args:
		Engine.time_scale = 8.0
	session.quit_when_done = "--quit-when-done" in args
	for arg in args:
		if arg.begins_with("--checkin="):
			pages.run_checkin(arg.trim_prefix("--checkin="))
		elif arg.begins_with("--page="):
			pages.open_named(arg.trim_prefix("--page="))


## --data-dir=<path>: where the saved files go. Read before anything else, because the
## menu reads the best scores and the check-in arguments read and write files.
func _data_dir_argument() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--data-dir="):
			var dir := arg.trim_prefix("--data-dir=")
			if not dir.ends_with("/"):
				dir += "/"
			DirAccess.make_dir_recursive_absolute(dir)
			Store.data_dir = dir


## Works out which extra punches are in use: all of them with --extra-punches (for the
## keyboard and for testing), otherwise the ones the tracker's model can name. A prompt
## or combination already on screen is left alone. The next one uses the new list.
func _update_extra_punches(techniques: Array) -> void:
	var now: Array[String] = Punches.EXTRA.duplicate() if extras_forced else Punches.extras_in(techniques)
	if now != extra_punches:
		extra_punches = now
		print("Extra punches: %s" % (", ".join(extra_punches) if not extra_punches.is_empty() else "off"))


func _notification(what: int) -> void:
	# The window was closed. If a session is under way, its log should say so.
	if what == NOTIFICATION_WM_CLOSE_REQUEST and session != null:
		session.game_closing()


func _process(delta: float) -> void:
	hurt = maxf(hurt - delta / HURT_SECONDS, 0.0)
	message_left = maxf(message_left - delta, 0.0)
	if state == State.READY and get_ready > 0.0:
		var before := ceili(get_ready)
		get_ready -= delta
		if get_ready <= 0.0:
			_start_round()
		elif mode == Mode.PADS and ceili(get_ready) != before:
			# In Pads the coach counts you in. The other modes write it on the right (hud.gd).
			trainer.say("Get ready. %d" % ceili(get_ready), "neutral", 2.0)
		return
	# Free bag has no timer, except as a session round (custom_seconds is then above 0).
	if (mode == Mode.FREE and custom_seconds <= 0.0) or state != State.PLAYING:
		return
	round_left -= delta
	if round_left <= 0.0:
		_finish_round()
		return
	if mode == Mode.FREE:
		return
	if mode == Mode.PADS:
		drill.tick(delta)
		return
	prompt_left -= delta
	if prompt_left <= 0.0:
		missed += 1
		combo = 0
		_show_message("Too slow", BAD)
		_next_prompt()


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	var key: int = event.keycode
	# Check-in: an open page takes every key, and a running session takes every key except
	# the punch keys, which must still work during its rounds. So Tab, Space and 1 2 3
	# below are never reached while either is on screen.
	if key == KEY_F and (pages.showing or session.active()):
		_toggle_full_screen()
		return
	if pages.showing:
		pages.key_pressed(key)
		return
	if state == State.SETUP:
		if key == KEY_F:
			_toggle_full_screen()
		elif key == KEY_ESCAPE:
			get_tree().quit()
		else:
			setup.key_pressed(key)
		return
	if state == State.MENU:
		# The menu takes every key, so the punch keys and Tab do nothing there.
		if key == KEY_F:
			_toggle_full_screen()
		elif key == KEY_ESCAPE:
			get_tree().quit()
		else:
			menu.key_pressed(key)
		return
	var punch: Array = Punches.key_punch(key, extra_punches)
	if session.active() and punch.is_empty():
		session.key_pressed(key)
		return
	if not punch.is_empty():
		_on_strike({
			"technique": punch[0], "lead": punch[1],
			"hand": "left" if punch[1] else "right", "intensity": KEYBOARD_INTENSITY,
		})
		return
	match key:
		KEY_SPACE:
			if mode == Mode.FREE:
				_reset_counts()
			elif state != State.PLAYING:
				_start_round()
		KEY_TAB:
			_set_mode(((mode + 1) % 4) as Mode)
		KEY_1, KEY_2, KEY_3:
			# Pad mode difficulty, chosen before the round starts.
			if mode == Mode.PADS and state != State.PLAYING:
				drill.level = key - KEY_1
				trainer.say(["Easy. Take your time.", "Medium. Stay sharp.", "Hard. Keep up with me."][drill.level], "neutral", 600.0)
		KEY_M:
			# Back to the menu, but not in the middle of a timed round. Free bag has no
			# end, so there it works at any time.
			if not round_running():
				menu.choose_mode(MODE_KEYS[mode])
				open_menu()
		KEY_F:
			_toggle_full_screen()
		KEY_C:
			# The training check-in, only when no round is running.
			if not round_running():
				pages.open_checkin()
		KEY_ESCAPE:
			get_tree().quit()


## Switch between full screen and a normal window.
func _toggle_full_screen() -> void:
	var full := DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED if full else DisplayServer.WINDOW_MODE_FULLSCREEN)


## True while a timed round is in play. Ordinary Free bag is always "playing" but has no
## round, so it does not count.
func round_running() -> bool:
	return state == State.PLAYING and (mode != Mode.FREE or custom_seconds > 0.0)


func round_seconds() -> float:
	if custom_seconds > 0.0:
		return custom_seconds
	return PADS_ROUND_SECONDS if mode == Mode.PADS else ROUND_SECONDS


func _now() -> float:
	return Time.get_ticks_msec() / 1000.0


## "Jab", "Cross", "Lead hook", "Rear uppercut", or "Left punch" when the type is unclear.
func punch_label(info: Dictionary) -> String:
	return Punches.label(info["technique"], info["lead"], info["hand"])


func hand_colour(hand: String) -> Color:
	return LEFT_COLOUR if hand == "left" else RIGHT_COLOUR


func _show_message(text: String, colour: Color, seconds := 0.8) -> void:
	message = text
	message_colour = colour
	message_left = seconds


## An early hit from the tracker: a punch is landing, type not known yet. Everything you
## see and hear when a punch connects happens here, so it feels immediate. The name of the
## punch arrives a few frames later in _on_strike, which does the scoring.
func _on_hit(info: Dictionary) -> void:
	# A page of text is showing (check-in, or a rest in a session), or the menu, or the
	# position screen: punches do nothing.
	if state == State.PAGE or state == State.MENU or state == State.SETUP:
		return
	var intensity := float(info["intensity"])
	if mode == Mode.PADS:
		if state == State.PLAYING:
			drill.on_hit(info)
		else:
			trainer.hit(info)
			sfx.play("pad", lerpf(-7.0, 0.0, intensity), randf_range(0.92, 1.08))
		return
	bag.hit({"hand": info["hand"], "technique": "punch", "intensity": intensity})
	sfx.play("bag", lerpf(-8.0, 0.0, intensity), randf_range(0.9, 1.1))


func _on_strike(info: Dictionary) -> void:
	if state == State.PAGE or state == State.MENU or state == State.SETUP:
		return
	var technique: String = info["technique"]
	var intensity := float(info["intensity"])
	var label := punch_label(info)
	# True when _on_hit has already shown and played this punch landing.
	var early: bool = info.get("early", false)
	total_punches += 1
	if mode != Mode.PADS:
		bag.hit(info, early)
		if not early:
			sfx.play("bag", lerpf(-8.0, 0.0, intensity), randf_range(0.9, 1.1))

	if mode == Mode.FREE:
		score += _tier(intensity)
		_show_message(label, hand_colour(info["hand"]), 1.0)
		print("FREE HIT: %s intensity=%.2f" % [label, intensity])
		return
	if mode == Mode.PADS:
		if state == State.PLAYING:
			drill.on_strike(info)
		elif not early:
			# Before the round starts you can warm up on the mitts.
			trainer.hit(info)
			sfx.play("pad", lerpf(-7.0, 0.0, intensity), randf_range(0.92, 1.08))
		return
	if state != State.PLAYING:
		return

	var right_punch := false
	if mode == Mode.HANDS:
		right_punch = info["hand"] == wanted["hand"]
	else:
		right_punch = technique == wanted["technique"] and info["lead"] == wanted["lead"]
	if right_punch:
		score += _tier(intensity)
		correct += 1
		combo += 1
		best_combo = maxi(best_combo, combo)
		reaction_times.append(_now() - prompt_started)
		_next_prompt()
	elif mode == Mode.TECHNIQUES and technique == "punch":
		# The tracker saw a punch but could not name it. Do not punish that.
		_show_message("Not clear, throw it again", MUTED)
	else:
		wrong += 1
		combo = 0
		_show_message("That was a %s" % label.to_lower() if mode == Mode.TECHNIQUES else "Wrong hand", BAD)


func _tier(intensity: float) -> int:
	# 1 to 3 points by how hard the punch was. Later this is measured against calibrated reach.
	if intensity >= 0.75:
		return 3
	if intensity >= 0.4:
		return 2
	return 1


func _reset_counts() -> void:
	score = 0
	correct = 0
	wrong = 0
	missed = 0
	combo = 0
	best_combo = 0
	total_punches = 0
	reaction_times.clear()
	message_left = 0.0
	new_best = false


func _set_mode(new_mode: Mode) -> void:
	mode = new_mode
	custom_seconds = 0.0
	get_ready = 0.0
	_reset_counts()
	wanted = {}
	state = State.PLAYING if mode == Mode.FREE else State.READY
	drill.stop()
	_show_opponent()
	if mode == Mode.PADS:
		trainer.say("Press Space when you're ready.", "neutral", 600.0)


## The right half of the screen is the bag, or the coach in pad mode. Both are hidden when
## a round has finished, because the HUD writes the result there, and while a page is open.
## The menu covers the whole screen, so while it is showing the skeleton is hidden too.
func _show_opponent() -> void:
	var in_menu := state == State.MENU
	# The position screen keeps the skeleton and writes on the right half itself.
	var in_setup := state == State.SETUP
	var text_there := state == State.FINISHED or state == State.PAGE or in_setup
	bag.visible = mode != Mode.PADS and not text_there and not in_menu
	trainer.visible = mode == Mode.PADS and not text_there and not in_menu
	skeleton.visible = not in_menu
	menu.visible = in_menu
	setup.visible = in_setup


## Shows the "Get in position" screen. It opens the menu itself when the player is in the
## picture, or when Enter is pressed.
func open_setup() -> void:
	open_menu()
	state = State.SETUP
	setup.begin()
	_show_opponent()


## Shows the menu of cards. Whatever was on screen (a ready screen, a result, free play)
## is cleared away, and the next round starts from the menu.
func open_menu() -> void:
	drill.stop()
	get_ready = 0.0
	# The last round's numbers are finished with. A check-in page opened from the menu
	# keeps the top line, and it should not show an old clock and score.
	_reset_counts()
	round_left = 0.0
	custom_seconds = 0.0
	wanted = {}
	message_left = 0.0
	menu_behind = false
	state = State.MENU
	menu.refresh()
	_show_opponent()


## Enter or Space on a card. mode_key is one of MODE_KEYS. Free bag has no round to
## start, so it just goes to free play.
func start_from_menu(mode_key: String) -> void:
	_set_mode(MODE_KEYS.find(mode_key) as Mode)
	if mode != Mode.FREE:
		# Not straight away: count down on the ready screen first. Space skips the wait.
		get_ready = GET_READY_SECONDS
		if mode == Mode.PADS:
			trainer.say("Get ready. %d" % ceili(GET_READY_SECONDS), "neutral", 2.0)


## A check-in or session page is about to be drawn in the right half.
func open_page() -> void:
	if state != State.PAGE:
		if state == State.MENU:
			menu_behind = true
		get_ready = 0.0
		state_before_page = state
		state = State.PAGE
	_show_opponent()


## The page has closed: carry on from where the game was.
func close_page() -> void:
	if state == State.PAGE and state_before_page == State.MENU:
		open_menu()
		return
	if state == State.PAGE:
		state = state_before_page
	_show_opponent()


## Starts one round of a planned session.
## config is {"mode": "pads" or "free", "seconds": int, "level": int}.
func start_round(config: Dictionary) -> void:
	_set_mode(Mode.PADS if config["mode"] == "pads" else Mode.FREE)
	drill.level = clampi(int(config["level"]), 0, drill.LEVELS.size() - 1)
	custom_seconds = maxf(float(config["seconds"]), 1.0)
	_start_round()


## Ends the round that is in play now. The result is still printed and sent.
func stop_round() -> void:
	if round_running():
		_finish_round(false)


## Back to the ordinary ready screen of a mode, used when a session is over. If the
## check-in was opened from the menu, the game goes back to the menu instead.
func return_to(old_mode: int, old_level: int) -> void:
	var to_menu := menu_behind
	drill.level = old_level
	_set_mode(old_mode as Mode)
	if to_menu:
		open_menu()


func _start_round() -> void:
	get_ready = 0.0
	_reset_counts()
	state = State.PLAYING
	round_left = round_seconds()
	_show_opponent()
	if mode == Mode.PADS:
		sfx.play("bell")
		drill.start()
	elif mode == Mode.FREE:
		# Only reached for a session round. Free bag has no prompts, just the bell.
		sfx.play("bell")
	else:
		_next_prompt()


func _next_prompt() -> void:
	if mode == Mode.HANDS:
		var hand: String = ["left", "right"].pick_random()
		wanted = {"label": hand.capitalize(), "hand": hand}
		prompt_total = 2.0
	else:
		# Never ask for the same thing twice in a row.
		var options := Punches.prompts(extra_punches).filter(func(p: Array) -> bool:
			return wanted.is_empty() or p[0] != wanted.get("technique") or p[1] != wanted.get("lead"))
		var pick: Array = options.pick_random()
		var info := {"technique": pick[0], "lead": pick[1], "hand": "left" if pick[1] else "right"}
		wanted = {"label": punch_label(info), "technique": pick[0], "lead": pick[1], "hand": info["hand"]}
		prompt_total = 2.5
	prompt_left = prompt_total
	prompt_started = _now()


func accuracy() -> float:
	var attempts := correct + wrong + missed
	return 100.0 * correct / attempts if attempts > 0 else 0.0


func average_reaction() -> float:
	if reaction_times.is_empty():
		return 0.0
	var sum := 0.0
	for t in reaction_times:
		sum += t
	return sum / reaction_times.size()


## completed is false when stop_round() ended the round before its time was up.
func _finish_round(completed := true) -> void:
	state = State.FINISHED
	wanted = {}
	_show_opponent()
	if mode == Mode.PADS:
		drill.stop()
		sfx.play("bell")
	elif mode == Mode.FREE:
		sfx.play("bell")
	# A best score is kept for a round played to the end on its own. Rounds of a check-in
	# session have their own lengths, and Free bag has no score to beat.
	if completed and mode != Mode.FREE and not session.active():
		new_best = Store.record_best(MODE_KEYS[mode], drill.level, score)
	print("ROUND RESULT: mode=%s score=%d correct=%d wrong=%d missed=%d accuracy=%.0f%% avg_reaction=%.2fs best_combo=%d" % [
		MODE_NAMES[mode], score, correct, wrong, missed, accuracy(), average_reaction(), best_combo])
	var planned := round_seconds()
	round_finished.emit({
		"mode": MODE_KEYS[mode], "score": score, "level": drill.level,
		"seconds": roundi(clampf(planned - round_left, 0.0, planned)), "seconds_planned": roundi(planned),
		"completed": completed, "punches": total_punches,
		"correct": correct, "wrong": wrong, "missed": missed, "best_combo": best_combo,
	})


func _draw() -> void:
	# A flat background and one thin line between the two halves.
	draw_rect(Rect2(0, 0, 1280, 720), BACKGROUND)
	draw_line(Vector2(640, 72), Vector2(640, 664), DIVIDER, 1.0)
