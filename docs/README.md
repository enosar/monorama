# Project documentation

- [Product requirements](requirements.md) — v1 scope, behavior, acceptance criteria, and open decisions for the Swift macOS menu bar app.
- [Definitions and invariants](invariants.md) — terms and hard constraints that implementations and tests must preserve.
- [Security](security.md) — local control-socket protections, limitations, and rejected client-authentication options.
- [Implementation roadmap](implementation/README.md) — work packages, prerequisites, and decisions that block release behavior.
- [Automated test cases](testing/automated.md) — fixtures, invariant tags, actions, and expected outcomes for unit, integration, and UI tests.
- [Hardware validation and build checks](testing/hardware.md) — manual test procedures and a template for recording results.

The requirements are the source of truth for intended behavior. The invariants are hard constraints that implementations and tests must preserve. The roadmap proposes implementation boundaries; the hardware plan records how to verify support, not what hardware already works.
