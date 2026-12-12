# Implementation roadmap

Read [product requirements](../requirements.md) first. These are work packages, not completed work. The Swift project and test runner now exist; packages 01–05 are implemented in `Monorama/` with a fake-backed automated test suite. Hardware validation remains outstanding.

| Order | Work package | Starts after | Handoff |
| --- | --- | --- | --- |
| 01 | [Foundation and profiles](01-foundation.md) | Start here | Buildable app shell, profile model and store, fake adapters, test command |
| 02 | [macOS display adapter](02-display-layout.md) | Agreed interfaces from 01 | Inventory, event source, layout capture, validation, and application |
| 03 | [Input-control adapter](03-monitor-input.md) | Agreed interfaces from 01; uses display identity from 02 | Scoped input reads and writes, typed outcomes, hardware evidence |
| 04 | [Matching and activation](04-activation.md) | 01; use fakes while 02–03 mature | Exact matcher, serialized activation and recovery, event handling |
| 05 | [Menu bar, editor, and release](05-app-and-release.md) | 01 for shell/editor work; 02–04 for integration | End-to-end app, test evidence, GitHub release checklist |

Start display and input feasibility checks early. Work on pure Swift logic and fake-backed UI need not wait for physical hardware. Do not enable real automatic input writes before validating the activation and recovery path on hardware. Only the Mac under test runs Monorama.

## Decision gates

| Unresolved decision | Gate |
| --- | --- |
| Apple Silicon versus Intel, and signing | Before producing a public release; use a temporary development target only if explicitly labeled. |
| API and connection-path feasibility | Before claiming that any setting, identity, or input action is supported. If a required capability cannot be implemented on a candidate target, report the gap and ask before narrowing scope or adopting a private API or external dependency. |
| Manual trigger matching and multiple-profile priority | Before shipping the corresponding activation behavior. Keep these policies separate from matching and target validation so fakes can exercise either choice. |
| Unreadable current input | Before enabling writes on a path without a readable rollback value; distinguish this from known unsupported switching. |
| Signing and notarization | Before producing a public release; document the agreed approach and resulting install experience. |

## Agent handoff

For each package, report changed files, exact build and test commands, case IDs and results, untested hardware paths, and any open decisions. A fake-backed pass is not hardware evidence. If a task is blocked, land independent work where possible and list what must be resolved next.
