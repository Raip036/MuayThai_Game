extends Node
## Starts the tracker that is packaged with the game, keeps one running while the game is
## open, and stops it when the game quits.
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
## The tracker is started with these arguments:
##   --no-hands             the hand model is off (see _start_tracker for why)
##   --parent-pid=<number>  the game's own process id. The tracker watches that process
##                          and stops itself when it is gone, which covers the ways out
##                          that this script never hears about (a force quit, a crash).
## To pass one more argument on to the tracker, give it after "--" with this prefix:
##   MuayThaiSim.exe -- --tracker-arg=--stance --tracker-arg=southpaw
##
## There must never be two trackers, because they would fight over the camera, and there
## should never be none. So the rule is: a tracker is only started when nothing is
## listening on the tracker's port. See _port_checked for what happens when the port is
## already in use.
##
## While the game runs, the tracker is looked at once a second. If it has stopped by
## itself it is started again, at most MAX_RESTARTS times.
##
## When the game quits, the tracker is first asked to stop, so that it can let go of the
## camera and close its log, and it is only killed if it does not. See _stop.
##
## Every step prints one line, because those lines are the only record of what happened.

const HOST := "127.0.0.1"
const PORT := 8765  # where the tracker listens. The same place as URL in pose_receiver.gd.
const CHECK_SECONDS := 1.0  # how often the tracker, or the port, is looked at
const PORT_ANSWER_SECONDS := 0.25  # the longest one test of the port may take
const PORT_BUSY_CHECKS := 4  # a busy port is tested this many times, so for 3 seconds
const MAX_RESTARTS := 3  # a tracker that keeps stopping is not started for ever
const RESTART_WAIT_SECONDS := 3.0  # the pause before a tracker that stopped is started again
const STOP_CHECK_MSEC := 50  # when quitting: how often to look whether the tracker has gone
const STOP_CHECKS := 20  # and how many times, so quitting waits one second at the most

## These two are for other scripts to read. Only this script sets them.
## status is one of:
##   "not packaged"  no tracker came with the game (or the game runs from the editor)
##   "starting"      a tracker is about to be started, once the port is free
##   "running"       the tracker's process is alive, or another tracker holds the port.
##                   It may still be loading. PoseReceiver.connected says when it is ready.
##   "stopped"       the tracker was stopped because the game is quitting, or it could not
##                   be started, or it stopped by itself too many times
var status := "not packaged"
var restarts := 0  # how many times the tracker was started again after stopping by itself

var pid := -1  # the process id of the tracker this script started, -1 for none

var _path := ""  # the packaged tracker's program file
var _started_once := false  # true from the first time a tracker is started
var _timer := 0.0  # seconds until the next look at the tracker or the port
var _probe: StreamPeerTCP = null  # a test of the port that has no answer yet
var _probe_age := 0.0  # seconds since that test began
var _busy_checks := 0  # how many tests in a row found the port in use
var _using_other := false  # true while the game uses a tracker this script did not start


func _ready() -> void:
	set_process(false)
	# "editor" is true whenever the game is run by the editor's own program, including
	# with F5 and from the command line. Only an exported game goes further.
	if OS.has_feature("editor"):
		return
	_path = _find_tracker()
	if _path == "":
		print("No packaged tracker found. Start the tracker yourself.")
		return
	print("Found tracker %s" % _path)
	status = "starting"
	# The rest happens in _process, a little at a time, so that waiting for a busy port
	# never holds up the game's first pictures.
	set_process(true)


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


func _process(delta: float) -> void:
	if _probe != null:
		_finish_port_check(delta)
		return
	_timer -= delta
	if _timer > 0.0:
		return
	_timer = CHECK_SECONDS
	if pid > 0:
		_check_tracker()
	else:
		_begin_port_check()


## Looks whether the tracker this script started is still alive.
func _check_tracker() -> void:
	if OS.is_process_running(pid):
		return
	print("Tracker stopped by itself (process %d)" % pid)
	_kill_leftovers(pid)
	pid = -1
	if restarts >= MAX_RESTARTS:
		print("Tracker has already been restarted %d times, so it is not started again" % restarts)
		status = "stopped"
		set_process(false)
		return
	# The pause keeps a tracker that stops at once from being started many times a second.
	# After it the port is tested like the first time, in case the tracker left a process
	# behind that still holds the port and the camera.
	status = "starting"
	_busy_checks = 0
	_timer = RESTART_WAIT_SECONDS


