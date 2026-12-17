extends Node
## The rules of pad work. The trainer calls a combination, you throw it in order, and now
## and then a shot comes back that you have to slip to one side and counter.
##
## This script decides what is asked and whether you did it. It tells the other nodes what
## to show: trainer.gd (the padman), skeleton.gd (the warning ring on your head), sfx.gd
## and main.gd, which keeps the round timer and the score.
##
## The choosing of combinations (combo, make_step, pick_combo and the functions near them) is
## written as static functions that need no scene, so tests/test_punches.gd can check it.

const Punches := preload("res://punches.gd")

## Combinations in order of difficulty. After a slip right the counter is usually the
## cross, and after a slip left the lead hook, because that is the hand you have loaded.
const COMBOS := [
	["jab"],
	["jab", "cross"],
	["slip right", "cross"],
	["slip left", "lead hook"],
	["jab", "jab", "cross"],
	["jab", "cross", "lead hook"],
	["jab", "slip right", "cross"],
	["jab", "cross", "slip left", "lead hook"],
	["cross", "lead hook", "cross"],
	["slip right", "cross", "lead hook"],
	["slip left", "lead hook", "cross"],
	["lead uppercut", "cross"],
	["jab", "cross", "slip right", "cross", "lead hook"],
	["jab", "rear uppercut", "lead hook"],
	["slip right", "slip left", "lead hook", "cross"],
	["jab", "cross", "lead hook", "rear uppercut"],
	["jab", "slip right", "rear uppercut", "lead hook"],
	["jab", "cross", "slip left", "slip right", "cross", "lead hook", "cross"],
]
## Combinations with the extra punches (see punches.gd), also in order of difficulty. One
## is used only when every extra punch in it is switched on. They are numbered on from the
## end of COMBOS: the first one here is combination number COMBOS.size().
const EXTRA_COMBOS := [
	["jab", "rear overhand"],
	["slip right", "rear overhand"],
	["lead shovel hook", "lead hook"],
	["jab", "cross", "rear hammer fist"],
	["jab", "rear shovel hook", "lead hook"],
	["jab", "cross", "lead hook", "rear overhand"],
]
## With extra punches on, about this share of the calls come from EXTRA_COMBOS, so the
## round is still mostly the ordinary combinations.
const EXTRA_SHARE := 0.35
## Difficulty levels (keys 1, 2, 3 before a round). Times are in seconds.
##   step   time allowed for each strike
##   slip   from "SLIP!" to the shot arriving
##   call   time to read the call before the first pad comes up, for a call of one step
##   read   extra reading time for each further step in the call
##   pause  rest between combinations
##   first, last   which of the COMBOS above this level uses
##   extras        how many of the EXTRA_COMBOS this level uses, counted from the first
const LEVELS := [
	{"name": "EASY", "step": 3.0, "slip": 1.4, "call": 1.2, "read": 0.5, "pause": 1.6, "first": 0, "last": 7, "extras": 1},
	{"name": "MEDIUM", "step": 2.2, "slip": 1.0, "call": 0.9, "read": 0.35, "pause": 1.2, "first": 2, "last": 13, "extras": 4},
	{"name": "HARD", "step": 1.5, "slip": 0.7, "call": 0.6, "read": 0.2, "pause": 0.8, "first": 6, "last": 17, "extras": 6},
]
## How far your head must move to count as slipped, in shoulder widths, to the side asked for.
const SLIP_NEEDED := 0.28

const MAX_TRIES := 3
const PRAISE := ["Good shot!", "Good job!", "Beautiful!", "That's it!", "Nice work!", "Just like that!"]
const PRAISE_POWER := ["Oh, good shot!", "That's power!", "Bang! Lovely."]
const PRAISE_SLOPPY := ["It landed, but sloppy.", "Sloppy. Tighten it up.", "Clean it up!"]
const PRAISE_SLIP := ["Nice slip!", "Good head movement!", "Didn't touch you!"]

enum Phase { OFF, CALL, STRIKE, SLIP, PAUSE }

var level := 1
var phase := Phase.OFF
var steps: Array[Dictionary] = []
var index := 0
var timer := 0.0
var shot := 0.0  # 0 to 1 while a shot is on its way
var best_evade := 0.0  # furthest the head got the right way
var wrong_evade := 0.0  # furthest it got the wrong way
var whooshed := false
var repeat_combo := false
# Failed tries at the current combination. After MAX_TRIES the coach moves on, so one
# combination the tracker keeps missing cannot use up a whole round.
var fails_in_a_row := 0
var combo_sloppy := false
var combo_power := 0.0
var last_combo := -1
# Punches that landed on an early hit and are waiting for their name: hit id -> technique called.
var waiting_for_name := {}

