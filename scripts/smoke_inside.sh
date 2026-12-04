#!/bin/bash
# Runs inside the Fedora 44 container (see smoke_test.sh). /t/squashfs-root = the extracted AppImage, /out = results.
set -uo pipefail
R=/t/squashfs-root
fail=0
bad() { echo "FAIL: $*"; fail=1; }

echo "== installing a plain desktop's libraries (and Xvfb for the test)"
dnf -y -q install --setopt=install_weak_deps=False \
  xorg-x11-server-Xvfb xwd ImageMagick xdpyinfo \
  mesa-dri-drivers mesa-libGL mesa-libEGL mesa-libgbm libglvnd-gles mesa-vulkan-drivers vulkan-loader \
  libX11 libX11-xcb libXext libXrender libXtst libXi libXrandr libXcursor libXfixes libXcomposite libXdamage \
  libxkbcommon libxkbcommon-x11 libxcb libwayland-client libwayland-cursor libwayland-egl alsa-lib pipewire-libs pipewire libva \
  fontconfig freetype dejavu-sans-fonts file binutils findutils procps-ng unzip >/dev/null || { echo "dnf failed"; exit 1; }

echo "== every bundled program/library finds its libraries"
check_ldd() { # file [extra LD_LIBRARY_PATH]
  local missing
  missing=$(LD_LIBRARY_PATH="$R/usr/lib:$R/usr/lib/glvnd-fallback${2:+:$2}" ldd "$1" 2>&1 | grep -E 'not found|not a dynamic' | grep -v 'not a dynamic' || true)
  [ -z "$missing" ] || bad "$1: $missing"
}
while IFS= read -r f; do
  file -b "$f" | grep -q '^ELF' && check_ldd "$f"
done < <(find "$R/usr/bin" "$R/usr/lib" "$R/usr/plugins" "$R/usr/qml" -type f \( -name '*.so*' -o -perm -u+x \) -not -path "$R/usr/lib/delos/*" -not -path "$R/usr/lib/chiaki-ng/*")
file -b "$R/usr/bin/delos-stream-worker" | grep -q 'ARM aarch64' || bad "worker is not arm64"

