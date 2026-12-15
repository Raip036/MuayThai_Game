extends RefCounted
## The list of punches the game knows: their names, keyboard keys and which are "extra".
##
## The tracker names each punch with a short word in the "technique" field of its
## messages. The four the game started with (jab, cross, hook, uppercut) are always in
## use. The three added later (shovel hook, overhand, hammer fist) are the extra punches:
## they are used only when the tracker says its model can name them, or when the game is
## started with --extra-punches (see main.gd). Until then the game plays exactly as it did
## with four.
##
## Everything here is a constant or a static function, so main.gd, pad_drill.gd and the
## tests can all use it without a scene:  const Punches := preload("res://punches.gd")

## Always available.
const BASE: Array[String] = ["jab", "cross", "hook", "uppercut"]
## Available only when switched on.
const EXTRA: Array[String] = ["shovel", "overhand", "hammer"]

## The tracker sends an early "hit" message for most of the four base punches, before it
## has named them, and pad mode lands a strike on it. The extra punches cannot be trusted
## that way:
##   a shovel hook usually has no early hit (it starts low, like an uppercut), sometimes one
##   an overhand and a hammer fist have none of their own, because they come downward.
##     But raising the hand to throw them is a fast upward movement, and that usually sets
##     off a stray early hit before the punch is named. The stray hit has a different id
##     and no named punch follows it.
## So a pad step that asks for one of these waits for the named punch (see pad_drill.gd).
## This is known from a made-up person in the tracker's tests (the stray hit came about
## 0.4 seconds before the name, on 155 of 160 repetitions), not yet from real recordings.
const LANDS_ON_NAME: Array[String] = ["shovel", "overhand", "hammer"]

## Technique -> the words used for it after "Lead" or "Rear". A jab and a cross are not
## in here because each belongs to one hand and is written without "lead" or "rear".
const WORDS := {
	"hook": "hook", "uppercut": "uppercut",
	"shovel": "shovel hook", "overhand": "overhand", "hammer": "hammer fist",
}

## Key -> [technique, thrown with the lead hand?]. The keyboard assumes orthodox (left lead).
const KEYS := {
	KEY_Q: ["jab", true], KEY_W: ["cross", false],
	KEY_A: ["hook", true], KEY_S: ["hook", false],
	KEY_Z: ["uppercut", true], KEY_X: ["uppercut", false],
}
## The same for the extra punches. The shovel hook has a lead and a rear key. The overhand
## and the hammer fist have a rear one only, and the same goes for prompts and
## combinations: record.py only asks for those two from the rear hand, so the tracker has
## no examples of a lead one. label() can still name a lead one if a tracker ever sends it.
const EXTRA_KEYS := {
	KEY_D: ["shovel", true], KEY_G: ["shovel", false],
	KEY_E: ["overhand", false], KEY_R: ["hammer", false],
}

## What Techniques mode asks for: [technique, lead?].
const PROMPTS := [
	["jab", true], ["cross", false], ["hook", true], ["hook", false], ["uppercut", true], ["uppercut", false],
]
const EXTRA_PROMPTS := [
	["shovel", true], ["shovel", false], ["overhand", false], ["hammer", false],
]


## "Jab", "Cross", "Lead hook", "Rear shovel hook", or "Left punch" when the type is unclear.
static func label(technique: String, lead: bool, hand: String) -> String:
	if technique == "jab" or technique == "cross":
		return technique.capitalize()
	if WORDS.has(technique):
		return ("Lead " if lead else "Rear ") + str(WORDS[technique])
	return hand.capitalize() + " punch"


## The same name as it is written in a pad combination: "jab", "lead hook", "rear overhand".
static func step_name(technique: String, lead: bool) -> String:
	return label(technique, lead, "").to_lower()


## The other way round: "rear hammer fist" -> ["hammer", false]. An empty Array for a name
## that is not a punch. A jab is always the lead hand and a cross always the rear.
static func from_step_name(text: String) -> Array:
	if text == "jab":
		return ["jab", true]
	if text == "cross":
		return ["cross", false]
	for technique: String in WORDS:
		for lead: bool in [true, false]:
			if step_name(technique, lead) == text:
				return [technique, lead]
	return []


static func is_extra(technique: String) -> bool:
	return EXTRA.has(technique)


## True for a punch that pad mode lands only when it has been named, never on an early hit.
static func lands_on_name(technique: String) -> bool:
	return LANDS_ON_NAME.has(technique)


## The extra punches in a list of techniques, for example the list the tracker sends.
static func extras_in(techniques: Array) -> Array[String]:
	var found: Array[String] = []
	for technique: String in EXTRA:
		if techniques.has(technique):
			found.append(technique)
	return found


## The punch a key throws as [technique, lead?], or an empty Array. extras is the list of
## extra punches switched on: the keys of the others do nothing.
static func key_punch(key: int, extras: Array) -> Array:
	if KEYS.has(key):
		return KEYS[key]
	if EXTRA_KEYS.has(key) and extras.has(EXTRA_KEYS[key][0]):
		return EXTRA_KEYS[key]
	return []


## What Techniques mode can ask for, given the extra punches switched on.
static func prompts(extras: Array) -> Array:
	var out: Array = PROMPTS.duplicate()
	for prompt: Array in EXTRA_PROMPTS:
		if extras.has(prompt[0]):
			out.append(prompt)
	return out


## The ways to write the keys of the extra punches in the line of key hints at the bottom
## of the screen, longest first. hud.gd uses the first that fits. The last is always "",
## which leaves the line as it is without them.
static func key_hints(extras: Array) -> Array[String]:
	var out: Array[String] = []
	if extras.has("shovel") and extras.has("overhand") and extras.has("hammer"):
		out.append("     D G shovel hooks     E R overhand hammer")
		out.append("     D G E R more punches")
	out.append("")
	return out
