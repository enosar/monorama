# Monorama

Monorama is a menu bar app for macOS. It saves display arrangements as profiles and applies them when the connected displays match. A profile can also switch a monitor's input over DDC/CI.

Monorama was originally written because I switch between my MacBook and a Linux machine on my displays.

## Status: beta

Monorama works on my setup. I haven't tried it on other Macs, monitors, docks, or cables. Expect bugs.

PRs are invite-only. Please raise an issue first with a brief synopsis; a maintainer will grant access if the change is a fit. See [CONTRIBUTING.md](CONTRIBUTING.md) for the access and CI policy.

## What it does

A profile is a configuration of a monitor layout, plus optionally the inputs each monitor should be set to. The layout covers display positions, the main display, resolution and scaling, refresh rate, and mirroring.

Some monitors let you change inputs over DDC/CI, so Monorama can automate that. This is especially useful in multi-monitor setups where you may need to change the input on one or more displays. If you move your laptop to another set of displays and come back to your desk, it can switch each monitor back to the input your Mac needs so you can use it again.

Profiles can be applied from the menu bar, or automatically on launch, wake, and when displays connect or disconnect. Automatic matching requires the connected displays to match the profile exactly.

I've found DDC/CI commands a bit unpredictable in my testing. I added waits between operations and wake commands that help on my setup, but it's likely buggy on other hardware.

## Requirements

Monorama needs macOS 27.2 or later. To build it, use Xcode 27 (I built it with Xcode 27.2). You'll need [XcodeGen](https://github.com/yonaskolb/XcodeGen) if you regenerate the project.

## Compatibility

Monorama is tested on macOS 27.2 only. The minimum build version may be able to be set earlier, but that's untested.

## Downloads

There are no prebuilt binaries. I don't have an Apple code-signing certificate, so for now Monorama is build-from-source only. That may change in the future, but it isn't likely.

## Build

`Monorama.xcodeproj` is generated and checked in. You can open it as is:

```sh
open Monorama.xcodeproj
```

To build or test from the command line:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
xcodebuild -project Monorama.xcodeproj -scheme Monorama \
  -destination 'platform=macOS' build

DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
xcodebuild test -project Monorama.xcodeproj -scheme Monorama \
  -destination 'platform=macOS'
```

If you change the file layout or `project.yml`, regenerate the project:

```sh
xcodegen generate
```

Lint and format checks:

```sh
brew install swiftlint swiftformat
make lint
make format-check
```

`make format` applies SwiftFormat. CI runs the same lint and format checks.

## Usage

1. Launch Monorama, then choose **Show Profiles** from its menu bar item.
2. Capture the current arrangement. Adjust the layout and save the profile.
3. Apply it from the menu bar or the Profiles window.

Monorama saves profiles at `~/Library/Application Support/Monorama/profiles.json`. Use the ⋯ menu in the Profiles window to import or export them. Imports merge; a corrupt or invalid file is rejected and leaves the current library alone.

## CLI

The scheme also builds a `monorama` executable in Xcode's build products directory. Copy it somewhere on your `PATH`, keep the Monorama app running, and use it from a terminal or Stream Deck:

```sh
monorama list
monorama list --json
monorama activate "Desk"
monorama activate --id 4B1D6C2E-8F3A-4A9A-9A5F-7C6A2F3E1D40
```

The CLI only sends requests to the running app over a user-only socket. The app remains responsible for applying layouts and changing monitor inputs. The socket is created with `0600` permissions inside a `0700` directory, and the server rejects connections from other users. This is a user boundary, not a privilege boundary: another process running as the same user can still connect or invoke the CLI. See [Security](docs/security.md) for details. `monorama` exits 0 on success, 1 when activation fails, 2 for usage errors, 3 when the app is not running, and 4 for communication errors.

## Known limitations

- I haven't verified display layouts or input switching on most hardware.
- For DDC/CI, Monorama loads `IOAVService` at runtime. It's private and exported by CoreDisplay/SkyLight/IOKit. Apple can change or remove it.
- Input switching depends on the monitor and how it's connected. Some monitors don't answer DDC at all, especially in deep standby.
- Monorama saves rotation, but the public macOS APIs don't let it change rotation.
- **Disable** uses the public display-configuration API. It hasn't worked reliably on every setup.
- If a display is missing or there's an extra one, the profile won't apply automatically.
- Monorama applies profiles in the background. DDC timeouts and waits for displays to settle can stretch that to several seconds.
- A DDC call that times out cannot be cancelled. A late command may still take effect after Monorama has reported the failure and started recovery.

## Documentation

- [Requirements](docs/requirements.md)
- [Implementation roadmap](docs/implementation/README.md)
- [Automated test cases](docs/testing/automated.md)
- [Hardware validation](docs/testing/hardware.md)
