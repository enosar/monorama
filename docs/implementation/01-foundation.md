# 01 — Foundation and profiles

**Deliverable:** A buildable Swift macOS app shell and a tested, local profile store. No display writes yet.

- Create the app and test targets with a shared scheme. Document the build and test commands once the project, scheme, and development target are known. Put domain logic in code that can run without AppKit windows or real hardware.
- Model each named profile with a stable ID, trigger selectors, target layout keyed by logical display slots, and optional input actions. Keep the three sections independent: an input-only target may be absent from the final layout. Store individual-device and manufacturer/model selectors distinctly. Use live macOS display IDs only during discovery/application, never as persisted device identity.
- Represent positions in a documented coordinate space, primary display, resolution, scaling, rotation, refresh rate, and mirror groups. Distinguish unknown observed values from explicit user choices. Validate references, mirror membership, and duplicate or conflicting input actions before saving a profile.
- Add a versioned local store with atomic writes. Missing storage is an empty list; invalid or newer data is reported without replacing it. Test using isolated temporary storage, not live user data.
- Define interfaces for inventory/layout, topology events, input control, persistence, and user feedback. Provide fakes that record calls and can emit scripted topology changes and failures. Inject a controllable clock for event tests.

**Done when:** A profile round-trips with every field, broken data isn't overwritten, and tests can exercise services without touching real displays. See [F01–F03](../testing/automated.md#foundation).
