# Contributing to Xianli-32

Use [Issues](https://github.com/linbufan-create/xianli32/issues) for a reproducible bug or a proposed board port. Start with the path you used, the commit, tool versions, commands, expected behavior and the first mismatch. Remove private paths, tokens and device identifiers from logs.

## Send a change

1. Read [AGENTS.md](AGENTS.md) and the relevant [documentation](docs/). Start a topic branch from the latest `main` in your fork or checkout.
2. Keep each change focused. Discuss bus contracts, board replacements and ISA changes before implementing them. Preserve existing tests, frozen snapshots and evidence.
3. For RTL, run `pwsh -NoProfile -File scripts/lint.ps1` and the affected tests. Include a failing case for a bug fix. For the website, follow the [preview and check guide](website/README.md).
4. Review `git diff --check` and the staged files. Open a [pull request](https://github.com/linbufan-create/xianli32/compare) against `main`. Describe the behavior, evidence, limitations and tests you could not run.

## Proposing a board

Identify the device, package, revision, clock source, reset polarity, I/O voltages, memory part and constraints. List tool versions and distinguish simulation, synthesis, place and route, timing and physical observations. Include the exact configuration used for measurements. Mark untested targets as planned. Do not publish generated builds or replace a working board path as part of an exploratory port.

Contributions follow the project's [CERN-OHL-S-2.0 license](LICENSE).
