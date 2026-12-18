# Building a double-click app

How to package the game and the tracker so that a tester opens one thing and needs no Python and no Godot. The [README](../README.md) has the run-from-source steps, which always work and are the fallback.

## Status: read this first

- **Proven on Linux only** (15 December 2026): the tracker was built with PyInstaller from `tracker/tracker.spec`, the game was exported with the Linux preset, the exported game started the packaged tracker, connected to it, and stopped it on quit. The packaged tracker found its models, named a punch from a test video and wrote its log to `~/MuayThaiSim/logs`.
- **The Mac and Windows builds have not been made or tested.** The steps below are the same route with each platform's own tools. Expect to fix something the first time.
- **Mac: Apple Silicon only.** MediaPipe 1.2.3 has no package for Intel Macs (it is published for Apple Silicon Macs, 64-bit Windows and 64-bit Linux), so the tracker cannot be built for them.
- The apps are not signed with a paid developer certificate, so both systems warn the tester the first time (see "What testers see").

## How the pieces fit

```
MuayThaiSim (the exported Godot game)
   tracker_launcher.gd looks for a "tracker" folder, starts tracker/tracker, stops it on quit
tracker/   (made by PyInstaller: dist/tracker)
   tracker or tracker.exe
   _internal/   Python, MediaPipe, OpenCV, models/, training/punch_model_v6.json
```

`godot/tracker_launcher.gd` runs only in an exported game, never from the editor. If it finds no tracker it prints one line and the game works as before with a tracker you start yourself. `tracker/paths.py` is what lets the packaged tracker find `models/` and `training/` inside the bundle.

Build with the same MediaPipe you record and test with. `requirements.txt` pins it for that reason: the first Mac build (17 December 2026) was made with 0.10.32 while the punches had been recorded on 1.2.3, and the packaged tracker took 31 ms a frame against 14 ms from source and named fewer punches. The session logs show both numbers (`fps` and `model_ms`), so compare a packaged run with a source run after every build.

The packaged tracker carries the punch model that was in `tracker/training/` when it was built. Run `python train.py` before building, and build again after recording new punches.

## 1. Build the tracker (on the system it is for)

PyInstaller cannot build for another system: the Windows tracker must be built on Windows and the Mac one on a Mac. Use a clean virtual environment, kept outside the repository, so that only what the tracker needs is packed in. Python 3.10 to 3.12.

Mac:

```
cd tracker
python3 -m venv ~/muaythai-build-venv
source ~/muaythai-build-venv/bin/activate
pip install --upgrade pip
pip install -r requirements.txt pyinstaller==6.22.3
python -c "import cv2, mediapipe; print(cv2.__version__, mediapipe.__version__)"
pyinstaller --noconfirm tracker.spec
./dist/tracker/tracker --help
```

Windows (Command Prompt):

```
cd tracker
py -3.12 -m venv %USERPROFILE%\muaythai-build-venv
%USERPROFILE%\muaythai-build-venv\Scripts\activate
pip install --upgrade pip
pip install -r requirements.txt pyinstaller==6.22.3
pyinstaller --noconfirm tracker.spec
dist\tracker\tracker.exe --help
```

The result is the folder `tracker/dist/tracker` (341 MB on Linux). The last line is a quick check that it starts. If the build complains about two OpenCV packages, keep one: `pip uninstall -y opencv-contrib-python opencv-python` and then `pip install opencv-python`. `tracker/build/` and `tracker/dist/` are in `.gitignore`.

## 2. Export the game from Godot

1. Open the project in Godot. In **Editor > Manage Export Templates**, install the templates. They must be for exactly the same version as the editor (Help > About), or the export fails.
2. **Project > Export**. The presets "Windows Desktop", "macOS" and "Linux" are already there, from `godot/export_presets.cfg`. Tests are left out of the export.
3. Export the one you need. The presets write to `build/windows/MuayThaiSim.exe`, `build/macos/MuayThaiSim.zip` and `build/linux/MuayThaiSim.x86_64` in the repository root.

The Mac preset needs "Import ETC2 ASTC" switched on. That is already set in `project.godot`. Any system can export for any other, so the Mac game can be exported on Windows, but step 3 below needs a Mac.

## 3. Put them together

### Mac

```
cd build/macos
ditto -x -k MuayThaiSim.zip .
APP=$(ls -d *.app | head -1)
mkdir -p "$APP/Contents/Resources/tracker"
ditto ../../tracker/dist/tracker "$APP/Contents/Resources/tracker"
chmod +x "$APP/Contents/Resources/tracker/tracker"
codesign --force --deep --sign - "$APP"
codesign --verify --deep --verbose=2 "$APP"
ditto -c -k --keepParent "$APP" MuayThaiSim-macos-arm64.zip
```

Adding files to the app changes it after Godot made it, so it has to be signed again. `--sign -` is an ad hoc signature: free, no Apple account, and enough for the app to run on Apple Silicon, but not enough to stop the warning. Zip with `ditto`, not Finder or `zip`, so the signature survives. Send `MuayThaiSim-macos-arm64.zip`.

### Windows

Make one folder and zip it:

```
MuayThaiSim\
    MuayThaiSim.exe          from build\windows
    tracker\                 the whole of tracker\dist\tracker
        tracker.exe
        _internal\
    licences\
```

The tester unzips the whole folder and opens `MuayThaiSim.exe`. The tracker opens in a console window of its own, so any error it prints can be read and reported.

### Licences folder

Put the licence texts of what is packed inside in a `licences` folder beside the game: Godot (MIT), MediaPipe and OpenCV (Apache 2.0), NumPy and websockets (BSD). This folder is not in the repository yet. Check each licence yourself before sending the app to anyone.

## What testers see

| System | First run | What to tell them |
| --- | --- | --- |
| Mac | "MuayThaiSim cannot be opened because Apple cannot check it" (Gatekeeper) | Open **System Settings > Privacy & Security**, scroll down, press **Open Anyway**, then open the app again |
| Mac | A request for camera access | Allow it. If there is no request and no figure appears, switch it on in **System Settings > Privacy & Security > Camera** |
| Windows | "Windows protected your PC" (SmartScreen) | Press **More info**, then **Run anyway** |
| Both | The camera window and the game open; the top right of the game shows the tracker's frame rate once connected | Stand back until head and hips are in the picture |

None of this has been seen on a real Mac or Windows machine yet. The wording of the warnings changes between system versions.

## Logs

The packaged tracker writes one CSV per run to `~/MuayThaiSim/logs` (on Windows, `MuayThaiSim\logs` in the user's home folder). Ask a tester for the newest file when something is not detected. Run from source, the logs stay in `tracker/logs/`.

## If the app does not work

Fall back to running from source, which is what has been tested: install Python and Godot, then follow "Setup" and "Run" in the [README](../README.md). A tester can also run the exported game alone and start `python tracker.py` by hand. The game connects to whichever tracker is running.

To pass an option to the packaged tracker, give it after `--` with a prefix, for example `MuayThaiSim.exe -- --tracker-arg=--stance --tracker-arg=southpaw`.
