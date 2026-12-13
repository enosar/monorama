# 05 — Menu bar, visual editor, and build evidence

**Deliverable:** The complete menu bar workflow with verified build and test evidence.

- Expose named profiles, manual activation, and profile management in the menu bar. Use the coordinator for all writes. Show in-progress state, prevent duplicate submissions, and surface conflicts and recovery outcomes without requiring console output.
- Provide a `monorama` CLI that lists profiles and activates one by name or identifier through the running app. The CLI must not write displays or monitor inputs directly.
- Capture the current layout into an editable draft. Provide a visual display canvas for placement, primary display selection, and a way to edit resolution, scaling, rotation, refresh rate, and mirroring. Validate and surface unavailable settings. Cancelling or editing a draft must not change the live layout or monitor inputs; capture may read input state.
- Keep trigger selectors, target layout, and optional input actions separately editable. Provide device matching by default and model matching as an explicit choice. Make it clear that configuring an input action may change which displays remain available to the Mac. Save changes through the local store.
- Present failure and recovery status in user-facing language, with a manual step when the app cannot restore a monitor. Document that Monorama runs only on the Mac and does not coordinate with other machines.
- Document verified compatibility, limitations, and manual recovery guidance separately from requirements. Do not publish a release as part of implementation without authorization.

**Done when:** The full capture → edit → save → relaunch → apply path passes [L01–L04](../testing/automated.md#layout-and-ui), and the [hardware checks](../testing/hardware.md) have recorded results for the support that is claimed.
