extends Node
## Starts the tracker that is packaged with the game, and stops it when the game quits.
##
## Why it exists: the game needs the Python tracker running to see your punches. From the
## source code you start the two yourself (see the README). In the packaged app that is
## given to testers, the tracker is built into a program of its own and put in a "tracker"
## folder beside the game, and this script starts it so the tester only opens one thing.
##
## Loaded automatically as "TrackerLauncher" (Project Settings, Globals / Autoload). It is
## listed above PoseReceiver so the tracker is already starting when the game first tries
## to connect. PoseReceiver retries every second, so the order is not critical.
##
## It does nothing when the game is run from the Godot editor, and nothing when there is
## no packaged tracker to be found, so working on the project is the same as before.
##
## Where it looks, starting from the folder the game's own program is in:
##   Windows   tracker\tracker.exe
##   Linux     tracker/tracker
##   macOS     the same, then Contents/Resources/tracker/tracker inside the .app, then a
##             tracker folder next to the .app
##
## To pass an argument on to the tracker, give it after "--" with this prefix:
##   MuayThaiSim.exe -- --tracker-arg=--stance --tracker-arg=southpaw

var pid := -1  # the process id of the tracker this script started, -1 for none


func _ready() -> void:
	# "editor" is true whenever the game is run by the editor's own program, including
	# with F5 and from the command line. Only an exported game goes further.
	if OS.has_feature("editor"):
		return
	var path := _find_tracker()
	if path == "":
		print("No packaged tracker found. Start the tracker yourself.")
		return
	var arguments := PackedStringArray()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--tracker-arg="):
			arguments.append(arg.trim_prefix("--tracker-arg="))
	# On Windows the tracker gets a console window of its own, so a tester can see and
	# report any error it prints.
	pid = OS.create_process(path, arguments, OS.has_feature("windows"))
	print("Started tracker %s (process %d)" % [path, pid])


## The path of the packaged tracker, or "" if there is none.
func _find_tracker() -> String:
	var game_dir := OS.get_executable_path().get_base_dir()
	var program := "tracker.exe" if OS.has_feature("windows") else "tracker"
	var places := [game_dir.path_join("tracker").path_join(program)]
	if OS.has_feature("macos"):
		# On macOS game_dir is Something.app/Contents/MacOS.
		var contents := game_dir.get_base_dir()
		places.append(contents.path_join("Resources/tracker").path_join(program))
		places.append(contents.get_base_dir().get_base_dir().path_join("tracker").path_join(program))
	for place: String in places:
		if FileAccess.file_exists(place):
			return place
	return ""


func _stop() -> void:
	if pid > 0 and OS.is_process_running(pid):
		OS.kill(pid)
		print("Stopped tracker (process %d)" % pid)
	pid = -1


## The game can end in more than one way (Esc, the window's close button), so the tracker
## is stopped from both places. _stop does nothing the second time.
func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_PREDELETE:
		_stop()


func _exit_tree() -> void:
	_stop()
