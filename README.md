# DELOS for the AYN Thor (ArmadaOS)

Automatic arm64 AppImage builds of [DELOS for Linux](https://github.com/DELOS-STREAM/DELOS-linux), the native Linux
port of the [DELOS](https://github.com/DELOS-STREAM/DELOS-android) game-streaming client, for ArmadaOS on the AYN Thor.
Upstream only ships x86_64; this repo builds the same source for arm64, unchanged.

## Install on the Thor

1. Download `DELOS-aarch64.AppImage` from the newest release here into `/var/home/armada/AppImages/`.
2. `chmod +x DELOS-aarch64.AppImage`
3. Once: `./DELOS-aarch64.AppImage --setup-clocks` (asks for your password once, so max clocks work).
4. Game Mode: Steam → *Add a Non-Steam Game* → pick the AppImage. Keep Steam running so the Thor's built-in
   controller works.
5. On the PC: Sunshine, Apollo or Vibepollo. Pair from DELOS with the PIN.

## What's added

- **PlayStation Remote Play (PS5 / PS4)**: `./DELOS-aarch64.AppImage --playstation` opens the bundled
  [chiaki-ng](https://github.com/streetpea/chiaki-ng) (its official arm64 build, newest release at build time).
  For Game Mode, add the AppImage to Steam a second time and put `--playstation` in its launch options. Register the
  console once in chiaki-ng (PSN sign-in inside chiaki-ng, then the PIN from the PS5's Remote Play settings).

- **Max clocks**: CPU + GPU held at max while DELOS runs, put back when it closes (`DELOS_MAX_CLOCKS=0` to turn off).
- **Updates itself**: each start checks this repo's releases and installs a newer build in place (same file name, so
  Steam shortcuts keep working). `DELOS_NO_UPDATE=1` skips the check.
- **Artwork key**: put your SteamGridDB API key in `~/DELOS/steamgriddb-key.txt` for covers, heroes and logos.
- Everything else is DELOS-linux itself: library, pairing, per-app settings, and streaming through its bundled
  Moonlight Qt worker (H.264 / HEVC, software decoding, or V4L2 hardware decoding where the kernel offers it).

## Not in the Linux port (Android app only)

DELOS's own PlayStation screens (Remote Play here is chiaki-ng instead), DELOS Tide frame generation, the SGSR upscalers, PyroWave, the dual-screen companion and
HDR are features of the Android app; DELOS-linux doesn't have them yet, so this build doesn't either. For those, use
the Android APK on the Thor's Android side.

## How the builds happen

`.github/workflows/build.yml` checks DELOS-linux every 6 hours. For a `preview-N` tag this repo hasn't built yet it:

1. gets that tag's source with its submodules,
2. builds DELOS's pinned Moonlight Qt 6.2.0 worker from source with DELOS's own patch (upstream pins an x86_64 binary
   by checksum; only that checksum check is skipped), then DELOS itself with Gradle (`scripts/build.sh`),
3. adds chiaki-ng's official arm64 AppImage (unpacked) for PlayStation Remote Play, and packs everything (Java runtime, Qt, SDL2, FFmpeg, Opus…) into an AppImage,
4. tests it in a clean Fedora 44 arm64 container: every library resolves, the worker's Qt UI loads, DELOS starts
   and draws its window, and chiaki-ng starts and draws its window (`scripts/smoke_test.sh`; screenshot attached to each release),
5. publishes it as a release here.

If the build or the test fails, nothing is published and the Thor keeps the last good build.
Run it by hand: Actions → *Build DELOS for the AYN Thor* → *Run workflow* (optionally with a tag).

## Files on the Thor

- `~/DELOS/launch.log`: starts, updates, clocks and DELOS's own output.
- `~/.config/delos`, `~/.cache/delos`: DELOS's settings, pairing and artwork.
- Debug the worker on its own: `./DELOS-aarch64.AppImage --run-worker`.
