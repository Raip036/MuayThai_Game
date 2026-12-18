#!/bin/sh
# Builds the Mac app in one go: packs the tracker, exports the game, puts the tracker
# inside the app, signs it and zips it. The steps are the ones in docs/build.md.
#
# Run from the repository root, on an Apple Silicon Mac:
#     ./build_mac.sh
# The result is build/macos/MuayThaiSim-macos-arm64.zip, which is the file to send.
#
# If Godot is not in /Applications, say where it is:
#     GODOT=/path/to/Godot.app/Contents/MacOS/Godot ./build_mac.sh
# To use a particular Python (3.10 to 3.12):
#     PYTHON=python3.12 ./build_mac.sh

set -e
cd "$(dirname "$0")"
ROOT=$(pwd)
VENV="$HOME/muaythai-build-venv"
OUT="$ROOT/build/macos"
APP_NAME="MuayThaiSim.app"
ZIP_NAME="MuayThaiSim-macos-arm64.zip"

stop() {
    echo ""
    echo "STOPPED: $1"
    exit 1
}

step() {
    echo ""
    echo "== $1"
}

# ---- Checks before anything is built ----

[ "$(uname -s)" = "Darwin" ] || stop "this script is for a Mac. For Windows see docs/build.md."
[ "$(uname -m)" = "arm64" ] || stop "this Mac is not Apple Silicon. MediaPipe has no package for Intel Macs, so the tracker cannot be built here."

# Find Godot.
if [ -z "$GODOT" ]; then
    for app in /Applications/Godot.app /Applications/Godot*.app "$HOME"/Applications/Godot*.app "$HOME"/Downloads/Godot*.app; do
        if [ -x "$app/Contents/MacOS/Godot" ]; then
            GODOT="$app/Contents/MacOS/Godot"
            break
        fi
    done
fi
[ -n "$GODOT" ] && [ -x "$GODOT" ] || stop "Godot was not found. Run again with GODOT=/path/to/Godot.app/Contents/MacOS/Godot ./build_mac.sh"

# The export templates must be for exactly this version of Godot.
GODOT_VERSION=$("$GODOT" --version 2>/dev/null | tail -1 | sed 's/\.official.*//')
TEMPLATES="$HOME/Library/Application Support/Godot/export_templates/$GODOT_VERSION"
echo "Godot $GODOT_VERSION at $GODOT"
# Newer versions of Godot may keep them somewhere else, so this only warns. If they
# really are missing, the export in step 2 stops and says so.
if [ ! -f "$TEMPLATES/macos.zip" ]; then
    echo "Note: no macOS export template was found in $TEMPLATES"
    echo "      If step 2 fails, open Godot, choose Editor > Manage Export Templates, tick macOS and install."
fi

# Find a Python between 3.10 and 3.12, which is what MediaPipe supports.
if [ -z "$PYTHON" ]; then
    for candidate in python3.12 python3.11 python3.10 python3; do
        if command -v "$candidate" >/dev/null 2>&1; then
            minor=$("$candidate" -c "import sys; print(sys.version_info[1])")
            if [ "$minor" -ge 10 ] && [ "$minor" -le 12 ]; then
                PYTHON="$candidate"
                break
            fi
        fi
    done
fi
[ -n "$PYTHON" ] || stop "no Python 3.10, 3.11 or 3.12 was found. Install one (for example from python.org) or run with PYTHON=/path/to/python3.12 ./build_mac.sh"
echo "Python: $("$PYTHON" --version) ($PYTHON)"

[ -f "$ROOT/tracker/training/punch_model_v6.json" ] || stop "tracker/training/punch_model_v6.json is missing. Run python train.py in the tracker folder first."

# ---- 1. Pack the tracker with PyInstaller ----

step "1 of 4  Packing the tracker (a few minutes the first time)"
cd "$ROOT/tracker"
[ -d "$VENV" ] || "$PYTHON" -m venv "$VENV"
"$VENV/bin/pip" install --quiet --upgrade pip
"$VENV/bin/pip" install --quiet -r requirements.txt pyinstaller==6.22.3
rm -rf build dist
"$VENV/bin/pyinstaller" --noconfirm --log-level WARN tracker.spec
[ -x dist/tracker/tracker ] || stop "PyInstaller did not make tracker/dist/tracker/tracker."
./dist/tracker/tracker --help >/dev/null || stop "the packed tracker does not start. Run tracker/dist/tracker/tracker --help to see why."
echo "Tracker packed: $(du -sh dist/tracker | cut -f1)"
# These should match what  pip list  shows where you normally run  python tracker.py.
"$VENV/bin/python" -c "import mediapipe, cv2, numpy; print('Packed with MediaPipe', mediapipe.__version__, 'OpenCV', cv2.__version__, 'NumPy', numpy.__version__)"

# ---- 2. Export the game from Godot ----

step "2 of 4  Exporting the game"
cd "$ROOT"
rm -rf "$OUT"
mkdir -p "$OUT"
"$GODOT" --headless --path godot --import >/dev/null 2>&1 || true
"$GODOT" --headless --path godot --export-release "macOS" "$OUT/MuayThaiSim.zip" 2>&1 | grep -v "^$" | tail -15
[ -f "$OUT/MuayThaiSim.zip" ] || stop "Godot did not write build/macos/MuayThaiSim.zip. The lines above say why. Exporting by hand also works: Project > Export > macOS > Export Project."

# ---- 3. Put the tracker inside the app and sign it ----

step "3 of 4  Putting the tracker inside the app and signing"
cd "$OUT"
ditto -x -k MuayThaiSim.zip .
rm MuayThaiSim.zip
EXPORTED=$(ls -d *.app 2>/dev/null | head -1 || true)
[ -n "$EXPORTED" ] || stop "there is no .app inside the exported zip."
# Godot names the app after the project. Give it the name testers will see.
[ "$EXPORTED" = "$APP_NAME" ] || mv "$EXPORTED" "$APP_NAME"
mkdir -p "$APP_NAME/Contents/Resources/tracker"
ditto "$ROOT/tracker/dist/tracker" "$APP_NAME/Contents/Resources/tracker"
chmod +x "$APP_NAME/Contents/Resources/tracker/tracker"
# Adding files changes the app, so it has to be signed again. "-" is an ad hoc signature:
# free and enough to run on Apple Silicon, but the tester still sees a warning once.
codesign --force --deep --sign - "$APP_NAME"
codesign --verify --deep "$APP_NAME" || stop "the signature did not verify."

# ---- 4. Zip it ----

step "4 of 4  Zipping"
# ditto, not Finder or zip, so the signature survives.
ditto -c -k --keepParent "$APP_NAME" "$ZIP_NAME"

echo ""
echo "Done: build/macos/$ZIP_NAME ($(du -sh "$ZIP_NAME" | cut -f1))"
echo ""
echo "Test it before sending: copy the zip to another folder, unzip it and open the app."
echo "The first time, macOS blocks it: System Settings > Privacy & Security > Open Anyway."
echo "If the figure never appears, look at the newest file in ~/MuayThaiSim/logs."
