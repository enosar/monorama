# Coding agent guide

## Scope and behavior

- Start with the [docs index](docs/README.md). Read the [requirements](docs/requirements.md), the [definitions and invariants](docs/invariants.md), and follow the [roadmap's milestone order and prerequisites](docs/implementation/README.md).
- Treat the invariants as hard constraints. If a platform cannot satisfy one, narrow the supported behavior instead of weakening the invariant.
- Follow confirmed requirements. Don't treat draft proposals or open questions as decisions.
- Keep diffs small and focused. Ask the maintainer before changing product scope or hardware support.
- Keep macOS display layout distinct from physical input switching. Only explicit input actions may write monitor inputs over DDC/CI; input reads are allowed during capture and explicit actions.
- Don't assume hardware behaves the same across systems. A workaround for one monitor, dock, cable, or macOS version may not apply elsewhere; keep quirks isolated and documented.
- Expect APIs and behavior to change between macOS releases too. Keep OS-dependent code isolated, and verify each macOS version you claim to support, including releases after macOS 27.2.
- Add or update tests and affected docs when behavior changes; use the [automated test cases](docs/testing/automated.md) as a guide.
- Keep docs and tests generic. No personal paths, hardware serial numbers, or personal workflow details.
- Contributions are issue-first. If you are an AI agent, please ask your human to open the issue.
- If something is uncertain, say so and ask. Don't fill gaps with invented behavior.

## Design

- Follow Apple's Human Interface Guidelines. Prefer standard macOS controls and conventions.
- Keep UI copy and layout simple. Don't repeat the same explanation in several places.
- Put advanced or uncommon options behind a disclosure, menu, or overflow instead of the primary surface.

## Build and verify

- After adding, moving, or removing project files, or changing `project.yml`, run `xcodegen generate` and include the regenerated `Monorama.xcodeproj` changes.
- Run both commands from the repo root for code changes:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
xcodebuild -project Monorama.xcodeproj -scheme Monorama \
  -destination 'platform=macOS' build

DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
xcodebuild test -project Monorama.xcodeproj -scheme Monorama \
  -destination 'platform=macOS'
```

- Report what passed, failed, or wasn't run. Fake-backed tests don't verify hardware.
- Before finishing, run `make lint` and `make format-check`. CI runs the same checks.
- Mark unrun hardware cases as untested. Claim layout or DDC/CI support only for setups verified using the [hardware validation plan](docs/testing/hardware.md); record the monitor and connection path.
