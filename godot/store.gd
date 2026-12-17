extends RefCounted
## Saving and loading for the training check-in and the best scores.
##
## WHAT IS STORED
##   settings.json    whether the player has turned the check-in on, and the date they last
##                    turned it on (the day they read the notice on the opt-in page). One
##                    small JSON object, rewritten whole each time.
##   sessions.jsonl   one line of JSON for each snapshot of a session: the check-in answers,
##                    the plan that was suggested and how the session went.
##   bests.json       the best score for each mode, for example
##                    {"hands": 34, "techniques": 52, "pads_0": 60, "pads_1": 110}. Each pad
##                    level has its own entry. One small JSON object, rewritten whole each
##                    time. Scores are not health information, so they are kept apart from
##                    the sessions and deleting one does not delete the other.
##
## WHERE
## In Godot's user data folder ("user://"), which is a folder for this game inside the
## player's own account on this computer. data_path() gives the real path so the game can
## show the player where it is.
##
## WHY IT IS KEPT THIS WAY
## Check-in answers are health information. So they never leave the machine: this file has
## no network code at all, the player can delete the session file from inside the game
## (delete_sessions), and the files are plain text the player can open and read.
##
## Sessions are a ".jsonl" file (one JSON object on each line) because a line can be added
## to the end without reading or rewriting what is already there. If the game is closed
## half way through a session, the lines already written are still good.
##
## Pure static helpers: no nodes and no autoloads. Use it with
##   const Store := preload("res://store.gd")

const SETTINGS_FILE := "settings.json"
const SESSIONS_FILE := "sessions.jsonl"
const BESTS_FILE := "bests.json"
const DEFAULT_SETTINGS := {"version": 1, "planner": {"opted_in": false, "notice_date": ""}}

## The folder everything is written to. Must end with "/". The tests point this at a
## temporary folder so they never touch a real player's data.
static var data_dir: String = "user://"


## The saved settings. A missing or unreadable file gives the defaults, and any key that
## is missing is filled in from the defaults, so callers can read every key without checks.
static func load_settings() -> Dictionary:
	var settings: Dictionary = DEFAULT_SETTINGS.duplicate(true)
	var path: String = data_dir + SETTINGS_FILE
	if not FileAccess.file_exists(path):
		return settings
	var saved: Variant = _parse(FileAccess.get_file_as_string(path))
	if saved is Dictionary:
		_fill(settings, saved)
	# Godot's JSON parser returns every number as a float, so 1 comes back as 1.0.
	settings["version"] = int(settings["version"])
	return settings


## Writes the whole settings file, replacing what was there.
static func save_settings(settings: Dictionary) -> void:
	_ensure_dir()
	var file: FileAccess = FileAccess.open(data_dir + SETTINGS_FILE, FileAccess.WRITE)
	if file == null:
		push_warning("Could not write settings: %s" % error_string(FileAccess.get_open_error()))
		return
	file.store_string(JSON.stringify(settings, "\t"))
	file.close()


## Adds one line to the end of the session file. Call it again with the same "id" as the
## session goes on. load_sessions() keeps only the newest line for each id.
static func append_session(record: Dictionary) -> void:
	_ensure_dir()
	var path: String = data_dir + SESSIONS_FILE
	# FileAccess.WRITE empties the file, so an existing file is opened READ_WRITE and the
	# cursor is moved to the end. READ_WRITE cannot create a file, hence the two cases.
	var file: FileAccess
	if FileAccess.file_exists(path):
		file = FileAccess.open(path, FileAccess.READ_WRITE)
		if file != null:
			file.seek_end()
	else:
		file = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		push_warning("Could not write session: %s" % error_string(FileAccess.get_open_error()))
		return
	# JSON.stringify with no indent gives a single line, which is what the format needs.
	file.store_line(JSON.stringify(record))
	file.close()


## One Dictionary for each session, oldest first. Snapshots of the same session share an
## "id": only the last one is kept, in the place where that session first appeared. Lines
## that are not a JSON object are skipped, so one damaged line does not lose the rest.
static func load_sessions() -> Array:
	var path: String = data_dir + SESSIONS_FILE
	if not FileAccess.file_exists(path):
		return []
	var order: Array = []  # keys in order of first appearance
	var latest: Dictionary = {}  # key -> newest record with that key
	var line_number := 0
	for line: String in FileAccess.get_file_as_string(path).split("\n"):
		line_number += 1
		var record: Variant = _parse(line)
		if not record is Dictionary:
			continue
		# A record with no id cannot be a snapshot of anything, so it stands on its own.
		var key: String = str(record["id"]) if record.has("id") else "line %d" % line_number
		if not latest.has(key):
			order.append(key)
		latest[key] = record
	var sessions: Array = []
	for key: String in order:
		sessions.append(latest[key])
	return sessions