## Starts a test of whether a program is listening on the tracker's port. The test is a
## connection of the same kind the game itself makes, opened and closed again at once. The
## answer comes within a frame or two, and _finish_port_check collects it.
func _begin_port_check() -> void:
	_probe = StreamPeerTCP.new()
	_probe_age = 0.0
	if _probe.connect_to_host(HOST, PORT) != OK:
		# The connection was refused on the spot, so nothing is listening. Godot prints
		# an error line of its own when that happens, so say that it is harmless.
		print("Port %d is free. The connection error above only means that nothing is listening yet." % PORT)
		_probe = null
		_port_checked(false)


func _finish_port_check(delta: float) -> void:
	_probe_age += delta
	_probe.poll()
	var state := _probe.get_status()
	if state == StreamPeerTCP.STATUS_CONNECTING and _probe_age < PORT_ANSWER_SECONDS:
		return  # no answer yet
	_probe.disconnect_from_host()
	_probe = null
	# Only a refused connection shows that the port is free. No answer at all is counted
	# as in use, because starting a second tracker by mistake is the worse error.
	_port_checked(state != StreamPeerTCP.STATUS_ERROR)


## Gets the answer of each port test. The tests are a second apart, and they are only made
## while this script has no tracker of its own.
##
## A port in use means a tracker is already running, most likely one left over from the
## last time the game was open. That tracker is on its way out: the game it watches
## (--parent-pid) is gone. Starting a second one beside it is what must not happen, as the
## two would share the camera. So:
##   1. The port is tested for 3 seconds. As soon as it is free, a fresh tracker is started.
##   2. If it is still in use after that, no tracker is started and the game uses the one
##      that is there. It may be one a developer started by hand, which is fine.
##   3. The tests carry on once a second all the same. If that tracker ever goes away, the
##      port becomes free and a fresh one is started, so the game is never left with none.
## A tracker that this script did not start is never stopped by it, not even when the
## game quits. The script does not know that tracker's process id, and it may be one
## somebody started on purpose. If it was a leftover, stopping itself is its own job.
func _port_checked(in_use: bool) -> void:
	if not in_use:
		if _using_other:
			print("The tracker that was already running has gone")
		_start_tracker()
		return
	_busy_checks += 1
	if _busy_checks == 1:
		print("Port %d is in use, so a tracker is already running. Waiting up to %d seconds for it to stop."
				% [PORT, PORT_BUSY_CHECKS - 1])
	elif _busy_checks == PORT_BUSY_CHECKS:
		_using_other = true
		status = "running"
		print("Port %d is still in use. No second tracker is started. The game uses the one that is there." % PORT)


func _start_tracker() -> void:
	_using_other = false
	_busy_checks = 0
	# The hand model is switched off in the packaged tracker. It measures the size of
	# each fist, which the punch model no longer uses, and it takes close to half of the
	# time spent on every frame once both hands are in the picture.
	var arguments := PackedStringArray(["--no-hands", "--parent-pid=%d" % OS.get_process_id()])
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--tracker-arg="):
			arguments.append(arg.trim_prefix("--tracker-arg="))
	# On Windows the tracker gets a console window of its own, so a tester can see and
	# report any error it prints.
	pid = OS.create_process(_path, arguments, OS.has_feature("windows"))
	if pid <= 0:
		print("Could not start tracker %s" % _path)
		pid = -1
		status = "stopped"
		set_process(false)
		return
	status = "running"
	if _started_once:
		restarts += 1
		print("Restarted tracker (restart %d of %d, process %d) with arguments: %s"
				% [restarts, MAX_RESTARTS, pid, " ".join(arguments)])
	else:
		print("Started tracker %s (process %d) with arguments: %s" % [_path, pid, " ".join(arguments)])
	_started_once = true


