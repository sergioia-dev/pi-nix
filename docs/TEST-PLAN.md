# Test Plan — Pi-Nix Wrapper Runtime Contract

## Scope

The wrapper script built by `nix/wrapper.nix` runs on every `pi` launch and is
the only real runtime logic in this repo. This plan covers its observable
contract: config installation and stamping, the `~/.pi` link, GC recovery,
extension symlinks, the graphify skill stamp, and the final `exec`.

Non-goals: the Pi TUI/agent/LLM behaviour, graphify's Python build
(`nix build .#graphify` covers it), nixpkgs pinning, and npm dependency
resolution (`nix build .` covers it).

## Test levels

1. **Hermetic checks** (`nix/tests/`, exported as `checks` in `flake.nix`).
   Each check drives the real wrapper script with stub `pi`, `graphify` and
   `bili` packages and a throwaway `$HOME`; no network, no real `~/.pi`, no
   user Python.
   `plan-subagent-check` runs the `local-extensions/plan-subagent` self-check
   (`node --experimental-strip-types check.mjs`): it proves the
   `globalThis.__piPlanSubagentLaunch` hook is registered, that the spawn params
   are shaped as the plan-mode patch and pi-subagents expect (`context: "fresh"`,
   `agent: "worker"`, `cwd`, model `provider/id[:level]`, task header), and that
   the no-plan / pi-subagents-missing / spawn-failure paths notify instead of
   throwing.
2. **Manual live-HOME smoke** (run by a human before releases):
   1. `nix build . && ./result/bin/pi` — TUI starts, `~/.pi` points at
      `~/.local/share/pi-nix`.
   2. Change a setting in `flake.nix`, `nix build .`, relaunch — stamp changes
      and configs are rewritten.
   3. `nix store gc`, relaunch — settings/models/keybindings/plan-mode configs
      are restored.
   4. Remove `~/.pi`, relaunch — link is recreated.
   5. Point `extraExtensions` at an uninitialised submodule, relaunch — the
      `submodule update --init` hint appears.

## Cases

| ID | Check | Precondition | Action | Expected |
|---|---|---|---|---|
| S1 | `wrapper-stamp` | fresh `$HOME` | launch | `settings.json` symlink (target exists), regular `models.json`, `keybindings.json`, `pi-plan-mode.json`, `extensions/subagent/config.json`, `billion-context.json`, `.install-stamp` = current stamp | 
| S2 | `wrapper-stamp` | S1 done | launch again | settings inode and config mtimes unchanged |
| S3 | `wrapper-stamp` | S1 done | launch a wrapper built with a different `configStampValue` | all configs rewritten, stamp updated |
| H1 | `wrapper-home-link` | no `~/.pi` | launch | `~/.pi -> ~/.local/share/pi-nix` |
| H2 | `wrapper-home-link` | real dir at `~/.pi` | launch | dir moved to `~/.pi.bak.1`, link created |
| H3 | `wrapper-home-link` | `~/.pi.bak.1` occupied | launch | dir moved to `~/.pi.bak.2` |
| H4 | `wrapper-home-link` | `~/.pi` is a foreign symlink | launch | symlink moved to `~/.pi.bak.1`, link created |
| H5 | `wrapper-home-link` | correct link | launch | untouched, no backup |
| G1 | `wrapper-gc-recovery` | `settings.json` dangling | launch | all configs present, stamp rewritten, exit 0 |
| G2 | `wrapper-gc-recovery` | `pi-plan-mode.json` deleted | launch | file restored |
| G3 | `wrapper-gc-recovery` | dangling settings + deleted configs | launch | all restored |
| G4 | `wrapper-gc-recovery` | subagent config deleted | launch | file restored |
| E1 | `wrapper-extensions` | fresh | launch | `npm/node_modules` -> store tree |
| E2 | `wrapper-extensions` | foreign / dangling `node_modules` | launch | replaced |
| E3 | `wrapper-extensions` | no git extensions | launch | no `$PI_AGENT_DIR/git` created |
| E4 | `wrapper-extensions` | two git extensions | launch | per-repo symlinks, dangling ones replaced |
| E5 | `wrapper-extensions` | ai-skills | launch | symlink created, stale target replaced |
| E6 | `wrapper-extensions` | `extraExtensions` missing path | launch | "does not exist" warning, no hint, exit 0 |
| E7 | `wrapper-extensions` | empty extension dir | launch | "is empty" + `submodule update --init` hint |
| E8 | `wrapper-extensions` | valid extension dir | launch | no warning |
| F1 | `wrapper-graphify` | fresh | launch | stub called, SKILL.md + stamps written |
| F2 | `wrapper-graphify` | stamps current | launch | install skipped |
| F3 | `wrapper-graphify` | `.graphify_version` drift | launch | reinstall |
| F4 | `wrapper-graphify` | `.graphify-pi-stamp` drift | launch | reinstall |
| F5 | `wrapper-graphify` | install fails | launch | warning on stderr, no stamp, pi still launched |
| X1 | `wrapper-exec` | — | launch with `--flag=value`, `"two words"`, `""` | argv forwarded verbatim, in order |
| X2 | `wrapper-exec` | — | launch with stub exit 0 / 42 | status propagates |
| X3 | `wrapper-exec` | — | launch | `PI_CODING_AGENT_DIR`, `PI_HOME`, `PI_SKIP_VERSION_CHECK`, `BILI_CONFIG_FILE` exported |
| X4 | `wrapper-exec` | — | launch | PATH resolves `graphify`, `python3`, `notify-send`, `bili`, `node` |
| P1 | `plan-subagent-check` | — | run `check.mjs` | all hook cases pass: fresh spawn with model/thinking/cwd and no `sessionName`, warnings on no plan / missing pi-subagents / spawn failure |