## Removes the session file, if there is one. This is the player's "delete my data".
static func delete_sessions() -> void:
	if FileAccess.file_exists(data_dir + SESSIONS_FILE):
		DirAccess.remove_absolute(data_dir + SESSIONS_FILE)


## The saved best score for a mode, 0 when there is none.
## mode_key is one of "hands", "techniques", "pads" ("free" has no score and always gives 0).
## level is the pad difficulty 0, 1 or 2. It only matters for "pads": each pad level has its own best.
static func best(mode_key: String, level: int) -> int:
	if mode_key == "free":
		return 0
	var bests: Dictionary = _load_bests()
	var key: String = _best_key(mode_key, level)
	if not bests.has(key):
		return 0
	var saved: int = bests[key]
	return saved


## Saves score as the new best if it beats the saved one. Returns true when it was a new best.
## A score of 0 or less, or mode_key "free", is never saved and returns false.
static func record_best(mode_key: String, level: int, score: int) -> bool:
	if mode_key == "free" or score <= 0:
		return false
	if score <= best(mode_key, level):
		return false
	# The file is read again here instead of being kept in memory, so a damaged file is
	# simply replaced by a good one the next time a best is saved.
	var bests: Dictionary = _load_bests()
	bests[_best_key(mode_key, level)] = score
	_ensure_dir()
	var file: FileAccess = FileAccess.open(data_dir + BESTS_FILE, FileAccess.WRITE)
	if file == null:
		push_warning("Could not write best scores: %s" % error_string(FileAccess.get_open_error()))
		return false
	file.store_string(JSON.stringify(bests, "\t"))
	file.close()
	return true


## Removes all saved best scores.
static func delete_bests() -> void:
	if FileAccess.file_exists(data_dir + BESTS_FILE):
		DirAccess.remove_absolute(data_dir + BESTS_FILE)


## The real folder on disk, to show the player where their data is kept.
static func data_path() -> String:
	return ProjectSettings.globalize_path(data_dir)


## Today's date as "YYYY-MM-DD", from the computer's clock.
static func today() -> String:
	return Time.get_date_string_from_system()


## The date and time now as "YYYY-MM-DDTHH:MM:SS", from the computer's clock.
static func now_stamp() -> String:
	return Time.get_datetime_string_from_system()


# The name a best score is saved under. Only pads has levels, so only pads has the level
# in its name ("pads_0", "pads_1", "pads_2"). The other modes use the mode name alone.
static func _best_key(mode_key: String, level: int) -> String:
	if mode_key == "pads":
		return "pads_%d" % level
	return mode_key


# The saved best scores as whole numbers. A missing, empty or damaged file gives an empty
# Dictionary. Values that are not numbers are left out, so a hand-edited file cannot make
# best() fail. Godot's JSON parser returns every number as a float, hence the int().
static func _load_bests() -> Dictionary:
	var bests: Dictionary = {}
	var path: String = data_dir + BESTS_FILE
	if not FileAccess.file_exists(path):
		return bests
	var saved: Variant = _parse(FileAccess.get_file_as_string(path))
	if not saved is Dictionary:
		return bests
	for key: Variant in saved:
		if saved[key] is int or saved[key] is float:
			bests[str(key)] = int(saved[key])
	return bests


# Parses JSON text. Returns null if it is not valid. JSON.new().parse() is used instead of
# JSON.parse_string() because that one prints an error for bad text, and a damaged line
# here is expected and handled.
static func _parse(text: String) -> Variant:
	if text.strip_edges() == "":
		return null
	var json := JSON.new()
	if json.parse(text) != OK:
		return null
	return json.data


# Copies saved values over the defaults. A saved value is only used where it is the same
# kind of thing as the default (a Dictionary stays a Dictionary), so a hand-edited file
# cannot swap the "planner" block for a number. Keys the defaults do not know are kept.
static func _fill(target: Dictionary, saved: Dictionary) -> void:
	for key: Variant in saved:
		if target.has(key) and target[key] is Dictionary:
			if saved[key] is Dictionary:
				_fill(target[key], saved[key])
		elif not target.has(key) or _same_kind(target[key], saved[key]):
			target[key] = saved[key]


static func _same_kind(a: Variant, b: Variant) -> bool:
	var a_number: bool = a is int or a is float
	var b_number: bool = b is int or b is float
	return (a_number and b_number) or typeof(a) == typeof(b)


static func _ensure_dir() -> void:
	if not DirAccess.dir_exists_absolute(data_dir):
		DirAccess.make_dir_recursive_absolute(data_dir)
