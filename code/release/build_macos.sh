#!/usr/bin/env bash
# Build the Apple Silicon zip from HEAD. The wheel is built from the same
# Instant Meshes gitlink and nested commits as the Windows and Linux builds.
set -euo pipefail
root="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
cd "$root"
[ "$(uname -sm)" = 'Darwin arm64' ] || { echo 'Build on an Apple Silicon Mac.' >&2; exit 1; }
. "$root/tools/environment.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
app="$work/spellcast3d"
mkdir -p "$app" "$root/release"

git archive HEAD -- DEVELOPERS.md README.md 'README - LICENSE.txt' code/LICENSE code/install.py \
    code/requirements-hub.txt code/spellcast code/release/build-constraints.txt models \
    run-browser/run-spellcast3d.sh tools/environment.sh tools/spellcast-internal.sh | tar -x -C "$app"
mkdir -p "$app/code/whl/macos"
git clone --quiet --no-checkout --local "$root" "$work/source"
git -C "$work/source" checkout --quiet --detach "$(git rev-parse HEAD)"
git -C "$work/source" submodule update --init --depth 1 -- code/instant-meshes
# Ship only the model installer from the pinned Pixal3D submodule.
pixal_commit="$(git rev-parse HEAD:code/pixal3d)"
pixal="$root/code/pixal3d"
if ! git -C "$pixal" cat-file -e "$pixal_commit:install.py" 2>/dev/null; then
    pixal="$work/pixal-models"
    git init -q "$pixal"
    git -C "$pixal" fetch -q --filter=blob:none --depth 1 \
        "$(git config -f "$work/source/.gitmodules" submodule.pixal3d.url)" "$pixal_commit"
fi
mkdir -p "$app/code/pixal3d"
git -C "$pixal" show "$pixal_commit:install.py" > "$app/code/pixal3d/install.py"
git -C "$pixal" show "$pixal_commit:LICENSE" > "$app/code/pixal3d/LICENSE"
src="$work/source/code/instant-meshes"
git -C "$src" submodule update --init --depth 1 -- ext/dset ext/pss ext/pcg32
MACOSX_DEPLOYMENT_TARGET=14.0 "$PY" -m pip wheel --no-deps \
    --build-constraint "$app/code/release/build-constraints.txt" \
    -C cmake.define.CMAKE_DISABLE_FIND_PACKAGE_Eigen3=ON -w "$app/code/whl/macos" "$src"
cp "$app/code/spellcast/config-template.ini" "$app/spellcast3d-config.ini"
version="$(cd "$app/code" && "$PY" -B -c 'from spellcast import __version__; print(__version__)')"
archive="spellcast3d-$version-macos-arm64.zip"
(cd "$work" && /usr/bin/zip -qr "$archive" spellcast3d)
/usr/bin/unzip -tq "$work/$archive"
mv "$work/$archive" "$root/release/$archive"
echo "$root/release/$archive"
"$root/code/release/macos/build.sh" "$root/release/$archive"
