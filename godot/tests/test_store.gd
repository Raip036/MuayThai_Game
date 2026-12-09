extends SceneTree
## Tests for store.gd, which saves the check-in settings and the session history.
##
## Run from the project root (the folder that holds README.md), where $G is the Godot 4
## program:
##   $G --headless --path godot --script res://tests/test_store.gd
## On a fresh checkout that Godot has never opened, run this once first:
##   $G --headless --path godot --import
##
## Each test prints "ok" or "FAIL" with a reason. The last line is "All N tests passed" or
## "K of N tests passed", and the exit code is the number of failures (0 means all passed).
##
## The tests point Store.data_dir at a new temporary folder inside user:// and remove it at
## the end, so they never read or change a real player's settings or sessions.

const Store := preload("res://store.gd")
const Pages := preload("res://pages.gd")

const DEFAULTS := {"version": 1, "planner": {"opted_in": false, "notice_date": ""}}

var total := 0
var failures := 0
var tmp_dir := ""


func _init() -> void:
	tmp_dir = "user://test_tmp_%d/" % (randi() % 1000000000)
	DirAccess.make_dir_recursive_absolute(tmp_dir)
	Store.data_dir = tmp_dir
	check("defaults when there is no settings file", test_defaults())
	check("settings survive a save and load", test_round_trip())
	check("version comes back as an int", test_version_is_int())
	check("missing keys are filled from the defaults", test_missing_keys())
	check("a corrupt settings file gives the defaults", test_corrupt_settings())
	check("no sessions when there is no file", test_no_sessions())
	check("the last snapshot of each session is kept", test_snapshots())
	check("a corrupt line is skipped", test_corrupt_line())
	check("appending does not wipe earlier lines", test_append_keeps_lines())
	check("delete_sessions removes the file", test_delete())
	check("dates and paths have the agreed format", test_dates_and_path())
	check("history lines read a saved session back", test_history_lines())
	clean_up()
	Store.data_dir = "user://"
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


func write_raw(file_name: String, text: String) -> void:
	var file: FileAccess = FileAccess.open(tmp_dir + file_name, FileAccess.WRITE)
	file.store_string(text)
	file.close()


func remove_file(file_name: String) -> void:
	if FileAccess.file_exists(tmp_dir + file_name):
		DirAccess.remove_absolute(tmp_dir + file_name)


func clean_up() -> void:
	remove_file("settings.json")
	remove_file("sessions.jsonl")
	DirAccess.remove_absolute(tmp_dir)
	check("the temporary folder is removed", "" if not DirAccess.dir_exists_absolute(tmp_dir) else "still there: %s" % tmp_dir)


func test_defaults() -> String:
	var settings: Dictionary = Store.load_settings()
	if settings != DEFAULTS:
		return "got %s" % str(settings)
	# Changing what was returned must not change the defaults for the next caller.
	settings["planner"]["opted_in"] = true
	return "" if Store.load_settings() == DEFAULTS else "the defaults were changed"


func test_round_trip() -> String:
	var settings: Dictionary = Store.load_settings()
	settings["planner"]["opted_in"] = true
	settings["planner"]["notice_date"] = "2026-12-07"
	Store.save_settings(settings)
	var loaded: Dictionary = Store.load_settings()
	return "" if loaded == settings else "got %s" % str(loaded)


func test_version_is_int() -> String:
	Store.save_settings({"version": 1, "planner": {"opted_in": true, "notice_date": ""}})
	var version: Variant = Store.load_settings()["version"]
	if typeof(version) != TYPE_INT:
		return "version has type %s" % type_string(typeof(version))
	return "" if version == 1 else "version is %s" % str(version)


func test_missing_keys() -> String:
	write_raw("settings.json", "{\"planner\": {\"opted_in\": true}}")
	var settings: Dictionary = Store.load_settings()
	var expected := {"version": 1, "planner": {"opted_in": true, "notice_date": ""}}
	if settings != expected:
		return "got %s" % str(settings)
	# A "planner" that is not a Dictionary must not replace the whole block.
	write_raw("settings.json", "{\"version\": 1, \"planner\": 5}")
	return "" if Store.load_settings() == DEFAULTS else "a bad planner block was accepted"


func test_corrupt_settings() -> String:
	for text: String in ["{\"version\": 1, \"planner\": {\"opted_in\": tr", "not json at all", "", "[1, 2, 3]"]:
		write_raw("settings.json", text)
		var settings: Dictionary = Store.load_settings()
		if settings != DEFAULTS:
			return "[%s] gave %s" % [text, str(settings)]
	return ""


