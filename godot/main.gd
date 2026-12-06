extends Node2D
## The game rules. Drawing is done by the child nodes: Skeleton, Bag, Trainer and Hud.
## The screen is two halves: you on the left, the bag or the coach on the right.
##
## Four modes, changed with Tab:
##   Free bag     no prompts and no timer. Every punch is named and counted. Use this to
##                check the tracker is naming your punches correctly.
##   Hands        the screen calls Left or Right.
##   Techniques   the screen calls Jab, Cross, Lead hook and so on.
##   Pads         a coach holds focus mitts, calls combinations and throws shots for you
##                to slip. The rules for this mode are in pad_drill.gd.
##
## Keys: Space = start or reset, Tab = change mode, F = full screen on or off, Esc = quit.
## Test punches without a camera: Q jab, W cross, A lead hook, S rear hook,
## Z lead uppercut, X rear uppercut. Left and right arrow keys slip.
## In pad mode, keys 1, 2, 3 choose easy, medium or hard before the round.

enum Mode { FREE, HANDS, TECHNIQUES, PADS }
enum State { READY, PLAYING, FINISHED }

const MODE_NAMES := ["Free bag", "Hands", "Techniques", "Pads"]
const ROUND_SECONDS := 30.0
const PADS_ROUND_SECONDS := 60.0
const KEYBOARD_INTENSITY := 0.6
const HURT_SECONDS := 0.3  # how long the red frame shows after a shot lands on you

# The few colours the game uses. The other scripts repeat the ones they need.
const BACKGROUND := Color(0.078, 0.078, 0.078)
const DIVIDER := Color(0.2, 0.2, 0.2)
const MUTED := Color(0.56, 0.56, 0.56)
const LEFT_COLOUR := Color(1.0, 0.76, 0.28)
const RIGHT_COLOUR := Color(0.33, 0.66, 1.0)
const BAD := Color(1.0, 0.42, 0.42)

## Key -> [technique, thrown with the lead hand?]. The keyboard assumes orthodox (left lead).
const KEY_PUNCHES := {
	KEY_Q: ["jab", true], KEY_W: ["cross", false],
	KEY_A: ["hook", true], KEY_S: ["hook", false],
	KEY_Z: ["uppercut", true], KEY_X: ["uppercut", false],
}
const TECHNIQUE_PROMPTS := [
	["jab", true], ["cross", false], ["hook", true], ["hook", false], ["uppercut", true], ["uppercut", false],
]

var mode := Mode.FREE
var state := State.PLAYING
var round_left := 0.0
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

# A short line of text the HUD shows for a moment: the punch you just threw in free bag,
# or "Wrong hand" and "Too slow" in the prompt modes.
var message := ""
var message_colour := MUTED
var message_left := 0.0

# One font for all the text. The other scripts read it from here so it is only made once.
var font := SystemFont.new()

@onready var bag: Node2D = $Bag
@onready var trainer: Node2D = $Trainer
@onready var drill: Node = $PadDrill
@onready var sfx: Node = $Sfx


func _init() -> void:
	font.font_names = PackedStringArray(["Helvetica Neue", "Helvetica", "Arial"])


func _ready() -> void:
	PoseReceiver.hit.connect(_on_hit)
	PoseReceiver.strike.connect(_on_strike)
	_set_mode(Mode.FREE)
	# For testing:  godot --path . -- --mode=techniques --autostart
	for arg in OS.get_cmdline_user_args():
		if arg == "--mode=hands":
			_set_mode(Mode.HANDS)
		elif arg == "--mode=techniques":
			_set_mode(Mode.TECHNIQUES)
		elif arg == "--mode=pads":
			_set_mode(Mode.PADS)
	if "--autostart" in OS.get_cmdline_user_args() and mode != Mode.FREE:
		_start_round()


func _process(delta: float) -> void:
	hurt = maxf(hurt - delta / HURT_SECONDS, 0.0)
	message_left = maxf(message_left - delta, 0.0)
	if mode == Mode.FREE or state != State.PLAYING:
		return
	round_left -= delta
	if round_left <= 0.0:
		_finish_round()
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
	if KEY_PUNCHES.has(key):
		var punch: Array = KEY_PUNCHES[key]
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
		KEY_F:
			# Switch between full screen and a normal window.
			var full := DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED if full else DisplayServer.WINDOW_MODE_FULLSCREEN)
		KEY_ESCAPE:
			get_tree().quit()


func round_seconds() -> float:
	return PADS_ROUND_SECONDS if mode == Mode.PADS else ROUND_SECONDS


func _now() -> float:
	return Time.get_ticks_msec() / 1000.0


## "Jab", "Cross", "Lead hook", "Rear uppercut", or "Left punch" when the type is unclear.
func punch_label(info: Dictionary) -> String:
	var technique: String = info["technique"]
	match technique:
		"jab", "cross":
			return technique.capitalize()
		"hook", "uppercut":
			return ("Lead " if info["lead"] else "Rear ") + technique
	return str(info["hand"]).capitalize() + " punch"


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


func _set_mode(new_mode: Mode) -> void:
	mode = new_mode
	_reset_counts()
	wanted = {}
	state = State.PLAYING if mode == Mode.FREE else State.READY
	drill.stop()
	_show_opponent()
	if mode == Mode.PADS:
		trainer.say("Press Space when you're ready.", "neutral", 600.0)


## The right half of the screen is the bag, or the coach in pad mode. Both are hidden when
## a round has finished, because the HUD writes the result there.
func _show_opponent() -> void:
	bag.visible = mode != Mode.PADS and state != State.FINISHED
	trainer.visible = mode == Mode.PADS and state != State.FINISHED


func _start_round() -> void:
	_reset_counts()
	state = State.PLAYING
	round_left = round_seconds()
	_show_opponent()
	if mode == Mode.PADS:
		sfx.play("bell")
		drill.start()
	else:
		_next_prompt()


func _next_prompt() -> void:
	if mode == Mode.HANDS:
		var hand: String = ["left", "right"].pick_random()
		wanted = {"label": hand.capitalize(), "hand": hand}
		prompt_total = 2.0
	else:
		# Never ask for the same thing twice in a row.
		var options := TECHNIQUE_PROMPTS.filter(func(p: Array) -> bool:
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


func _finish_round() -> void:
	state = State.FINISHED
	wanted = {}
	_show_opponent()
	if mode == Mode.PADS:
		drill.stop()
		sfx.play("bell")
	print("ROUND RESULT: mode=%s score=%d correct=%d wrong=%d missed=%d accuracy=%.0f%% avg_reaction=%.2fs best_combo=%d" % [
		MODE_NAMES[mode], score, correct, wrong, missed, accuracy(), average_reaction(), best_combo])


func _draw() -> void:
	# A flat background and one thin line between the two halves.
	draw_rect(Rect2(0, 0, 1280, 720), BACKGROUND)
	draw_line(Vector2(640, 72), Vector2(640, 664), DIVIDER, 1.0)
