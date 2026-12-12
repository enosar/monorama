# Hardware validation and release checks

These checks need a real Mac, monitors, and connection paths. A pass on one path or architecture does not establish support for another. Use a generic setup description and never record unit serial numbers, personal device names, or local script paths.

## Setup and precautions

- Only the Mac under test runs Monorama. An alternate input may be fed by another machine (for example a Linux box); it must not run a second copy of the utility.
- Keep a usable display and access to the monitor's physical input controls. Note the starting arrangement and inputs before any writes. Start with manual activation and a read-only inventory check; only enable automatic input actions after manual switching and recovery are understood.
- Record app build, macOS version, CPU architecture, manufacturer/model, and connection path (direct connection, dock, adapter, or cable type). Rerun per path the release claims to support. Capture a sanitized event trace for identity, input operations, verification, and recovery tests where available.
- Keep **pass**, **fail**, **blocked**, and **not run** separate. For capabilities, distinguish **verified**, **unsupported on this path**, and **unverified**. Restore the original arrangement and inputs after each case before starting the next.

## Hardware cases

| ID | Procedure | Expected evidence |
| --- | --- | --- |
| H01 | Enumerate a built-in and external display, when available. Reconnect the external display and repeat after sleep; test a dock path separately. If available, swap in a second unit of the same model. | Inventory records the same unit consistently where device identity is reliable. A model match accepts the alternate unit; an exact-device match does not. Missing or colliding identity is reported without guessing. |
| H02 | Capture an arrangement, alter it in macOS, and apply the captured profile. Repeat for primary display, positions, resolution, scaling, rotation, refresh rate, and mirror groups supported on the fixture. | Observe and record each value before and after, using macOS and app readback where available. A requested unavailable mode is not silently substituted. Note read-only or unsupported settings separately. |
| H03 | Test launch and wake with the exact set. Connect to reach the matching set, then disconnect to reach the matching set in a separate run. Repeat with extra and missing displays. | Exact set applies the intended profile once after settling. Nonmatching sets cause no changes. Record observed topology and activation count. |
| H04 | On a candidate DDC/CI path, include an untargeted monitor without input support. Capture and apply a layout-only profile, then manually switch a targeted monitor from a known input to another active source. | No input operations during capture or layout-only activation, and no input operations to the untargeted display. For the target, record prior input readability, command result, selected input observed on the monitor, and whether the Mac can still see or control it. |
| H05 | After H04, use a verified path to activate an input-changing profile automatically. Observe topology callbacks; if the monitor remains visible after switching, note whether the requested target layout is feasible. | Correct physical input and macOS layout, no recursive activation. Record whether visibility and control changed independently; report infeasibility instead of claiming a layout was applied. |
| H06 | With manual controls available, use a controlled test build to fail a later step after one real input switch. Test a reachable rollback path and, if reproducible safely, an unreachable one. | Prior input and layout restored where possible. Losing the command path produces honest partial or unverified recovery and a usable manual instruction. A fake-only rollback test does not count here. |
| H07 | On an external display that can be sacrificed, apply a profile with the display set to Disable. Confirm from System Settings and another display that it stops receiving video. Apply a profile that extends it again. Repeat once with an input action on the same target only if a verified DDC path exists. | The display stops driving video and another profile brings it back. Record whether the display remains listed, whether DDC still answered before disable, and how recovery behaved. Never test this on a display you cannot re-enable. |
| H08 | On a DDC/CI-capable monitor, enable input switching for a target and observe the automatic scan. Compare the reported list with the monitor's physical ports and try switching to each advertised input. Repeat on a monitor that does not report a capability string. | Record the raw capability text if capturable, the parsed codes, which codes actually switch, and what fallback appears when no string is reported. Never treat an advertised code as proof that switching works. |
| H09 | Start with the shared monitor showing the other machine's input, so macOS may not enumerate it. Attempt manual activation for a profile that targets it. | Record whether macOS lists the display, whether the DDC path exists, and whether Monorama refuses or writes. The physical result must be confirmed on the monitor. Never enable this automatically. |
| H10 | Monitor standby matrix: DPMS-off before the probe, between the current-input read and the write, and immediately after wake. | Bounded failures, no crash, no retried write. `.unverified` and manual recovery are surfaced. Automatic activation stays blocked. |
| H11 | Dock/replug: inventory and DDC through a dock; unplug during the settle delay and during a DDC write; reconnect. | One bounded activation failure, a report naming the missing display, no activation loop, no crash. Note whether DDC survives the dock path. |
| H12 | Mirror source/secondary round-trip with a real mirror pair. Record origins, primary reports, and mirror relationships before and after reapply. | The chosen source survives, the secondary follows it, and verification does not misfire on the shared origin. |


## Release checks

1. Verify that the release artifact launches from a fresh download on each supported macOS/architecture combination using the documented signing, notarization, and install flow.
2. From that artifact, open the menu bar, capture/edit/save a profile, quit and reopen, apply manually, and validate one automatic layout trigger. Run input cases separately on paths advertised as supported.
3. Verify that release notes distinguish layout from input support, document recovery and known limitations, and state the tested hardware and support boundaries.

## Result template

| Build / macOS / architecture | Monitor model / connection path | Case ID | Status | Expected vs. observed / evidence | Recovery or limitations |
| --- | --- | --- | --- | --- | --- |
| — | — | — | Not run | — | — |

No hardware compatibility has been verified by this document.
