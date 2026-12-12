# Automated test cases

These are specifications for tests to write, not results. Run pure Swift and fake-backed integration tests in CI; run UI tests with fake adapters and isolated storage. No automated test should change a real layout or send a DDC/CI command. Add stable case IDs to test names or comments and record the project's test command in [milestone 01](../implementation/01-foundation.md) once it exists.

## Fixtures

- `Internal`: built-in display. `Panel A` and `Panel B`: same manufacturer/model, different reliable device identities. `Panel C`: different model, no input support. Include a fixture with absent or duplicate device identifiers.
- Use supported and unsupported mode fixtures, including a scaled mode whose logical and pixel dimensions differ and a layout with a mirror group.
- Record the fake adapters' inputs, outputs, and call order. Script read failures, writes that mutate before returning a timeout, disappearing/reappearing displays, and changed live handles. Advance an injected clock rather than waiting for real sleeps.

## Foundation

| ID | Setup and action | Expected |
| --- | --- | --- |
| F01 | Save and reload a named profile with device and model selectors, all layout fields, a mirror group, and an input target in the trigger but not in the final layout. | Independent sections and values round-trip without persisting transient handles. A missing store loads as empty. |
| F02 | Load corrupt data, then a valid file with a newer schema. Simulate a write failure with an existing valid file. | Errors are surfaced; the original bytes are left intact in each case. |
| F03 | Save drafts with a dangling slot, invalid mirror membership, or conflicting input actions for one target. | Validation identifies each problem and does not replace the saved profile. |
| F04 | Parse DDC/CI capability strings containing `vcp(60(...))`, other VCP blocks, mixed case, `0x` prefixes, malformed tokens, and repeated codes. | Only the advertised input codes are returned, de-duplicated and in order; malformed or absent blocks return an empty list. |
| F05 | Export profiles to a JSON archive, import them into an empty store, then import a corrupt, newer-schema, invalid, or duplicate-ID archive. | Valid archives round-trip and merge without overwriting existing IDs. Invalid archives set a visible error and leave the current library untouched. |
| F06 | Drive `AppModel` with a temp store: capture, save, relaunch, cancel, delete, duplicate, corrupt-load retry, and a second activation while busy. | Stored profiles survive relaunch; cancel leaves saved data unchanged; corrupt loads block saving; a busy second activation is ignored. |

## Layout and UI

| ID | Setup and action | Expected |
| --- | --- | --- |
| L01 | Capture a fake layout, drag displays, change primary display, edit modes and mirroring, and save. Restart with the same test store. | Profile reflects all edits, survives restart, and can be selected from the menu. Capture and editing make no live configuration writes or input queries. |
| L02 | Apply a layout requesting a mode absent from the target's supported modes. | Fails validation with the unsupported setting identified; no substitute is applied and no mutation occurs. |
| L03 | Apply a supported arrangement, including scaled mode, rotation, refresh rate, and mirroring; report the resulting layout from the fake. Repeat with a mismatched observed value. | Verified result only when all observable requested settings agree; mismatch reaches the recovery path. Matching still counts separately identified mirrored devices. |
| L04 | Cancel an edited draft; then simulate a failed activation with incomplete recovery from the menu. | Cancel leaves stored and live state unchanged. Failure is visible outside logs, identifies the failed step, and gives the manual recovery action. |

## Matching and events

| ID | Setup and action | Expected |
| --- | --- | --- |
| M01 | Evaluate a matching set in different enumeration orders; repeat with an extra display, a missing display, and a missing built-in display that the profile requires. | Match is order-independent. Any extra or missing display prevents that automatic activation; no layout or input writes. |
| M02 | Replace Panel A with Panel B. Then try a profile requiring two displays of that model with only one attached. Repeat exact-device matching with changed live handles and then missing reliable identity. | Model selector accepts the replacement; device selector does not. One unit cannot fill two slots. Changing a live handle does not break stable identity, and missing identity does not silently fall back. |
| M03 | Give identical model selectors different actions, then separately supply two matching profiles. | Ambiguous target assignment never sends a command to a guessed device. Competing profiles are surfaced to the policy layer; add a final activation assertion once priority is decided. |
| M04 | Feed launch, wake, connect, and disconnect independently, then emit a burst with incomplete intermediate snapshots. | Each trigger evaluates a fresh settled inventory. Intermediate states do not apply profiles; one stable match triggers one activation. |
| M06 | Two displays report the same vendor/model/serial but have different input actions. | Matching reports ambiguity and no DDC write is sent. |
| M05 | Emit expected disconnect/reconnect callbacks during application and rollback. In a separate run inject an unexpected external change and a manual request while busy. | No activation loop or concurrent writes. Genuine external change is reevaluated after settling. Manual requests do not race an in-flight transaction. |

## Activation and recovery

| ID | Setup and action | Expected |
| --- | --- | --- |
| A01 | Activate a verified-layout fixture with no input actions; make every input adapter operation fail if called. | Layout applies successfully with zero input reads or writes. |
| A02 | With Panel A and Panel C attached, activate a profile that requests an input change only for Panel A. Run manually and automatically. | Only Panel A gets input operations; Panel C participates in the layout without input warnings. Requested final layout is applied even if the switch changes observed topology as expected. |
| A03 | Explicitly target known-unsupported Panel C, then try a target whose identity becomes ambiguous or unavailable after planning. | Report unsupported switching for the first case. In the second, refuse to write to the unresolved target. Neither case writes to a bystander or replacement. |
| A04 | Fail a second input action after the first changed, with prior values available and a layout mutation already made. | Forward execution stops, recoverable state is restored, and failure plus verified recovery is reported. No later forward actions execute. |
| A05 | Return a timeout after a write that may have applied, then make the target unreachable. | Do not retry blindly or claim success. Attempt independent recovery where safe; report partial or unverified recovery and tell the user how to restore manually. |
| A06 | A target is eligible for switching but its current input can't be read; in a separate run a write returns without verifiable confirmation. | Unreadable is distinct from known unsupported. Assert the write decision after policy is agreed; never guess a prior input. An unverifiable write cannot be presented as confirmed. |
| A07 | Every named target is connected along with an unrelated extra display. Activate manually, then evaluate automatically. | Manual activation applies the profile and leaves the extra display untouched. Automatic evaluation makes no changes. |
| A08 | Activate a profile that disables an external target. Repeat with a fake that leaves the display active, and with a target that also has an input action. | The disabled target reports inactive; verification fails if it stays active and rolls back. The input write is recorded before the layout apply. |
| A09 | Activate a profile whose input action already matches the monitor's current input. | No input write is recorded, the activation succeeds, and the report notes that the input was already correct. |
| A10 | Script a write that succeeds but whose read-back is wrong, then a write whose read-back cannot be performed. | A wrong read-back fails and rolls back. An unreadable read-back returns `.unconfirmed`, keeps the write, and surfaces a warning instead of claiming clean success. |
| A11 | Activate a profile with an invalid draft (empty name, duplicate IDs, no primary, all displays disabled). | Validation fails before any display or input call. |

Add policy cases once open decisions are made: manual profile selection with a nonmatching trigger set, precedence between device and model profiles, and unreadable-input behavior for both manual and automatic requests.
