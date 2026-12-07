{
  pkgs,
  basePi,
  settingsJson,
  allExtensions,
  configStampValue,
  modelsJsonContent,
  keybindingsJsonContent,
  planModeJsonContent,
  subagentsJsonContent,
  billionContextJsonContent,
  bili,
  aiSkillsSrc,
  extraExtensions ? [ ],
  # Injectable so the checks (see ./checks.nix) can drive the runtime contract
  # with a stub instead of the real Python build.
  graphify ? import ./graphify.nix {
    inherit pkgs;
    lib = pkgs.lib;
  },
}:
pkgs.writeShellScriptBin "pi" ''
    set -e

    PI_PARENT="$HOME/.local/share/pi-nix"
    PI_AGENT_DIR="$PI_PARENT/agent"
    export PI_CODING_AGENT_DIR="$PI_AGENT_DIR"
    export PI_HOME="$PI_AGENT_DIR"
    export PI_SKIP_VERSION_CHECK=1
    # `graphify.pythonShim` puts python/python3 on PATH for the fallback probes
    # in graphify's own skill (SKILL.md Step 1) and its git hooks
    # (graphify/hooks.py _PYTHON_DETECT). Both end in a bare `python3`, and NixOS
    # has no ambient Python, so without it those probes die with "command not
    # found" even though the launcher's own shebang resolves fine.
    #
    # `libnotify` supplies `notify-send`, which is the only backend
    # node-notifier uses on Linux. @raidou/pi-notify resolves the notifier
    # with `which.sync("notify-send")` and swallows the resulting error, so
    # without it on PATH desktop notifications fail silently. NixOS has no
    # ambient libnotify, hence the explicit entry.
    # `bili` is the billion-context CLI (see nix/bili.nix); its entry point is
    # already built into the npm extensions tree, this just puts it on PATH.
    # `opencode` is the CLI pi-opencode-cli-bridge spawns as `opencode`; without
    # it on PATH the bridge refuses to start with "spawn opencode ENOENT".
    export PATH="${
      pkgs.lib.makeBinPath [
        pkgs.nodejs
        pkgs.libnotify
        pkgs.opencode
        graphify
        graphify.pythonShim
        bili
      ]
    }:$PATH"

    mkdir -p "$PI_AGENT_DIR"
    # bili (billion-context) config: rewrite every launch (tiny file, never a store
    # symlink, so nothing to GC). `pi.subagents` here is what decides whether bili's
    # acp_delegate registers alongside pi-subagents or stands down.
    export BILI_CONFIG_FILE="$PI_AGENT_DIR/billion-context.json"
    cat > "$BILI_CONFIG_FILE" << 'PI_BILI_EOF'
  ${billionContextJsonContent}
  PI_BILI_EOF

    # ---- Local extension sanity check ----
    # Flake evaluation is pure, so builtins.pathExists on a path outside the
    # flake source always reports false; the check has to happen here, at
    # launch, where the real filesystem is visible.
    for ext in ${pkgs.lib.escapeShellArgs extraExtensions}; do
      if ! test -d "$ext"; then
        echo "pi: warning: local extension path does not exist: $ext" >&2
      elif ! test -f "$ext/index.ts" && ! test -f "$ext/package.json"; then
        echo "pi: warning: local extension $ext is empty (uninitialised submodule?); pi-nvim session detection will not work" >&2
        echo "pi: hint: git -C $(dirname "$(dirname "$ext")") submodule update --init" >&2
      fi
    done

    # Ensure ~/.pi symlink points to parent
    if ! test -L "$HOME/.pi" || test "$(readlink "$HOME/.pi")" != "$PI_PARENT"; then
      if test -e "$HOME/.pi" || test -L "$HOME/.pi"; then
        n=1; while test -e "$HOME/.pi.bak.$n"; do n=$((n+1)); done
        mv "$HOME/.pi" "$HOME/.pi.bak.$n"
      fi
      ln -s "$PI_PARENT" "$HOME/.pi"
    fi

    # ---- Config install ----
    # Both "the stamp changed" and "the store path was GC'd" funnel through
    # install_configs(), so the two paths cannot drift apart again.
    INSTALL_STAMP="$PI_AGENT_DIR/.install-stamp"
    DESIRED_STAMP="${configStampValue}"

    install_configs() {
      rm -f "$PI_AGENT_DIR/settings.json" "$PI_AGENT_DIR/models.json" \
        "$PI_AGENT_DIR/keybindings.json" "$PI_AGENT_DIR/pi-plan-mode.json"

      ln -sfn ${settingsJson} "$PI_AGENT_DIR/settings.json"

      cat > "$PI_AGENT_DIR/models.json" << 'PI_MODELS_EOF'
  ${modelsJsonContent}
  PI_MODELS_EOF
      cat > "$PI_AGENT_DIR/keybindings.json" << 'PI_KEYS_EOF'
  ${keybindingsJsonContent}
  PI_KEYS_EOF
      cat > "$PI_AGENT_DIR/pi-plan-mode.json" << 'PI_PLAN_EOF'
  ${planModeJsonContent}
  PI_PLAN_EOF
      mkdir -p "$PI_AGENT_DIR/extensions/subagent"
      cat > "$PI_AGENT_DIR/extensions/subagent/config.json" << 'PI_SUBAGENTS_EOF'
  ${subagentsJsonContent}
  PI_SUBAGENTS_EOF

      echo "$DESIRED_STAMP" > "$INSTALL_STAMP"
    }

    # A store symlink whose target was garbage-collected counts as missing.
    configs_intact() {
      for _cfg in settings.json models.json keybindings.json pi-plan-mode.json; do
        _f="$PI_AGENT_DIR/$_cfg"
        if test -L "$_f"; then
          test -e "$_f" || return 1
        else
          test -f "$_f" || return 1
        fi
      done
      test -f "$PI_AGENT_DIR/extensions/subagent/config.json"
    }

    if [ "$(cat "$INSTALL_STAMP" 2>/dev/null)" != "$DESIRED_STAMP" ] || ! configs_intact; then
      install_configs
    fi

    # ---- npm extensions ----
    PI_NPM_DIR="$PI_AGENT_DIR/npm"
    mkdir -p "$PI_NPM_DIR"
    NPM_TARGET="${allExtensions}/node_modules"
    CURRENT="$(test -L "$PI_NPM_DIR/node_modules" && readlink "$PI_NPM_DIR/node_modules" || true)"
    # Replace any stale symlink, real (npm-installed) dir, or GC'd target with
    # the store-backed symlink so pi uses the pre-built packages offline.
    if [ "$CURRENT" != "$NPM_TARGET" ] || { [ -n "$CURRENT" ] && ! test -e "$CURRENT"; }; then
      rm -rf "$PI_NPM_DIR/node_modules"
      ln -s "$NPM_TARGET" "$PI_NPM_DIR/node_modules"
    fi

    # ---- Git extensions (generic walk of all subdirs) ----
    PI_GIT_BASE="$PI_AGENT_DIR/git/github.com"
    if [ -d "${allExtensions}/git/github.com" ]; then
      for owner_dir in "${allExtensions}/git/github.com"/*/; do
        [ -d "$owner_dir" ] || break
        owner="$(basename "$owner_dir")"
        for repo_dir in "$owner_dir"*/; do
          [ -d "$repo_dir" ] || break
          repo="$(basename "$repo_dir")"
          mkdir -p "$PI_GIT_BASE/$owner"
          GIT_TARGET="${allExtensions}/git/github.com/$owner/$repo"
          CURRENT_GIT="$(test -L "$PI_GIT_BASE/$owner/$repo" && readlink "$PI_GIT_BASE/$owner/$repo" || true)"
          if [ "$CURRENT_GIT" != "$GIT_TARGET" ] || { [ -n "$CURRENT_GIT" ] && ! test -e "$CURRENT_GIT"; }; then
            ln -sfn "$GIT_TARGET" "$PI_GIT_BASE/$owner/$repo"
          fi
        done
      done
    fi

    # ---- ai-skills integration ----
    # The skills tree is content-addressed in the Nix store (with all git
    # submodules), so we just symlink it into the agent runtime dir. The
    # path is also already in settings.json (built at eval time), so no
    # runtime mutation of settings.json is needed.
    AI_SKILLS_AGENT="$PI_AGENT_DIR/skills/ai-skills"
    mkdir -p "$PI_AGENT_DIR/skills"
    if [ ! -L "$AI_SKILLS_AGENT" ] || [ "$(readlink "$AI_SKILLS_AGENT")" != "${aiSkillsSrc}" ]; then
      ln -sfn "${aiSkillsSrc}" "$AI_SKILLS_AGENT"
    fi

    # ---- graphify pi skill ----
    # graphify ships its own pi skill (SKILL.md + references/). Install it into
    # the agent skills dir so pi loads it natively as a user skill, instead of
    # pulling it from the graphify-pi npm extension.
    #
    # Two stamps, deliberately kept apart:
    #
    #   .graphify_version    (beside SKILL.md, graphify's own file) holds the
    #                        bare package version. Upstream compares it to
    #                        __version__ on every run and warns "skill is from X,
    #                        package is Y" when they differ, so our composite
    #                        stamp must never be written there.
    #   .graphify-pi-stamp    (ours, next to the skills dir) holds
    #                        version-pi-nix.revision, so a patch-only change can
    #                        force a reinstall without lying about the version.
    GRAPHIFY_SKILL_DIR="$PI_AGENT_DIR/skills/graphify"
    GRAPHIFY_SKILL_STAMP="$PI_AGENT_DIR/.graphify-pi-stamp"
    if [ "$(cat "$GRAPHIFY_SKILL_STAMP" 2>/dev/null)" != "${graphify.skillStamp}" ] \
      || [ ! -e "$GRAPHIFY_SKILL_DIR/SKILL.md" ] \
      || [ "$(cat "$GRAPHIFY_SKILL_DIR/.graphify_version" 2>/dev/null)" != "${graphify.version}" ]; then
      if graphify install --platform pi >/dev/null 2>&1; then
        echo "${graphify.skillStamp}" > "$GRAPHIFY_SKILL_STAMP"
      else
        echo "warning: could not install the graphify pi skill; run 'graphify install --platform pi' manually" >&2
      fi
    fi

    exec ${basePi}/bin/pi "$@"
''
