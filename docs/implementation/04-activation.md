# 04 — Matching, activation, and recovery

**Deliverable:** A fake-testable coordinator that owns all changes to display layout and monitor inputs.

## Matching and events

- Implement a pure matcher over profile selectors and a settled inventory. Require equal counts and a one-to-one assignment, not just a match for each selector in isolation. Return distinct outcomes for no match, a unique match, competing profiles, and ambiguous target assignments. Never guess a target for differing actions. Keep the final profile-priority rule behind the decision gate.
- Feed launch, wake, and connect/disconnect signals to the same inventory evaluator; coalesce bursts and read a fresh inventory when stable. Use one serial coordinator for manual and automatic requests. Track expected topology transitions from in-flight changes and reconcile against fresh inventory after settling; don't blindly drop all events occurring during activation. Don't repeatedly apply a profile merely because the app's own changes generated callbacks.

## Activation and recovery

1. **Preflight:** Resolve the targets and check identity, known support, and feasibility. Capture prior layout and current inputs only for explicit input actions. Do not pick a policy for unreadable inputs or manual trigger matching without a decision.
2. **Apply:** Execute a validated sequence determined by platform and hardware evidence, not a universal layout-first or input-first rule. Keep a record of completed or possibly applied changes. Reconcile any expected topology change before continuing; re-resolve live targets after it.
3. **Verify:** Compare observed state against the requested result where possible. Distinguish verified success from uncertainty and mismatches. Report an unexpected topology or a requested setting that cannot be applied; don't silently accept a different layout.
4. **Recover:** On failure, stop forward execution and restore changed or possibly changed inputs with known prior values and restore the layout where possible. Use a safe, validated order; an input may need to come back before a layout can be restored. Continue with independent recovery steps when safe. Never guess a prior input or write to a replacement display. Report the failed step, recovery status, and a manual recovery action when needed.

**Done when:** Tests exercise [M01–M05](../testing/automated.md#matching-and-events) and [A01–A06](../testing/automated.md#activation-and-recovery), including a failure after partial mutation and a user-driven display change during activation.
