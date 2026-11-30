# Setup: Godot, Quest 3 builds, macOS build

Everything happens on the Mac. No Windows, no PC VR.

## 1. Godot
- `brew install --cask godot` (Godot 4.x stable). Open `game/project.godot`.
- Editor → Editor Settings → Export → Android: set the Android SDK path and Java SDK path below.
- Editor → Manage Export Templates → download for your Godot version.

## 2. Android toolchain (for Quest exports)
- `brew install openjdk@17` (the formula; the Temurin cask needs an admin install) and
  `brew install --cask android-commandlinetools`. JDK home:
  `/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home`.
- `sdkmanager "platform-tools" "build-tools;34.0.0" "platforms;android-34" "cmdline-tools;latest"`
- `adb devices` must list the Quest. Enable Developer Mode in the Meta Horizon app, then accept
  the USB debugging prompt in the headset. For wireless deploys: `adb tcpip 5555` then
  `adb connect <quest-ip>:5555`.

Already done on the development Mac on 2026-11-01: SDK packages, editor settings paths, export templates
4.7.2, and the Gradle build template under `game/android/build` (`.build_version` 4.7.2.stable).

## 3. Godot OpenXR Vendors plugin (Meta)
- Download the release matching your Godot minor version from
  https://github.com/GodotVR/godot_openxr_vendors/releases and unzip into `game/addons/`
  so that `game/addons/godotopenxrvendors/` exists (gitignored). Installed: **5.1.0-stable**
  (requires Godot 4.6+). It is a GDExtension with no plugin.cfg; nothing to enable in Plugins.

## 4. Export presets
Create two presets in Project → Export (they are saved to `game/export_presets.cfg`).

**Quest (Android)**
- Gradle build: on. Architectures: arm64-v8a only. Min SDK 29, Target SDK 32 or higher.
- XR Features → XR Mode: OpenXR. Hand tracking: none. Passthrough: none.
- Plugins → Meta: on. Immersive mode: on. Package: `com.facetbuild.dailydriver`.
- Launcher icon optional. Deploy with `game/tools/quest.sh` (section 5), not the editor's
  one-click deploy: the script copies the wheel calibration into the build first.

**macOS (flat-screen)**
- Default macOS preset. The wheel is read directly through Godot's joypad API; the relay is not
  needed. Godot caps joypads at 10 axes, so if a pedal axis is missing, run the relay locally
  and the input debug scene will show it on the relay side too.

## 5. Every day: wiring in

Nothing has to happen in a particular order.

1. Plug the wheel (pedals come with it) and the shifter into the Mac. Either can be plugged
   in late: the relay re-opens devices whenever the count changes.
2. In a terminal: `cd ~/Code/daily_driver/relay && uv run relay`. It lists the devices it
   sees and keeps running; leave that window open. Ctrl-C stops it.
3. Put the headset on, same Wi-Fi as the Mac, and start Daily Driver from the library. The
   dash says "WHEEL DISCONNECTED" until the first packets arrive, then clears.
4. No USB cable is needed to drive. Plug the headset in only to install a build, pull
   logs or take screenshots; accept the USB debugging prompt if the headset shows one.

After recalibrating the pedals or buttons on the Mac (C on the main menu), run
`game/tools/quest.sh build` then `game/tools/quest.sh install` so the headset gets the new
profile: the build copies `user://input_profile.json` in, and the headset uses that copy
when it has no profile of its own.

## 6. Build, install, run, watch (Phase 4)
```
game/tools/quest.sh            build the apk, install it, start it, show its log
game/tools/quest.sh build      export only, a few minutes (copies the Mac's wheel profile into the build)
game/tools/quest.sh install    install the last apk (needs about 2 GB free on the headset) and start it
game/tools/quest.sh run        start the installed app and show its log
game/tools/quest.sh log        show the log (Ctrl-C to stop); saved to game/export/quest_logs/
game/tools/quest.sh fps        frame-rate summary of the newest saved log (average, lowest, samples under 72, stalls)
game/tools/quest.sh sessions   copy the headset's drive records (rules, lessons, fps) to game/export/quest_sessions/
game/tools/quest.sh report     pull the drive records and print the newest drive's report (frame rate, traffic, bumps, rules)
game/tools/quest.sh mirror     show the headset's view live on the Mac (brew install scrcpy once)
game/tools/quest.sh shot       save a screenshot of the headset's view to game/export/quest_logs/ and open it
game/tools/quest.sh awake      headset acts as if worn (bench tests with it on the desk)
game/tools/quest.sh asleep     undo that
```
The headset needs the USB cable (or `adb connect` over Wi-Fi, section 2) for all of these.
The headset boots straight into the selected city (Bend; the preset's exclude filter
leaves the other cities out of the APK). The log prints `xr: N fps` every 10 s and the same samples go into the drive's session
record on the headset as `xr_fps` events, so no screenshots are needed. If adb
says `unauthorized`, put the headset on and accept the USB debugging prompt.