func test_no_sessions() -> String:
	remove_file("sessions.jsonl")
	var sessions: Array = Store.load_sessions()
	return "" if sessions.is_empty() else "got %s" % str(sessions)


## Two sessions, three snapshots: a starts, b starts, a finishes. The result is a then b
## (order of first appearance), with the finished version of a.
func test_snapshots() -> String:
	remove_file("sessions.jsonl")
	Store.append_session({"id": "a", "state": "started", "rounds_done": 0})
	Store.append_session({"id": "b", "state": "started", "rounds_done": 0})
	Store.append_session({"id": "a", "state": "finished", "rounds_done": 6})
	var sessions: Array = Store.load_sessions()
	if sessions.size() != 2:
		return "%d records, expected 2" % sessions.size()
	if sessions[0]["id"] != "a" or sessions[1]["id"] != "b":
		return "wrong order: %s" % str(sessions)
	if sessions[0]["state"] != "finished" or sessions[0]["rounds_done"] != 6:
		return "first record is not the last snapshot: %s" % str(sessions[0])
	return "" if sessions[1]["state"] == "started" else "second record wrong: %s" % str(sessions[1])


func test_corrupt_line() -> String:
	write_raw("sessions.jsonl", "{\"id\": \"a\", \"n\": 1}\n{\"id\": \"b\", \"n\"\n\n42\n{\"id\": \"c\", \"n\": 3}\n")
	var sessions: Array = Store.load_sessions()
	if sessions.size() != 2:
		return "%d records, expected 2: %s" % [sessions.size(), str(sessions)]
	return "" if sessions[0]["id"] == "a" and sessions[1]["id"] == "c" else "got %s" % str(sessions)


func test_append_keeps_lines() -> String:
	remove_file("sessions.jsonl")
	for i: int in range(5):
		Store.append_session({"id": "s%d" % i, "note": "line one\nline two"})
	var text: String = FileAccess.get_file_as_string(tmp_dir + "sessions.jsonl")
	# Five records must be five lines, even though the note has a line break in it.
	if text.count("\n") != 5:
		return "%d line endings in the file, expected 5" % text.count("\n")
	var sessions: Array = Store.load_sessions()
	if sessions.size() != 5:
		return "%d records, expected 5" % sessions.size()
	return "" if sessions[4]["note"] == "line one\nline two" else "the note changed"


func test_delete() -> String:
	Store.append_session({"id": "a"})
	Store.delete_sessions()
	if FileAccess.file_exists(tmp_dir + "sessions.jsonl"):
		return "the file is still there"
	if not Store.load_sessions().is_empty():
		return "sessions came back after deleting"
	# Deleting when there is nothing to delete must not be an error.
	Store.delete_sessions()
	return ""


func test_dates_and_path() -> String:
	var date := RegEx.create_from_string("^\\d{4}-\\d{2}-\\d{2}$")
	var stamp := RegEx.create_from_string("^\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}:\\d{2}$")
	if date.search(Store.today()) == null:
		return "today() gave %s" % Store.today()
	if stamp.search(Store.now_stamp()) == null:
		return "now_stamp() gave %s" % Store.now_stamp()
	var path: String = Store.data_path()
	if path.begins_with("user://") or not path.is_absolute_path():
		return "data_path() gave %s" % path
	return ""


## The history page shows one line per check-in. A record is saved, read back (so its
## numbers come back as floats) and turned into a line.
func test_history_lines() -> String:
	remove_file("sessions.jsonl")
	Store.append_session({"id": "a", "started": "2026-12-07T17:15:20", "accepted": true,
		"plan": {"kind": "easier", "rounds": [{}, {}, {}, {}]}, "rounds_completed": 3,
		"score": 312, "ended_by": "stopped"})
	Store.append_session({"id": "b", "started": "2026-12-08T09:05:00", "accepted": false,
		"plan": {"kind": "rest", "rounds": []}, "ended_by": "rest"})
	Store.append_session({"id": "c", "started": "2026-12-08T10:00:00", "accepted": false,
		"plan": {"kind": "standard", "rounds": [{}]}, "ended_by": "declined"})
	var lines: Array = []
	for record: Dictionary in Store.load_sessions():
		lines.append(Pages.history_line(record))
	remove_file("sessions.jsonl")
	var expected := [
		"7 Dec 17:15   Easier session, 3 of 4 rounds, score 312, stopped early",
		"8 Dec 09:05   Rest day",
		"8 Dec 10:00   Standard session, played freely instead",
	]
	return "" if lines == expected else "got %s" % str(lines)
