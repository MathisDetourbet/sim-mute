# sim-mute

Mute iOS simulators from the command line.

`sim-mute` sends the audio output of booted simulators to a silent device on the Mac ([BlackHole](https://github.com/ExistentialAudio/BlackHole)), so that UI tests running in the background make no sound. The simulator keeps playing: only the place where the Mac plays it changes.

## Why

- `simctl` has no audio command.
- The volume stored in the simulator's `audiosettings.plist` is reset at each boot.
- The Simulator app has an "I/O > Audio Output" menu, which a script cannot use.

`sim-mute` makes the call behind that menu.

## Requirements

- macOS with Xcode. Tested with Xcode 27.3 on macOS 26.7.
- A BlackHole audio device, for example `brew install blackhole-2ch`. The first device whose UID starts with `BlackHole` is used. Tested with BlackHole 16ch only.

## Install

```sh
git clone https://github.com/MathisDetourbet/sim-mute.git
cd sim-mute
make install                    # builds, then copies to ~/.local/bin
make install PREFIX=/usr/local  # or anywhere else
```

## Usage

```sh
sim-mute                  # mute every booted simulator
sim-mute <udid> ...       # mute these simulators
sim-mute --unmute [udid]  # follow the Mac's default output again
sim-mute --status         # where each booted simulator's output goes
```

Each simulator gets one line:

```
iPhone 18 Pro (3F2A9C1E-7B4D-4E6A-9D10-5C8E2B7A4F61): output -> BlackHole16ch_UID
```

The route is lost when the simulator reboots, so mute after each boot:

```sh
xcrun simctl boot "$UDID"
xcrun simctl bootstatus "$UDID"
sim-mute "$UDID"
xcodebuild test -destination "platform=iOS Simulator,id=$UDID" ...
```

Exit status: `0` when every targeted simulator ends on the wanted output, `1` when one does not or when none of the given UDIDs is booted, `2` for an unknown option.

`xcrun simctl io <udid> enumerate` shows the same route (`Guest Audio Output -> Host Audio Device #BlackHole16ch_UID`).

## How it works

`sim-mute` loads the private CoreSimulator framework, finds the audio port of each booted device, and calls `routeGuestDeviceScope:toHostDeviceUID:completionQueue:completionHandler:` with the output scope and the CoreAudio UID of the BlackHole device. `--unmute` routes back to the Mac's default output.

This is a private, undocumented API: it can change or disappear with any Xcode update.

## Limits

- The route does not survive a reboot of the simulator.
- Only booted simulators are touched. A simulator booted later, by Xcode for instance, is not muted until `sim-mute` runs again.
- Not settled: an `AVPlayer` video was once seen never starting on a simulator routed to BlackHole 16ch, which made UI tests time out. Whether the route is the cause has not been established. If playback stalls in your tests, compare with `sim-mute --unmute`.

## License

MIT, see [LICENSE](LICENSE).