## Stops the tracker this script started. Safe to call more than once: after the first
## time status is "stopped" and nothing more is done.
##
## On macOS and Linux the tracker is first asked to stop (the TERM signal), which gives it
## the chance to let go of the camera and close its log. A tracker that is killed outright
## can leave the camera in a state that spoils the next start. Only if it is still there
## after one second is it killed (the KILL signal, which cannot be refused). The wait ends
## the moment the tracker has gone, so quitting is normally not held up by anything like
## the full second.
##
## On Windows there is no signal to ask with, so the tracker is killed at once, as before.
func _stop() -> void:
	if status == "not packaged" or status == "stopped":
		return
	status = "stopped"
	set_process(false)
	_probe = null
	if pid <= 0:
		if _using_other:
			print("The tracker in use was not started by this game, so it is left running")
		return
	var tracker := pid
	pid = -1
	if not OS.is_process_running(tracker):
		print("Tracker had already stopped (process %d)" % tracker)
		_kill_leftovers(tracker)
	elif OS.has_feature("windows"):
		OS.kill(tracker)
		print("Stopped tracker (process %d)" % tracker)
	elif _ask_to_stop(tracker):
		_kill_leftovers(tracker)
	else:
		# The whole group first, so that nothing the tracker started is left behind, then
		# OS.kill for the tracker itself, which also clears it out of the process table.
		_send_signal("KILL", -tracker)
		OS.kill(tracker)


## Asks the tracker to stop and waits up to one second for it to go. Returns true if it
## went. macOS and Linux only.
func _ask_to_stop(tracker: int) -> bool:
	if not _send_signal("TERM", tracker):
		print("Could not ask tracker to stop (process %d), because /bin/kill did not work. It had to be killed."
				% tracker)
		return false
	print("Asked tracker to stop (process %d)" % tracker)
	var asked_at := Time.get_ticks_msec()
	for _i in STOP_CHECKS:
		OS.delay_msec(STOP_CHECK_MSEC)
		if not OS.is_process_running(tracker):
			print("Tracker stopped %d ms after it was asked" % (Time.get_ticks_msec() - asked_at))
			return true
	print("Tracker was still running after %d ms, so it had to be killed"
			% (Time.get_ticks_msec() - asked_at))
	return false


## Kills any process that a tracker which has gone started and left behind. Such a process
## would live on holding the port and the camera, and the next tracker could not work.
##
## Godot starts the tracker as the leader of a process group of its own, and the group's
## number is the tracker's process id, so the signal goes to that group. Nearly always the
## group is empty by now and this does nothing. Windows has no such groups.
func _kill_leftovers(tracker: int) -> void:
	if not OS.has_feature("windows") and _send_signal("KILL", -tracker):
		print("Killed a process the tracker left behind")


## Sends a signal with the system's "kill" program, because Godot's own OS.kill can only
## send KILL. A target below zero means every process in the group with that number.
## Returns true if the signal was sent to at least one process. macOS and Linux only.
##
## The program is named by its full path on purpose. Some versions of Godot run the
## command through a shell, and a shell has a "kill" of its own that does not understand
## the same arguments everywhere. /bin/kill is the same program either way. If a system
## has no /bin/kill this returns false, and _stop goes straight on to OS.kill.
func _send_signal(signal_name: String, target: int) -> bool:
	var output: Array = []
	# The "--" tells kill that a target starting with a minus sign is not an option.
	# The "true" collects what kill prints instead of showing it. It complains when the
	# group is already empty, which is the normal case and not worth a line on the screen.
	return OS.execute("/bin/kill", ["-" + signal_name, "--", str(target)], output, true) == 0


## The game can end in several ways, and the tracker has to be stopped in each of them:
##   Esc in the game       get_tree().quit(), which ends in _exit_tree below
##   the window's close button, and on macOS Cmd+Q and Quit in the menu or the Dock
##                         NOTIFICATION_WM_CLOSE_REQUEST first, then _exit_tree
##   a crash of the game   NOTIFICATION_CRASH, but only in a debug export. A release
##                         export has no crash handler, so it gives no notice.
## NOTIFICATION_PREDELETE is the last moment this node exists, kept as a safety net.
## A force quit, a kill from the terminal and a crash of a release export give no notice
## at all. For those the tracker watches the game's process itself (--parent-pid).
func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		# A close request only ends the game while auto_accept_quit is on, which is the
		# default. If the game ever asks "really quit?" first, the tracker must stay.
		if get_tree().auto_accept_quit:
			_stop()
	elif what == NOTIFICATION_CRASH or what == NOTIFICATION_PREDELETE:
		_stop()


func _exit_tree() -> void:
	_stop()