# Round totals, shown in the summary at the end of the round.
var combos_done := 0
var combos_failed := 0
var clean := 0
var sloppy := 0
var slips_made := 0
var slips_total := 0

@onready var game: Node2D = get_parent()
@onready var trainer: Node2D = get_node("../Trainer")
@onready var skeleton: Node2D = get_node("../Skeleton")
@onready var sfx: Node = get_node("../Sfx")


func setting(key: String) -> float:
	return float(LEVELS[level][key])


func level_name() -> String:
	return LEVELS[level]["name"]


func start() -> void:
	combos_done = 0
	combos_failed = 0
	clean = 0
	sloppy = 0
	slips_made = 0
	slips_total = 0
	repeat_combo = false
	fails_in_a_row = 0
	last_combo = -1
	waiting_for_name.clear()
	_new_combo()


## Seconds the coach leaves for reading a call of this many steps before the first pad
## comes up. Longer calls get longer, because nobody can read five steps in the time it
## takes to read one.
static func call_time(for_level: int, step_count: int) -> float:
	return float(LEVELS[for_level]["call"]) + float(LEVELS[for_level]["read"]) * maxi(step_count - 1, 0)


func stop() -> void:
	phase = Phase.OFF
	steps = []
	trainer.clear_call()
	skeleton.threat = -1.0
	# If the round ends or the mode changes while a shot is in the air, put that mitt back too.
	trainer.shot_result(false)
	trainer.present({})


func tick(delta: float) -> void:
	timer -= delta
	match phase:
		Phase.CALL:
			if timer <= 0.0:
				_begin_step()
		Phase.STRIKE:
			if timer <= 0.0:
				_fail("Too slow! Again.")
		Phase.SLIP:
			shot += delta / setting("slip")
			skeleton.threat = minf(shot, 1.0)
			if shot >= 0.45 and not whooshed:
				whooshed = true
				sfx.play("whoosh")
			# Count the furthest the head got in the last part of the shot, so a slip that is
			# a touch early or late still counts.
			if shot >= 0.6:
				var sideways := _sideways() * float(steps[index]["dir"])
				best_evade = maxf(best_evade, sideways)
				wrong_evade = maxf(wrong_evade, -sideways)
			if shot >= 1.0:
				_judge_slip()
		Phase.PAUSE:
			if timer <= 0.0:
				_new_combo()


## How far the head is to the side of its normal place, in shoulder widths.
## Positive is your right, negative your left.
func _sideways() -> float:
	# Arrow keys stand in for moving your head when testing without a camera.
	if Input.is_key_pressed(KEY_LEFT):
		return -0.6
	if Input.is_key_pressed(KEY_RIGHT):
		return 0.6
	var move: Vector2 = skeleton.evade()
	return move.x


## One step of a combination, from its name: "slip left", "jab", "rear overhand" and so
## on. The punch names are the ones in punches.gd, so the coach's call reads the same as
## the names on screen in the other modes. A name that is not a slip or a punch gives an
## empty Dictionary, which test_punches.gd checks never happens.
static func make_step(item: String) -> Dictionary:
	if item == "slip left" or item == "slip right":
		return {"type": "slip", "label": item.to_upper(), "dir": 1.0 if item == "slip right" else -1.0}
	var punch := Punches.from_step_name(item)
	if punch.is_empty():
		return {}
	# The game assumes orthodox for which hand is the lead, like the keyboard keys do.
	return {"type": "strike", "label": item.to_upper(), "technique": punch[0], "lead": punch[1],
		"hand": "left" if punch[1] else "right"}


## Combination number -> its list of step names. Numbers run through COMBOS and then on
## through EXTRA_COMBOS.
static func combo(number: int) -> Array:
	if number < COMBOS.size():
		return COMBOS[number]
	return EXTRA_COMBOS[number - COMBOS.size()]


