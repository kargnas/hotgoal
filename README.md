# Hot Goal for Mac

Native macOS menu-bar utility that automatically adjusts fan speed to maintain a temperature you choose.

[**Download the latest direct release →**](https://github.com/kargnas/hotgoal/releases/latest)

[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-111827?logo=apple)](https://www.apple.com/macos/)
[![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)](Package.swift)
[![GPL-3.0-only](https://img.shields.io/badge/license-GPL--3.0--only-2563eb)](LICENSE)

<p align="center">
  <img height="300" alt="Hot Goal target-temperature control" src="docs/hotgoal.gif" />
</p>

## Maintain a target temperature

Choose **Maintain Target Temperature** from the menu and select 40–85 °C in 5 °C steps. The privileged helper reads the CPU temperature every second and adjusts each fan's existing SMC target to bring the latest 10-sample average toward your selection. Switching between targets keeps the samples already collected, so a new target takes effect immediately.

On Apple Silicon, the CPU temperature is the CPU die average that the SMC firmware computes (`TCMb`), and the hottest point on the die (`TCMz`, where the chip reports it) feeds the safety override. Both keys come from the firmware, so every M-series generation reads the same way without a per-chip sensor list. Intel Macs average the CPU core sensors. The menu bar, the temperature log, and the target all use the same CPU temperature.

The feedback loop fades the fans in slowly and quiets them quickly:

- Above the target, it requests 10 additional RPM per degree of error.
- Below the target, it requests fewer RPM in proportion to the squared error: 10 RPM at 1 °C below, 40 RPM at 2 °C, and 250 RPM at 5 °C. Small steps near the target keep the fans from repeatedly dropping to minimum and spinning back up, and large steps after a load ends slow them down quickly.
- A separate stabilizer limits how fast the fans get louder, measured in noise rather than raw RPM. Using the fan law (noise changes by about 50·log10 of the speed ratio), fans get louder by at most 0.5 dB per second, about a minute from minimum to maximum. A lower speed applies on the same one-second tick, so the fans go quiet as soon as the loop asks for it.
- Inside a ±0.5 °C deadband, it holds the current target to avoid fan hunting.
- When the CPU temperature reaches 90 °C or the hottest point on the die reaches 105 °C on three consecutive one-second samples, it ramps every fan to the hardware maximum at 3 dB per second, about ten seconds from minimum. A single hot sample does not trigger the override.

The signed privileged helper remains the source of truth and reapplies manual fan targets after sleep or an SMC reset. When temperature or fan readings fail for a moment, as they can while the Mac sleeps or wakes, the helper hands the fans to macOS and resumes your selection on its own once readings return. The first launch after an update restarts the helper so it runs the new build, and the approval carries over without a prompt. Quitting the app or losing the helper connection restores Apple automatic control. Hot Goal remembers your last selection and reapplies it automatically on the next launch; after choosing **System Default**, launches leave macOS in control.

While target-temperature control is active, Hot Goal writes `timestamp,target_celsius,actual_celsius` once per second to daily CSV files in `~/Library/Logs/hotgoal/`. Files whose last sample is older than 72 hours are deleted automatically. Choose **Temperature Log…** to inspect the retained history in a native window.

## Preset fan modes

Presets are available as secondary controls under **Preset Fan Modes**. Only one target-temperature or preset controller can be active at a time.

| Mode | Minimum | Behavior |
|---|---:|---|
| System Default | Apple automatic | Returns every fan to macOS control. |
| Quiet | Hardware minimum | Immediately holds every fan at its hardware minimum. |
| Ultra | Maximum | Runs every fan at 100%. |

Quiet mode is unconditional: it always holds the hardware minimum and never reacts to temperature. The safety override applies only to target-temperature control.

## Live temperature and fan status

| Screen | What it does |
|---|---|
| <img src="docs/menu-bar-combined.png" width="254" alt="Thermometer and smoothed CPU temperature in the macOS menu bar"> | Shows the animated thermometer and a smoothed CPU temperature together. Raw samples remain available in the temperature log. |
| <img src="docs/menu-bar-icon.png" width="350" alt="Thermometer-only menu-bar mode"> | Keeps the menu bar compact while color and mercury level carry the thermal state. |
| <img src="docs/fan-status.png" width="400" alt="Live fan RPM values"> | Reports the current speed of every detected fan. |

The paired-wave animation sends a left mote followed by a right mote after 0.45 seconds, then repeats every 3.6 seconds. Color moves continuously from cool blue at 40 °C through healthy green at 55 °C and yellow at 70 °C to danger red at 85 °C.

## Stack at a glance

| Layer | Tech |
|---|---|
| Menu bar UI | AppKit + Core Animation |
| Temperature and fan sensors | IOKit + AppleSMC |
| Fan control | ServiceManagement + signed privileged XPC helper |
| Automatic updates | Sparkle 2 + EdDSA-signed notarized DMG |
| Build and tests | Swift 6 + Swift Package Manager |

Hot Goal is distributed directly because exact AppleSMC temperature readings and privileged fan control are not available through public sandboxed macOS APIs.

## Install and enable fan control

Download the latest signed DMG from [GitHub Releases](https://github.com/kargnas/hotgoal/releases/latest). Hot Goal requires macOS 14 or later.

1. Open the DMG and drag **Hot Goal.app** into **Applications**.
2. Quit other fan-control applications.
3. Choose **Maintain Target Temperature → Enable Fan Control…**.
4. Approve **Hot Goal.app** in **System Settings → General → Login Items & Extensions**. Hot Goal opens that pane for you and floats a chip under the window showing which switch to turn on; the chip disappears on its own once the approval lands.
5. Hot Goal starts holding 60 °C as soon as the approval lands and confirms it in the same chip. Pick a different target under **Maintain Target Temperature** at any time.

### If target temperatures do not take effect

Quit other fan-control applications, then check the helper state:

```bash
"/Applications/Hot Goal.app/Contents/MacOS/hotgoal" --helper-status
```

If it reports `not registered` or `not found`, request registration directly:

```bash
"/Applications/Hot Goal.app/Contents/MacOS/hotgoal" --register-helper
```

`Operation not permitted` followed by `approval required` means registration is waiting for user approval. Enable **Hot Goal.app** in **System Settings → General → Login Items & Extensions**, then run `--helper-status` again. `Fan helper: enabled` is the ready state. While target-temperature control is active, `--print-fans` reports manual mode and `~/Library/Logs/hotgoal/` receives one CSV sample per second.

## Automatic updates

Release builds check for updates once per day through Sparkle. A downloaded update is verified with Hot Goal's EdDSA key and installed right away, and Hot Goal relaunches itself. macOS drives the fans for about 20 seconds while Hot Goal relaunches and restarts its helper, then your selection resumes. Choose **Check for Updates…** in the status menu to run a manual check at any time.

Development bundles keep automatic checks and installation disabled so a local build is never replaced by a release build. Manual checks remain available in bundled development builds.

## Uninstall

1. Choose **Maintain Target Temperature → Preset Fan Modes → System Default**.
2. Before deleting the app, unregister its helper:

   ```bash
   "/Applications/Hot Goal.app/Contents/MacOS/hotgoal" --unregister-helper
   ```

   If Hot Goal is installed elsewhere, replace `/Applications/Hot Goal.app` with its actual path.
3. Quit Hot Goal and remove **Hot Goal.app**.
4. Delete `~/Library/Logs/hotgoal/` to remove retained CSV history. To clear display preferences too, remove `~/Library/Preferences/as.kargn.hotgoal.plist`.

## Build locally

```bash
git clone https://github.com/kargnas/hotgoal.git
cd hotgoal
./script/build_and_run.sh --verify
```

A local build requires a Developer ID Application or Apple Development signing identity. When a registered helper already exists, the build script unregisters it before replacing the signed app bundle and registers the new helper afterward.

## Verify the build

```text
$ swift test
Executed 28 tests, with 0 failures
```

Licensed under [GPL-3.0-only](LICENSE). MIT notices for Stats, smctl, and MacFanControl remain in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
