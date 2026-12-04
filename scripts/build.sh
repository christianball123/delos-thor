#!/bin/bash
# Builds the DELOS Thor AppImage natively on Linux arm64 (GitHub's ubuntu-24.04-arm runner).
#   scripts/build.sh SOURCE_DIR VERSION OUT_DIR
# SOURCE_DIR: DELOS-linux at a preview tag, with submodules (recursive).
#
# Nothing in DELOS's source is changed. Upstream pins an x86_64 worker by checksum, so on arm64 we build the same
# pinned Moonlight Qt 6.2.0 worker from source (upstream's own script and patch) and skip only that checksum check.
set -euo pipefail
SRC="$(readlink -f "$1")"; VERSION="$2"; OUT="$(mkdir -p "$3" && readlink -f "$3")"
KIT="$(readlink -f "$(dirname "$(readlink -f "$0")")/..")"
WORK="${WORK:-$PWD/work}"; mkdir -p "$WORK"; WORK="$(readlink -f "$WORK")"
DESK="$SRC/linux-desktop"
ARCH="$(uname -m)"
[ "$ARCH" = aarch64 ] || { echo "Build this on arm64 (got $ARCH)" >&2; exit 1; }

# --- 1. the streaming worker (Moonlight Qt 6.2.0 + DELOS's worker patch) -------------------------------------------
echo "== Moonlight Qt streaming worker"
bash "$DESK/native/build-moonlight-worker.sh"
WORKER="$DESK/build/native/delos-stream-worker"
file "$WORKER" | grep -q 'ARM aarch64' || { file "$WORKER"; echo "worker is not arm64" >&2; exit 1; }

# --- 2. DELOS itself: Compose shell, Moonlight core and the JNI adapters --------------------------------------------
echo "== DELOS"
skip=()
for t in $(grep -oE 'register\("verifyPinned[A-Za-z0-9]*Worker"' "$DESK/build.gradle.kts" | cut -d'"' -f2); do
  skip+=(-x "$t")   # the x86_64 checksum pin; the arm64 worker was just built from the same pinned source
done
task=prepareLinuxLauncher
grep -q "\"$task\"" "$DESK/build.gradle.kts" || task=createDistributable
"$DESK/gradlew" --no-daemon --console=plain "${skip[@]}" "$task"

IMG="$(find "$DESK/build/compose/binaries/main/app" -mindepth 1 -maxdepth 1 -type d | head -1)"
[ -n "$IMG" ] || { echo "no app image was produced" >&2; exit 1; }
LAUNCHER="bin/$(basename "$IMG")"
[ -x "$IMG/$LAUNCHER" ] || { echo "no launcher at $IMG/$LAUNCHER" >&2; exit 1; }
NATIVE="$DESK/build/native"
CORE="$SRC/build-linux/core/libmoonlight-common-c.so"
for f in "$NATIVE/libdelos-core-bridge.so" "$NATIVE/libdelos-sdl-controller.so" "$CORE"; do
  file "$f" | grep -q 'ARM aarch64' || { file "$f"; echo "$f is not arm64" >&2; exit 1; }
done
# The JAR must carry the arm64 natives (the resource folder is named linux-x86_64 upstream; it's only a name).
listing="$(for j in "$IMG"/lib/app/*.jar; do unzip -Z1 "$j"; done)"
for n in libdelos-core-bridge.so libdelos-sdl-controller.so libmoonlight-common-c.so delos-stream-worker; do
  grep -q "^native/linux-[^/]*/$n\$" <<<"$listing" || { echo "$n missing from the DELOS jars" >&2; exit 1; }
done

# --- 3. the AppDir: worker + Qt + every library the natives need ---------------------------------------------------
APP="$WORK/AppDir"; rm -rf "$APP"; mkdir -p "$APP/usr/bin" "$APP/usr/lib"
fetch() { [ -x "$WORK/$1" ] || { curl -fsSL -o "$WORK/$1" "$2" && chmod +x "$WORK/$1"; }; }
fetch "linuxdeploy-$ARCH.AppImage" "https://github.com/linuxdeploy/linuxdeploy/releases/download/continuous/linuxdeploy-$ARCH.AppImage"
fetch "linuxdeploy-plugin-qt-$ARCH.AppImage" "https://github.com/linuxdeploy/linuxdeploy-plugin-qt/releases/download/continuous/linuxdeploy-plugin-qt-$ARCH.AppImage"
fetch appimagetool "https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-$ARCH.AppImage"

export APPIMAGE_EXTRACT_AND_RUN=1 PATH="$WORK:$PATH"
export QMAKE="$(command -v qmake6)"
export QML_SOURCES_PATHS="$DESK/native/moonlight-qt/app/gui"
export LD_LIBRARY_PATH="$(dirname "$CORE"):$NATIVE"
"$WORK/linuxdeploy-$ARCH.AppImage" --appdir "$APP" \
  --executable "$WORKER" \
  --library "$CORE" --library "$NATIVE/libdelos-core-bridge.so" --library "$NATIVE/libdelos-sdl-controller.so" \
  --plugin qt
unset LD_LIBRARY_PATH

