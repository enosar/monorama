# Display Layout Utility — Product Requirements

**Status:** v1 draft. Confirmed scope is below; unresolved product and platform decisions are listed at the end.

## Purpose

A native Swift macOS menu bar utility for saving, editing, and applying named display profiles. It can apply a profile automatically when macOS detects a matching set of displays, or manually from the menu bar. Profiles can also switch physical inputs on supported external monitors over DDC/CI. Changing a physical input and changing the macOS display layout are distinct operations that a profile can apply together as one activation.

## First-release scope

- Menu bar access to manual profile activation and profile management.
- A `monorama` command-line utility that sends list and activation requests to the running app over a user-only local channel.
- Capture the current macOS arrangement, edit it visually, and save named profiles locally across app restarts.
- Apply profiles automatically on app launch, system wake, and display connect or disconnect events.
- Include optional physical input changes in both manual and automatic activations. On failure, attempt to restore the prior state and notify the user.

## Profiles and layout settings

A profile records three things separately:

1. **Trigger display set:** The displays macOS must detect before automatic activation, including the built-in display when detected. This is the *starting* set, not the desired outcome.
2. **Target layout:** Relative positions, primary display, resolution, scaling, rotation, refresh rate, mirroring, or an explicit disabled state. Mirroring records which displays mirror together. Resolution and scaling are distinct settings from the user's perspective even when macOS exposes them as a single display mode.
3. **Optional input actions:** The physical monitor and desired input for each input change. Switching an input can leave a monitor visible to macOS or cause it to disappear, depending on the hardware; neither outcome is assumed universally.

Capture must read the current arrangement and layout settings. The visual editor must let users position displays, choose the primary display, edit the saved display settings, and choose Extend, Mirror, or Disable per display. Show device-dependent options where available and flag unsupported or unavailable values rather than silently replacing them.

Disable stops macOS from driving the display. It is only valid for external displays, cannot be combined with primary or mirror, and must leave at least one active primary display. When a disabled target also carries an input action, the input switch runs before the display is disabled so the DDC path remains available. Re-enabling happens by applying a profile that extends the display again or through System Settings.

## Automatic matching and manual activation

On launch, wake, and plug or unplug, evaluate after the display set settles. An automatic profile matches only when there is a one-to-one match between its trigger selectors and all displays in the observed set. An extra or missing display means no automatic changes. Mirrored displays are still separate devices for matching when macOS identifies them separately.

- **Specific device (default):** Prefer a reliable hardware-derived identity for the individual monitor. Do not rely solely on a transient macOS display ID or silently fall back to model matching if the device cannot be identified reliably.
- **Model (explicit opt-in):** Match by manufacturer and model identifier rather than individual unit, so a compatible monitor of the same model can substitute. Preserve display counts; two selectors still require two monitors.
- **Ambiguity (proposed safe default):** If more than one profile matches, or multiple equivalent monitors could receive different settings or input actions, leave the current state unchanged and surface the conflict rather than guessing. The priority policy is open.

The menu bar must let users choose a profile manually. Manual activation validates that every named target can be identified and is available; unrelated extra displays are allowed and are left untouched. Automatic activation keeps the exact-set rule.

Run one activation at a time. Do not treat display changes caused by applying or reverting a profile as independent triggers for another automatic activation. Re-evaluate genuine external changes after the current operation settles.

## Monitor input switching and failure handling

The app may read a monitor's current input during capture or when preparing to apply an explicit input action for that monitor. It must not write input state unless an explicit input action targets that monitor; matching and layout-only activation never write inputs. If the current input already matches the requested one, do not send a command; report that it was already correct. When the monitor reports a DDC/CI capability string, offer the inputs it advertises instead of only the common presets. Monitors without input-switching support can participate in any layout and do not cause errors unless an input action explicitly targets them.

Validate target identity and known capabilities before making changes. Capture the prior macOS layout and, for each explicit input action, read the target monitor's current input where possible for rollback. Distinguish a monitor that does not support input switching from one whose current input cannot be read; a read failure alone does not establish whether switching is supported. Apply the layout and input actions as one user-visible operation; choose the order based on hardware validation, since switching an input may remove the command path or change the available layout. Verify outcomes where observable and do not present an unverified input change as confirmed.

If any requested change fails, stop applying the profile and attempt to restore the pre-activation layout and any inputs already changed. Notify the user of the failed step and whether restoration was complete, partial, or unverified. If a monitor is no longer reachable or the prior input could not be read, do not promise a full rollback or guess at the previous input; give the user a manual recovery step. A profile with no input actions must work without DDC/CI support.

## Platform and distribution

- Native macOS app written in Swift, with the menu bar as its primary interface.
- **Other machines:** Monorama was originally written for switching between a MacBook and a Linux machine on the same displays.
- Publish source on GitHub. Distribution beyond building from source is undecided; no direct-download package is promised.
- Minimum macOS version is 27.2. CPU architecture support and the signing and notarization approach are not yet decided. Monitor input support must be validated by monitor and connection path before being advertised.

## Acceptance criteria

| Area | Pass condition |
| --- | --- |
| Capture and edit | Capture a supported arrangement, reposition displays and change the primary display in the editor, edit supported mode and mirroring settings, then save. After relaunch, the saved profile retains positions, primary display, resolution, scaling, rotation, refresh rate, and mirroring. |
| Layout application | Applying a saved profile restores its specified layout and mode settings on a supported setup. An unavailable requested mode is reported rather than silently substituted. |
| Disable mode | A profile with an external display set to Disable leaves that target without video, while the remaining active displays keep the requested layout. A disabled built-in display, a disabled primary, or disabled-plus-mirror is rejected. If the target also has an input action, the input switch is attempted first. |
| Automatic activation | Launch, wake, connect, and disconnect each trigger evaluation. With a single exact match, the app applies the profile; with an extra or missing display and no other matching profile, the app makes no changes. |
| Manual activation | With every named target connected plus an unrelated extra display, manual activation applies the profile and leaves the extra display untouched. Automatic activation for the same setup makes no changes. |
| Selectors | Replacing a monitor with another of the same model does not satisfy its device selector but does satisfy its model selector. A set requiring two units of a model does not match one. The app does not send a command to a guessed target when assignments are ambiguous. |
| Input actions | On a verified DDC/CI setup, a manual activation and an automatic activation can each switch the requested input and apply the desired macOS layout. In a mixed setup, only monitors targeted by explicit input actions receive input writes. Capture may read inputs; matching and layout-only activation never write inputs and work with DDC/CI unavailable. |
| Recovery | Simulate an input failure after an earlier change. The app stops, attempts to restore both layout and changed inputs, and reports the result. If the original input is unreachable, the app reports incomplete or unverified recovery and provides a manual step. |
| Event handling | When an input switch causes a display to disappear, or rollback causes it to reappear, those events do not start another automatic activation. |

## Open decisions before implementation

- Is v1 Apple Silicon only or also Intel?
- If a device-specific profile and a model-based profile both match, should the specific one win, or should the user resolve the conflict?
- If an explicit input action targets a monitor that can switch inputs but whose current input is unreadable, should the app block the switch or permit it with limited rollback? Should the answer differ for automatic activation?
- What identity, mode-setting, input-command, and rollback behavior can be verified on the supported hardware and connection paths? Record results separately from product requirements.
