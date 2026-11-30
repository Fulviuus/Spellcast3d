#!/bin/bash
# Finder launches the app with a minimal PATH. Use the same Python and Xcode
# environment as the command-line build, and leave the hub as the app's child.
set -e
installation="$1"
resources="$2"
if [ "$3" = managed ]; then
    mkdir -p "$installation"
    /usr/bin/rsync -a "$resources/Runtime/" "$installation/"
fi
. "$installation/tools/environment.sh"
cd "$ROOT/code"
"$PY" install.py --only hub --if-needed || [ -x "$ROOT/code/venvs/hub/bin/python" ]
hub="$ROOT/code/venvs/hub/bin/python"
if [ ! -x "$hub" ]; then exit 1; fi
# An already-running hub announces its URL to this window on the second launch.
exec "$hub" -u -m spellcast --host 127.0.0.1