# Qt's TLS backend: the worker talks HTTPS to the PC; Qt loads it as a plugin, so make sure it's there.
QTPLUG="$(qmake6 -query QT_INSTALL_PLUGINS)"
if [ ! -e "$APP/usr/plugins/tls/libqopensslbackend.so" ] && [ -e "$QTPLUG/tls/libqopensslbackend.so" ]; then
  mkdir -p "$APP/usr/plugins/tls"; cp -L "$QTPLUG/tls/libqopensslbackend.so" "$APP/usr/plugins/tls/"
  patchelf --set-rpath '$ORIGIN/../../lib' "$APP/usr/plugins/tls/libqopensslbackend.so"
fi
# Qt's OpenSSL backend opens libssl/libcrypto at run time (dlopen), so linuxdeploy can't see them: add the pair Qt
# was built against, side by side (a mismatched system libssl next to the bundled libcrypto fails to load).
for so in libssl.so.3 libcrypto.so.3; do
  [ -e "$APP/usr/lib/$so" ] || cp -L "$(ldconfig -p | awk -v n="$so" '$1==n {print $NF; exit}')" "$APP/usr/lib/$so"
  patchelf --set-rpath '$ORIGIN' "$APP/usr/lib/$so"
done
for need in usr/lib/libssl.so.3 usr/lib/libcrypto.so.3 usr/plugins/platforms/libqxcb.so usr/plugins/tls/libqopensslbackend.so usr/qml/QtQuick/Controls/Material usr/bin/qt.conf; do
  [ -e "$APP/$need" ] || { echo "AppDir is missing $need" >&2; find "$APP" -maxdepth 3 | sort | head -80; exit 1; }
done

# libOpenGL (GLVND): used from the system when it has it, this copy is the fallback (AppRun decides).
mkdir -p "$APP/usr/lib/glvnd-fallback"
cp -L "$(ldconfig -p | awk '/libOpenGL\.so\.0 /{print $NF; exit}')" "$APP/usr/lib/glvnd-fallback/libOpenGL.so.0"

# PlayStation Remote Play: chiaki-ng's own arm64 AppImage (newest release), unpacked as it ships.
echo "== chiaki-ng"
CTAG="${CHIAKI_TAG:-$(gh release view -R streetpea/chiaki-ng --json tagName -q .tagName)}"
casset="$(gh release view "$CTAG" -R streetpea/chiaki-ng --json assets -q '.assets[].name' | grep -i appimage | grep -iE 'arm64|aarch64' | grep -viE 'zsync|sha' | head -1)"
[ -n "$casset" ] || { echo "chiaki-ng $CTAG has no arm64 AppImage" >&2; exit 1; }
rm -rf "$WORK/chiaki"; mkdir -p "$WORK/chiaki"
gh release download "$CTAG" -R streetpea/chiaki-ng -p "$casset" -D "$WORK/chiaki"
chmod +x "$WORK/chiaki/$casset"
(cd "$WORK/chiaki" && "./$casset" --appimage-extract >/dev/null)
[ -x "$WORK/chiaki/squashfs-root/AppRun" ] || { echo "chiaki-ng AppImage has no AppRun" >&2; exit 1; }
mv "$WORK/chiaki/squashfs-root" "$APP/usr/lib/chiaki-ng"
echo "$CTAG" > "$APP/usr/lib/chiaki-ng/VERSION.delos"
echo "chiaki-ng $CTAG ($casset)"

# DELOS's own app image (bundled Java runtime + jars) goes in after linuxdeploy so it leaves the JDK alone.
mkdir -p "$APP/usr/lib/delos"
cp -a "$IMG/." "$APP/usr/lib/delos/"
mkdir -p "$APP/usr/share/doc/delos"
cp "$SRC/LICENSE" "$APP/usr/share/doc/delos/DELOS-GPL-3.0.txt"
cp "$DESK/native/moonlight-qt/LICENSE" "$APP/usr/share/doc/delos/Moonlight-Qt-GPL-3.0.txt"
cp "$DESK/native/moonlight-qt-delos-worker.patch" "$APP/usr/share/doc/delos/"
{ echo "DELOS: $(git -C "$SRC" describe --tags --always 2>/dev/null) of https://github.com/DELOS-STREAM/DELOS-linux"
  echo "PlayStation Remote Play: chiaki-ng $CTAG, https://github.com/streetpea/chiaki-ng (AGPL-3.0), unmodified"; } \
  > "$APP/usr/share/doc/delos/SOURCE.txt"

cp "$KIT/appimage/AppRun" "$APP/AppRun"; chmod 755 "$APP/AppRun"
sed -i "s|__BUILD_VERSION__|$VERSION|; s|__REPO__|${GITHUB_REPOSITORY:-christianball123/delos-thor}|; s|__LAUNCHER__|$LAUNCHER|" "$APP/AppRun"
cp "$KIT/appimage/delos.desktop" "$APP/"
cp "$SRC/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png" "$APP/delos.png"; ln -sf delos.png "$APP/.DirIcon"
rm -f "$APP"/usr/share/applications/*.desktop 2>/dev/null || true

# --- 4. the AppImage (static runtime: no libfuse2 needed on the Thor) ----------------------------------------------
ARCH="$ARCH" "$WORK/appimagetool" --comp zstd --no-appstream "$APP" "$OUT/DELOS-aarch64.AppImage"
ls -la "$OUT/DELOS-aarch64.AppImage"