Phase 4 check: 15 minutes of driving at 72 Hz or better, recenter from the wheel button,
the HUD readable on the dash. The headset asks for 72 Hz (at 80 it averaged 74 fps and
juddered); 90 Hz blanks the view on this Godot (each eye a single flat colour), so leave
`target_refresh_rate` in `game/resources/xr.tres` at 72 or 80.

In the headset the wheel's menu button (or the view button) opens the pause menu on the
dash: the indicator buttons move the cursor, the horn chooses. From there you can start
somewhere else, set a destination, change vehicle or city, and change the traffic.
`game/tools/quest.sh mirror` opens a window on the Mac with the headset's view (one eye,
a second or so behind; install scrcpy once with `brew install scrcpy`, the script hands it
the SDK's adb). The window only appears once the headset shows a picture, so wear the
headset (or run `quest.sh awake`) and keep the USB cable in; it stays on top of other
windows. `quest.sh shot` saves one frame of both eyes. No shifter plugged in: the
menu's "Gear" entry switches between drive and reverse. The dash lists the streets coming
up on your road with their side, so you know what you are about to pass.

When something looks wrong in the headset:
- Blank or stuck view: hold the wheel's menu (or view) button for 3 seconds. The drive
  restarts in the nearest lane, whether or not you can see anything. If the game itself
  has frozen, press the Meta button on the right controller (or look at your palm and
  pinch) and close the app, or run `game/tools/quest.sh run` on the Mac.
- `game/tools/quest.sh log` and read the `xr:` lines: every 10 s one says where the car
  is, whether it is upright, how far the head sits from the driver eye (should be near
  zero after a recenter), and what input the car is getting (`wheel`, `keyboard`, or
  `no input` with the relay's own status in brackets).
- `adb shell screencap -p /sdcard/x.png && adb pull /sdcard/x.png` shows both eyes
  (`quest.sh shot` does the same and opens it).
- A view that freezes and then goes blank for a moment is a stall (a frame that took far
  too long), not the refresh rate: the log says `xr: stall N ms` and `quest.sh fps` counts
  them. Tile loading was the cause until 2026-11-16.
- The headset fell asleep and now every launch is blocked (`Launch is blocked because: a
  Reprojected OS dialog is currently showing`): its lock screen is up. Put it on, or
  `adb shell wm dismiss-keyguard` when it has no PIN.
- Install fails with `INSTALL_FAILED_INSUFFICIENT_STORAGE`: the headset needs about 2 GB
  free. `adb uninstall com.facetbuild.dailydriver` first, or clear out a game.
- The app starts but never appears (logcat says `Launch is blocked because: a Reprojected
  OS dialog is currently showing`): a system dialog is up in the headset. Put it on and
  dismiss it, or `adb shell input keyevent KEYCODE_ENTER` then `KEYCODE_BACK`.
- "WHEEL DISCONNECTED" with the relay running: the headset missed the relay's beacon.
  Its Wi-Fi address goes in `relay/config.toml` under `manual_peers`; restart the relay.
- Bench testing with the headset on the desk: `quest.sh awake` keeps it rendering; the
  app launches on its own once any dialog is gone.

## 7. Windows build (planned, 2026-11-16)
A flat-screen Windows export is wanted so the sim runs on a PC without the Mac. Not
started. Godot's Windows export templates and a `Windows Desktop` preset do the build;
the game would read the wheel directly through Godot's joypad API as the Mac build does,
or the relay (PySDL2, portable) could run on the PC. PC VR streaming is still out of
scope. See the spec's "Hardware and platform".

## 8. Phase 0 checklist
1. Mac: open the project, press Play. Boot picks the input debug scene. Move every control.
   Record axis/button indices for the T248 and TH8A in `CLAUDE.md` under "Hardware".
2. Mac: `cd relay && uv run relay --monitor`. The debug scene's RELAY section should show both
   devices within a second (beacon on udp/47800).
3. Quest: export and deploy. Boot picks the XR smoke scene: floor, cube, status label with
   fps and relay status. Confirm the cube is stable and the axes in the label follow the wheel.
4. Direct USB-C test: plug the T248 into the Quest and watch the Quest's own joypad list in a
   later debug build (`--debug-input` on Android lists local joypads too).

## Wheel not listed by the relay

`uv run relay --list` printing "(no joysticks found)" while `ioreg -p IOUSB -w0 | grep -i
thrustmaster` shows the devices means SDL's backend, not the hardware. Run
`uv run relay --probe-hid`: it asks IOKit directly and prints each joystick-class device and
whether it opens. The relay already disables SDL's MFI backend, which was the cause on macOS 27.
A `kIOReturnNotPermitted` from the probe means the terminal app lacks Input Monitoring.
