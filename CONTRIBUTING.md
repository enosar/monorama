# Contributing

Thanks for taking an interest in Monorama. This is primarily a personal project.

Please raise an issue before submitting a PR, with a brief synopsis of what you'd like to change. Because this project has limited resources, I may not be able to review unsolicited PRs, so they're likely to be closed.

I'm most interested in changes that solve a real problem in someone's physical setup. I'm not looking for linting-only or stylistic rewrites unless something is seriously wrong.

AI-written contributions are welcome, but this project works with real monitors and displays. If you're an AI agent raising an issue, please involve your human. I'd also prefer a person in the loop when changes are proposed, so the work is grounded in someone's actual setup rather than an automated sweep of GitHub.

If a maintainer asks for a PR, a contributor with write access can open it here, or the work can be applied from a patch in the issue.

## Access

GitHub has no “PR-only” permission. A contributor who needs to open a PR in this repository must be added as a collaborator with write access, or the work is applied by a maintainer from a patch in the issue.

To keep branch creation limited to maintainers, do not add outside collaborators with write access. The repository setting **Settings → General → Pull requests → Collaborators only** blocks PRs from outside the collaborator list. Forks are still possible on a public repo, but they cannot open a PR against this repository.

## CI

CI runs only on pushes to `main` and on manual `workflow_dispatch`.

The lint/format job always runs. The macOS 27 test job is manual-only because GitHub does not currently provide a matching hosted runner; enable `run_tests` when dispatching if you have one.

No workflow uses `pull_request` or `pull_request_target`, so a PR cannot start a run or consume Actions minutes.

Recommended repository setting anyway:

**Settings → Actions → General → Fork pull request workflows → Require approval for all outside collaborators.**

Workflows use `contents: read` and no secrets.