## The numbers of the extra combinations a level may call, given the extra punches that
## are switched on. Empty when none are, which is how the drill stays as it was.
static func extra_choices(for_level: int, extras: Array) -> Array[int]:
	var out: Array[int] = []
	for i: int in mini(LEVELS[for_level]["extras"], EXTRA_COMBOS.size()):
		var usable := true
		for item: String in EXTRA_COMBOS[i]:
			var one := make_step(item)
			if one.get("type") == "strike" and Punches.is_extra(one["technique"]) and not extras.has(one["technique"]):
				usable = false
		if usable:
			out.append(COMBOS.size() + i)
	return out


## Chooses the next combination to call and returns its number.
## done is how many combinations have been completed this round, last is the number of
## the one before (-1 at the start), extras the extra punches switched on.
static func pick_combo(for_level: int, done: int, last: int, extras: Array) -> int:
	# Sometimes one with an extra punch, if any are allowed, but not the same twice in a row.
	var choices := extra_choices(for_level, extras)
	choices.erase(last)
	if not choices.is_empty() and randf() < EXTRA_SHARE:
		return choices.pick_random()
	# Otherwise start at this level's easiest and unlock harder ones as combinations are
	# completed. Pick from the few hardest unlocked so far, again never the same twice.
	var first: int = LEVELS[for_level]["first"]
	var top := mini(first + 1 + done / 2, LEVELS[for_level]["last"])
	var low := maxi(top - 3, first)
	var pick := randi_range(low, top)
	if pick == last:
		pick = low + (pick - low + 1) % (top - low + 1)
	return pick


func _new_combo() -> void:
	if not repeat_combo:
		last_combo = pick_combo(level, combos_done, last_combo, game.extra_punches)
	repeat_combo = false
	steps = []
	var names: Array[String] = []
	for item: String in combo(last_combo):
		steps.append(make_step(item))
		names.append(item)
	index = 0
	combo_sloppy = false
	combo_power = 0.0
	phase = Phase.CALL
	timer = call_time(level, steps.size())
	trainer.present({})
	# The whole combination goes in the bubble and stays there until it is over.
	trainer.show_call(names)


func _begin_step() -> void:
	var step := steps[index]
	if step["type"] == "strike":
		phase = Phase.STRIKE
		timer = setting("step")
		trainer.present(step)
		trainer.call_at(index)
	else:
		phase = Phase.SLIP
		shot = 0.0
		best_evade = 0.0
		wrong_evade = 0.0
		whooshed = false
		slips_total += 1
		skeleton.threat_dir = step["dir"]
		trainer.present({})
		# The shot comes from the side you are moving away from. Your right is the right of
		# the screen (it is a mirror), so for a slip right the left-hand mitt swings.
		trainer.throw_shot(setting("slip"), 0 if step["dir"] > 0.0 else 1)
		# The bubble keeps the whole combination, with this slip marked. The shouting face,
		# the ring on your head and the swinging mitt say that it is coming now.
		trainer.call_at(index, "shout")


## An early hit: the tracker has seen a punch landing but has not named it yet.
## If it is the right hand, the strike lands now: pad sound, mitt knocked back, next step.
## It is counted as clean for the moment. on_strike corrects that when the name arrives.
## A hit from the wrong hand is ignored here, because an early hit is only a quick guess.
## The wrong hand fails the combination when the named punch confirms it.
##
## A step that asks for a shovel hook, an overhand or a hammer fist does not land here:
## nothing is heard and the step does not move on. Early hits cannot be trusted for those
## (see LANDS_ON_NAME in punches.gd). Raising the hand for an overhand usually sets one off
## before the punch itself, and if that landed the step, the real punch would arrive a
## moment later and be counted against the next step. The step waits for the named punch
## and lands in on_strike, within the same time allowed.
##
## What this does not cover: a stray early hit that arrives while a step for one of the
## four base punches is waiting for the same hand lands that step, as it always has. The
## hand coming back up after a shovel hook can do that to the step after it.
func on_hit(info: Dictionary) -> void:
	if phase != Phase.STRIKE:
		return
	var step := steps[index]
	if info["hand"] != step["hand"] or Punches.lands_on_name(step["technique"]):
		return
	var intensity := float(info["intensity"])
	sfx.play("pad", lerpf(-7.0, 0.0, intensity), randf_range(0.92, 1.08))
	trainer.hit(info)
	waiting_for_name[info["id"]] = step["technique"]
	clean += 1
	combo_power += intensity
	game.correct += 1
	game.score += 2
	_advance()


