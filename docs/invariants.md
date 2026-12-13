# Definitions and invariants

These invariants are hard constraints on Monorama. Behavior that violates one is a bug, even if the hardware makes it difficult. The [product requirements](requirements.md) define intended behavior; this document fixes terms and the rules implementations and tests must preserve.

## Terms

- **Starting inventory:** the displays macOS reports after the topology has settled, before an activation changes anything.
- **Trigger set:** the selectors for displays that must be present for automatic activation.
- **Selector:** a rule identifying a display, either by reliable per-unit identity (device selector) or by manufacturer and model (model selector).
- **Named display:** any display referenced by a profile's trigger set, layout, or input actions.
- **Explicit input action:** a profile setting that names a monitor and a requested physical input. Only explicit input actions authorize input writes.
- **Automatic activation:** activation caused by launch, wake, or a settled display change.
- **Manual activation:** activation requested by the user from the menu bar or profile window.
- **Verified:** observed state matches every requested effect.
- **Unverified:** the app cannot establish whether a requested effect occurred.
- **Stale binding:** a target resolved against an earlier inventory that no longer identifies the same physical monitor.

## Invariants

1. **INV-01 — Coordinated operation.** Apply layout and input actions as one activation, ordered to preserve required hardware access; only explicit input actions, including their rollback, may write input state.

2. **INV-02 — Automatic matching is exact.** Automatic activation requires a one-to-one match between trigger selectors and all displays in the starting inventory; the trigger set is a starting condition, not the desired final layout.

3. **INV-03 — Manual activation is bounded.** When the user activates a profile manually, every display named by the profile must be present; extra displays are allowed and left untouched.

4. **INV-04 — Unresolved targets abort.** Before any write, reject activation if a required display is missing or the full assignment cannot identify exactly which monitor receives each change; never write through a stale binding.

5. **INV-05 — Activations are serialized and self-events ignored.** No layout or input mutation may overlap another activation, including recovery; topology events caused by the activation must not trigger another.

6. **INV-06 — Validate before mutate; unknown is not supported.** Validate profile structure, required targets, and known constraints before the first write, and re-check preconditions before later writes.

7. **INV-07 — Failure stops forward progress.** On failure, stop applying the profile and attempt recovery only with known prior state and identifiable targets; report what remains unverified.

8. **INV-08 — Outcomes and recovery are separate.** Report confirmed success only when all requested effects are verified; report activation failure separately from recovery status; unverified is not success.

9. **INV-09 — Capture and editing never mutate.** They may read monitor state, including current input, but must not change layout or input state.

10. **INV-10 — Identity is explicit.** Device selectors require reliable per-unit identity and never persist live display IDs; model selectors are explicit user opt-in and never substitute for a failed device match.

11. **INV-11 — Persistence is non-destructive.** A missing store loads as empty; corrupt or newer data is reported and never overwritten; profile writes are atomic; imports never overwrite existing profile IDs.

## Application

- If a platform or hardware path cannot satisfy an invariant, narrow the supported behavior instead of weakening the invariant.
- Unknown capability is not support. Verified support claims require evidence from the tested monitor and connection path.
- Automated test cases and hardware checks cite the invariant IDs they cover.
- These invariants do not decide priority when multiple profiles match or policy when a monitor's current input is unreadable.
