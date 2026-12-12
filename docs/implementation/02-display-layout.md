# 02 — macOS display inventory and layout

**Deliverable:** A display adapter that can discover, capture, validate, apply, and observe layouts without using DDC/CI.

- Start with a read-only spike using documented macOS APIs. Examine Core Graphics display enumeration, modes and configuration, and AppKit workspace wake notifications. Verify support per setting, especially rotation, scaling, refresh rate, and mirrored displays; an API being available to read a setting does not imply it can set it.
- Emit inventory snapshots with live handles, built-in status, manufacturer/model information, and device identity where reliable. Measure identity across reconnects and connection paths. Treat missing or duplicate identity data as unresolved, not as permission to fall back to model matching.
- Capture all supported layout values. Normalize representation for comparison, including the distinction between logical and pixel dimensions and the precision reported for refresh rate. Populate supported choices for the editor from actual capabilities. Enumerate mirrored member devices when identifiable, not just desktop surfaces.
- Plan and validate changes before mutating anything. Resolve slots against fresh inventory, reject unavailable requested modes rather than silently substituting, and expose typed outcomes for apply, verification, and restore. Keep a restorable pre-activation snapshot and re-resolve live handles after changes. Do not assume a display can be disabled independently of its physical connection; validate what happens if an input switch leaves it visible.
- Forward launch, wake, and display reconfiguration to the activation layer as signals to refresh inventory, not as instructions to apply a specific profile. Keep adapter callbacks independent of profile selection.

**Done when:** The adapter can capture and reapply a verified supported arrangement, reports limitations explicitly, and supports [L01–L03](../testing/automated.md#layout-and-ui) and [H01–H03](../testing/hardware.md#hardware-cases).