## A named punch.
func on_strike(info: Dictionary) -> void:
	var intensity := float(info["intensity"])
	if waiting_for_name.has(info.get("id", 0)):
		# This punch already landed on its early hit. Now it has a name: was it the one called?
		var called: String = waiting_for_name[info["id"]]
		waiting_for_name.erase(info["id"])
		if info["technique"] == called:
			if intensity >= 0.75:
				game.score += 1  # a hard clean punch is worth 3, and 2 were given on the hit
		else:
			clean -= 1
			sloppy += 1
			combo_sloppy = true
			game.score -= 1  # a sloppy punch is worth 1
			if phase == Phase.PAUSE and not repeat_combo:
				# The combination was already praised. Take it back.
				trainer.say(PRAISE_SLOPPY.pick_random(), "bad", 2.0)
		return
	if phase != Phase.STRIKE:
		return  # punches thrown while the trainer is talking or swinging do not count
	var step := steps[index]
	if info["hand"] != step["hand"]:
		_fail("Wrong hand! I called %s." % step["label"])
		return
	if Punches.lands_on_name(step["technique"]) and info.get("early", false) and info["technique"] != step["technique"]:
		# This is the name of an early hit that on_hit left alone, and it is not the punch
		# that was called: most likely the hand being raised to throw it. Keep waiting.
		return
	# Right hand, and no early hit was counted for it, so it lands now. If the tracker named
	# a different punch it still lands, but it is marked sloppy and scores less. That keeps
	# the drill playable when the tracker misnames one.
	var is_clean: bool = info["technique"] == step["technique"]
	# "early" means this punch's early hit went to on_hit, where the sound is normally
	# played. On a step that waits for the name, on_hit ignored it, so nothing has been
	# heard yet for this punch, early hit or not.
	if not info.get("early", false) or Punches.lands_on_name(step["technique"]):
		sfx.play("pad", lerpf(-7.0, 0.0, intensity), randf_range(0.92, 1.08))
		trainer.hit(info)
	var points := 1
	if is_clean:
		clean += 1
		points = 3 if intensity >= 0.75 else 2
	else:
		sloppy += 1
		combo_sloppy = true
	combo_power += intensity
	game.correct += 1
	game.score += points
	_advance()


func _advance() -> void:
	index += 1
	if index >= steps.size():
		_complete()
	else:
		_begin_step()


func _complete() -> void:
	fails_in_a_row = 0
	combos_done += 1
	game.combo += 1
	game.best_combo = maxi(game.best_combo, game.combo)
	game.score += steps.size()  # bonus for finishing the whole combination
	var strikes := steps.filter(func(s: Dictionary) -> bool: return s["type"] == "strike").size()
	var line: String = PRAISE.pick_random()
	if combo_sloppy:
		line = PRAISE_SLOPPY.pick_random()
	elif strikes == 0:
		line = PRAISE_SLIP.pick_random()
	elif combo_power / strikes >= 0.7:
		line = PRAISE_POWER.pick_random()
	trainer.present({})
	trainer.say(line, "bad" if combo_sloppy else "good", 2.0)
	if not combo_sloppy:
		sfx.play("good", -6.0)
	phase = Phase.PAUSE
	timer = setting("pause")


func _fail(line: String) -> void:
	combos_failed += 1
	game.wrong += 1
	game.combo = 0
	sfx.play("wrong", -4.0)
	trainer.present({})
	skeleton.threat = -1.0
	fails_in_a_row += 1
	# Try the same combination again, up to MAX_TRIES times, then move on to a new one.
	repeat_combo = fails_in_a_row < MAX_TRIES
	if not repeat_combo:
		fails_in_a_row = 0
		line = line.trim_suffix(" Again.") + " Next one."
	trainer.say(line, "bad", 2.0)
	phase = Phase.PAUSE
	timer = setting("pause") + 0.3


func _judge_slip() -> void:
	var step := steps[index]
	var slipped := best_evade >= SLIP_NEEDED
	trainer.shot_result(slipped)
	skeleton.threat_result(slipped)
	if not slipped:
		sfx.play("hurt")
		game.hurt = 1.0
		if wrong_evade >= SLIP_NEEDED:
			_fail("Wrong way! I said %s." % str(step["label"]).to_lower())
		else:
			_fail("Got you! Move your head.")
		return
	slips_made += 1
	game.score += 2
	trainer.say(PRAISE_SLIP.pick_random() if skeleton.guard_up() else "Slipped it. Hands up though!", "good", 2.0)
	_advance()