# DELOS's natives live inside its jar and are unpacked at run time: unpack them here and check them the same way.
J=/tmp/jarnatives; mkdir -p "$J"
for jar in "$R"/usr/lib/delos/lib/app/*.jar; do
  unzip -qo "$jar" 'native/*' -d "$J" 2>/dev/null || true
done
n=0
for f in $(find "$J" -type f -name '*.so'); do n=$((n+1)); check_ldd "$f" "$(dirname "$f")"; done
[ "$n" -ge 3 ] || bad "only $n DELOS native libraries found in the jars"
for f in "$R"/usr/lib/delos/lib/app/libskiko*.so; do [ -e "$f" ] && check_ldd "$f"; done
# the Java runtime: only the parts a desktop app loads must resolve (libjvm sits in lib/server, found by java itself)
RT="$R/usr/lib/delos/lib/runtime/lib"
for f in libjava.so libawt.so libawt_xawt.so libfontmanager.so libnet.so libnio.so libjsound.so server/libjvm.so; do
  [ -e "$RT/$f" ] && check_ldd "$RT/$f" "$RT:$RT/server"
done
[ "$fail" = 0 ] && echo "all libraries resolve"

echo "== X display"
Xvfb :99 -screen 0 1920x1080x24 -nolisten tcp >/out/xvfb.log 2>&1 &
export DISPLAY=:99
for i in $(seq 50); do xdpyinfo >/dev/null 2>&1 && break; sleep 0.2; done
shot() { xwd -root -silent | magick xwd:- "/out/$1.png" 2>/dev/null; magick "/out/$1.png" -format '%[fx:standard_deviation]' info: 2>/dev/null; }
drawn() { awk -v s="$1" 'BEGIN { exit !(s+0 > 0.02) }'; }

echo "== the streaming worker starts with the bundled Qt (Moonlight's own window, as a load test)"
ls "$R/usr/lib" | grep -iE 'ssl|crypto' | sed 's/^/bundled: /'; ls "$R/usr/plugins/tls" | sed 's/^/tls plugin: /'
readelf -d "$R/usr/plugins/tls/libqopensslbackend.so" | grep -E 'NEEDED|RPATH|RUNPATH'
HOME=/tmp/wh QT_LOGGING_RULES="qt.tlsbackend.*=true;qt.network.ssl*=true" LD_DEBUG=libs LD_DEBUG_OUTPUT=/out/worker-ld \
  "$R/AppRun" --run-worker >/out/worker.log 2>&1 &
wp=$!
sleep 15
s=$(shot worker)
kill -0 "$wp" 2>/dev/null || bad "worker exited early (see worker.log)"
kill "$wp" 2>/dev/null; sleep 1; kill -9 "$wp" 2>/dev/null
cat /out/worker.log | tail -40
cat /out/worker-ld.* 2>/dev/null | grep -iE 'ssl|crypto' | grep -E 'trying|calling init|find library' | head -40
grep -E "is not installed|Could not (find|load) the Qt platform plugin|error while loading shared libraries|failed to load component|QQmlApplicationEngine failed|Failed to create OpenGL|module .* plugin .* not found|Segmentation" /out/worker.log && bad "worker reported errors"
drawn "$s" && echo "worker window drawn (stddev $s)" || bad "worker window looks empty (stddev $s)"

echo "== DELOS starts and draws its library"
mkdir -p /tmp/h
HOME=/tmp/h DELOS_NO_UPDATE=1 DELOS_MAX_CLOCKS=0 "$R/AppRun" &
dp=$!
up=0
for i in $(seq 90); do
  sleep 1
  kill -0 "$dp" 2>/dev/null || break
  if [ "$i" -ge 20 ] && [ $((i % 5)) = 0 ]; then s=$(shot delos); drawn "$s" && up=$((up+1)); [ "$up" -ge 2 ] && break; fi
done
sleep 5; s=$(shot delos)
alive=0; kill -0 "$dp" 2>/dev/null && alive=1
kill -TERM "$dp" 2>/dev/null
for i in $(seq 20); do kill -0 "$dp" 2>/dev/null || break; sleep 0.5; done
pkill -9 -f /usr/lib/delos/ 2>/dev/null
cp /tmp/h/DELOS/launch.log /out/delos.log 2>/dev/null
tail -60 /out/delos.log
[ "$alive" = 1 ] || bad "DELOS exited by itself (see delos.log)"
grep -E "UnsatisfiedLinkError|error while loading shared libraries|Exception in thread \"main\"|SIGSEGV|A fatal error has been detected" /out/delos.log && bad "DELOS reported errors"
drawn "$s" && echo "DELOS window drawn (stddev $s)" || bad "DELOS window looks empty (stddev $s)"
ls -la /tmp/h/.cache/delos/native/* 2>/dev/null | sed 's/^/native cache: /'

echo "== PlayStation Remote Play (chiaki-ng) starts and draws"
HOME=/tmp/ph DELOS_NO_UPDATE=1 DELOS_MAX_CLOCKS=0 "$R/AppRun" --playstation &
pp=$!
sleep 25
s=$(shot playstation)
alive=0; kill -0 "$pp" 2>/dev/null && alive=1
kill -TERM "$pp" 2>/dev/null
for i in $(seq 20); do kill -0 "$pp" 2>/dev/null || break; sleep 0.5; done
pkill -9 -f /usr/lib/chiaki-ng/ 2>/dev/null
cp /tmp/ph/DELOS/launch.log /out/playstation.log 2>/dev/null
tail -40 /out/playstation.log
[ "$alive" = 1 ] || bad "chiaki-ng exited by itself (see playstation.log)"
grep -E "error while loading shared libraries|Could not (find|load) the Qt platform plugin|Segmentation" /out/playstation.log && bad "chiaki-ng reported errors"
drawn "$s" && echo "chiaki-ng window drawn (stddev $s)" || bad "chiaki-ng window looks empty (stddev $s)"

[ "$fail" = 0 ] && echo "SMOKE TEST PASSED" || echo "SMOKE TEST FAILED"
exit "$fail"