## Fixtures and stubs

`nix/checks.nix` builds every fixture inside the Nix store:

- **Stub `pi`** — writes `$@` to `$PI_TEST_ARGV_FILE`, dumps the environment to
  `$PI_TEST_ENV_FILE`, exits `$PI_TEST_EXIT` (default 0).
- **Stub `graphify`** — appends to `$HOME/graphify-calls`, writes
  `SKILL.md` + `.graphify_version` under `$PI_CODING_AGENT_DIR/skills/graphify`,
  fails with `GRAPHIFY_FAIL=1`. Carries `version`, `skillStamp` and
  `pythonShim` so it satisfies every field `nix/wrapper.nix` reads.
- **Stub `bili`** — exists only to appear on PATH.
- **Store trees** — an npm extensions tree with and without git extensions, an
  ai-skills tree, and the three local-extension fixtures (missing, empty,
  valid).
- **Config contents** — fixed single-line JSON strings so checks can diff the
  written files byte for byte.

`nix/wrapper.nix` exposes `graphify` as a function argument (defaulting to the
real build) so the checks can inject the stub; `basePi` was already a
parameter.

## Acceptance criteria

- `nix flake check` is green, including the six `wrapper-*` checks and
  `plan-subagent-check`.
- The suite runs offline and never reads or writes the real `~/.pi`.
- Two consecutive `nix flake check` runs produce identical results.
- `nix build .` still evaluates and builds; `./result/bin/pi --version` still
  starts the wrapper.
- `nix fmt` produces no diff.

## Mutation spot-checks (prove the suite is sensitive)

Delete one thing at a time and confirm the named check fails:

| Mutation | Must fail |
|---|---|
| remove the `pi-plan-mode.json` heredoc from `install_configs()` | `wrapper-gc-recovery`, `wrapper-stamp` |
| drop `exec ... "$@"` from the end of the wrapper | `wrapper-exec` |
| stop feeding `planModeJsonContent` into `configStampValue` | `wrapper-stamp` (S3) |
| replace `ln -sfn "$NPM_TARGET"` with a no-op | `wrapper-extensions` |
| write `${graphify.version}` into `.graphify-pi-stamp` | `wrapper-graphify` |

## Not covered

- Interactive TUI rendering, keybindings, model/provider calls.
- Correctness of the real graphify Python build (its own build-time self-check
  covers the patch set).
- npm lockfile/hash drift (fails at `nix build`).
