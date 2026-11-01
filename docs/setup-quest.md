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

Already done on Mark's Mac on 2026-11-01: SDK packages, editor settings paths, export templates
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
- Plugins → Meta: on. Immersive mode: on. Package: `com.pernotto.benddrive` (or yours).
- Launcher icon optional. Use "One-click deploy" with "Deploy with remote debug" to install.

**macOS (flat-screen)**
- Default macOS preset. The wheel is read directly through Godot's joypad API; the relay is not
  needed. Godot caps joypads at 10 axes, so if a pedal axis is missing, run the relay locally
  and the input debug scene will show it on the relay side too.

## 5. Phase 0 checklist
1. Mac: open the project, press Play. Boot picks the input debug scene. Move every control.
   Record axis/button indices for the T248 and TH8A in `docs/hardware-notes.md`.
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
