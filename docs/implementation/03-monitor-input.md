# 03 — Physical monitor input control

**Deliverable:** A separate input adapter that performs DDC/CI operations only for explicit profile actions.

- Evaluate candidate transports and their licensing, API stability, architectural requirements, and connection-path limitations before choosing a backend. Validate input reads, supported input values, writes, and post-switch reachability independently; do not assume support from monitor enumeration or other DDC/CI features.
- Bind each action to an unambiguous physical monitor. Revalidate identity and reachability immediately before a write. Fail without sending a command if the target is gone or ambiguous; never broadcast or probe by writing.
- Expose typed results for known unsupported switching, unreadable input, unavailable path, command failure, and write outcome that cannot be verified. Do not infer that writing is unsupported just because reading fails. Use bounded timeouts; do not blindly retry a write whose result is unknown.
- Read the prior input only for the target of a configured input action when preparing activation. No polling or input queries during inventory, matching, ordinary layout capture, or layout-only activation. Any input verification or restoration must be scoped to monitors involved in that operation.
- Give the activation layer enough information to record a write that may have applied despite an error or timeout. Validate the sequence used for switching and restoring on a real setup: some paths disappear after changing inputs and others stay reachable. Record unsupported and untested paths as such.

**Done when:** Mixed monitor setups never send input calls to untargeted displays, ambiguous targets never receive writes, and at least one candidate path has documented evidence before support is advertised. See [A02–A06](../testing/automated.md#activation-and-recovery) and [H04–H06](../testing/hardware.md#hardware-cases).
