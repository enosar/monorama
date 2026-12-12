# 05 — Menu bar, visual editor, and release

**Deliverable:** The complete menu bar workflow and a verified GitHub direct-download package.

- Expose named profiles, manual activation, and profile management in the menu bar. Use the coordinator for all writes. Show in-progress state, prevent duplicate submissions, and surface conflicts and recovery outcomes without requiring console output.
- Capture the current layout into an editable draft. Provide a visual display canvas for placement, primary display selection, and a way to edit resolution, scaling, rotation, refresh rate, and mirroring. Validate and surface unavailable settings. Cancelling or editing a draft must not change the live layout or read physical inputs.
- Keep trigger selectors, target layout, and optional input actions separately editable. Provide device matching by default and model matching as an explicit choice. Make it clear that configuring an input action may change which displays remain available to the Mac. Save changes through the local store.
- Present failure and recovery status in user-facing language, with a manual step when the app cannot restore a monitor. Document that Monorama runs only on the Mac and does not coordinate with other machines.
- After platform and signing decisions, document the build and packaging commands, test the actual downloadable artifact on the supported platform matrix, and prepare release notes with verified compatibility, limitations, and manual recovery guidance. Store evidence separately from requirements and do not publish a release as part of implementation without authorization.

**Done when:** The full capture → edit → save → relaunch → apply path passes [L01–L04](../testing/automated.md#layout-and-ui), and the [hardware and release checks](../testing/hardware.md) have recorded results.
