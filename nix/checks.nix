# Hermetic checks for the wrapper runtime contract (see nix/wrapper.nix).
#
# Every check runs the real wrapper script against stub `pi` / `graphify` /
# `bili` packages and a throwaway $HOME, so nothing here touches the user's
# ~/.pi, the network, or the Python graphify build. The stubs are handed to
# wrapper.nix through the injection points it exposes for exactly this purpose.
{
  pkgs,
  lib,
}:
let
  # ---- Stub pi: records argv/env, then exits with a chosen status ----
  stubPi = pkgs.writeShellScriptBin "pi" ''
    if [ -n "''${PI_TEST_ARGV_FILE:-}" ]; then
      printf '%s\n' "$@" > "$PI_TEST_ARGV_FILE"
    fi
    if [ -n "''${PI_TEST_ENV_FILE:-}" ]; then
      {
        printf 'PI_CODING_AGENT_DIR=%s\n' "$PI_CODING_AGENT_DIR"
        printf 'PI_HOME=%s\n' "$PI_HOME"
        printf 'PI_SKIP_VERSION_CHECK=%s\n' "$PI_SKIP_VERSION_CHECK"
        printf 'BILI_CONFIG_FILE=%s\n' "$BILI_CONFIG_FILE"
        for _tool in graphify python3 notify-send bili node opencode; do
          printf 'which-%s=%s\n' "$_tool" "$(command -v "$_tool" || true)"
        done
      } > "$PI_TEST_ENV_FILE"
    fi
    exit "''${PI_TEST_EXIT:-0}"
  '';

  # ---- Stub graphify: mimics `graphify install --platform pi` ----
  graphifyVersion = "0.0.0-test";
  graphifySkillStamp = "${graphifyVersion}-pi-nix.test";
  stubGraphify = pkgs.writeShellScriptBin "graphify" ''
    if [ "''${GRAPHIFY_FAIL:-0}" = "1" ]; then
      exit 1
    fi
    echo call >> "$HOME/graphify-calls"
    _dir="$PI_CODING_AGENT_DIR/skills/graphify"
    mkdir -p "$_dir"
    printf 'stub skill\n' > "$_dir/SKILL.md"
    printf '%s\n' '${graphifyVersion}' > "$_dir/.graphify_version"
  '';

  stubPythonShim = pkgs.runCommand "stub-python-shim" { } ''
    mkdir -p $out/bin
    printf '#!/bin/sh\nexit 0\n' > $out/bin/python3
    chmod +x $out/bin/python3
    ln -s python3 $out/bin/python
  '';

  stubGraphifyPkg = stubGraphify // {
    version = graphifyVersion;
    skillStamp = graphifySkillStamp;
    pythonShim = stubPythonShim;
  };

  stubBili = pkgs.writeShellScriptBin "bili" "exit 0";

  # ---- Stub config inputs ----
  settingsJson = pkgs.writeText "stub-settings.json" "{\"stub\":\"settings\"}";
  modelsJsonContent = "{\"stub\":\"models\"}";
  keybindingsJsonContent = "{\"stub\":\"keybindings\"}";
  planModeJsonContent = "{\"stub\":\"plan\"}";
  subagentsJsonContent = "{\"stub\":\"subagents\"}";
  billionContextJsonContent = "{\"stub\":\"bili\"}";
  stampV1 = "stub-stamp-v1";
  stampV2 = "stub-stamp-v2";

  # ---- Stub store trees ----
  extTree = pkgs.runCommand "stub-extensions" { } ''
    mkdir -p $out/node_modules
  '';
  extTreeGit = pkgs.runCommand "stub-extensions-git" { } ''
    mkdir -p $out/node_modules \
      $out/git/github.com/an-owner/repo-one \
      $out/git/github.com/an-owner/repo-two
  '';
  aiSkillsSrc = pkgs.runCommand "stub-ai-skills" { } ''
    mkdir -p $out
  '';
  extEmptyDir = pkgs.runCommand "stub-extra-empty" { } ''
    mkdir -p $out
  '';
  extValidDir = pkgs.runCommand "stub-extra-valid" { } ''
    mkdir -p $out
    touch $out/index.ts
  '';
  missingExtPath = "/nonexistent/pi-nix-test-extension";

  mkWrapper =
    {
      configStampValue ? stampV1,
      allExtensions ? extTree,
      extraExtensions ? [ ],
    }:
    import ./wrapper.nix {
      inherit
        pkgs
        configStampValue
        allExtensions
        extraExtensions
        ;
      basePi = stubPi;
      graphify = stubGraphifyPkg;
      bili = stubBili;
      aiSkillsSrc = aiSkillsSrc;
      inherit
        settingsJson
        modelsJsonContent
        keybindingsJsonContent
        planModeJsonContent
        subagentsJsonContent
        billionContextJsonContent
        ;
    };

  wrapper = mkWrapper { };
  wrapperStampV2 = mkWrapper { configStampValue = stampV2; };
  wrapperGit = mkWrapper { allExtensions = extTreeGit; };
  wrapperMissingExt = mkWrapper { extraExtensions = [ missingExtPath ]; };
  wrapperEmptyExt = mkWrapper { extraExtensions = [ extEmptyDir ]; };
  wrapperValidExt = mkWrapper { extraExtensions = [ extValidDir ]; };

  scripts = {
    wrapper-stamp = ./tests/wrapper-stamp.sh;
    wrapper-home-link = ./tests/wrapper-home-link.sh;
    wrapper-gc-recovery = ./tests/wrapper-gc-recovery.sh;
    wrapper-extensions = ./tests/wrapper-extensions.sh;
    wrapper-graphify = ./tests/wrapper-graphify.sh;
    wrapper-exec = ./tests/wrapper-exec.sh;
  };

  commonEnv = {
    LIB = "${./tests/lib.sh}";
    WRAPPER = "${wrapper}/bin/pi";
  };

  mkCheck =
    name: env:
    pkgs.runCommand name ({ nativeBuildInputs = commonBuildInputs; } // commonEnv // env) ''
      bash ${scripts.${name}}
      touch $out
    '';

  commonBuildInputs = with pkgs; [
    bash
    coreutils
    diffutils
    findutils
  ];

  configEnv = {
    STAMP_V1 = stampV1;
    STAMP_V2 = stampV2;
    MODELS_JSON = modelsJsonContent;
    KEYS_JSON = keybindingsJsonContent;
    PLAN_JSON = planModeJsonContent;
    SUBAGENTS_JSON = subagentsJsonContent;
    BILI_JSON = billionContextJsonContent;
  };
in
{
  wrapper-stamp = mkCheck "wrapper-stamp" (
    configEnv
    // {
      WRAPPER_V2 = "${wrapperStampV2}/bin/pi";
    }
  );

  wrapper-home-link = mkCheck "wrapper-home-link" { };

  wrapper-gc-recovery = mkCheck "wrapper-gc-recovery" configEnv;

  wrapper-extensions = mkCheck "wrapper-extensions" {
    WRAPPER_GIT = "${wrapperGit}/bin/pi";
    WRAPPER_MISSING_EXT = "${wrapperMissingExt}/bin/pi";
    WRAPPER_EMPTY_EXT = "${wrapperEmptyExt}/bin/pi";
    WRAPPER_VALID_EXT = "${wrapperValidExt}/bin/pi";
    EXT_TREE = "${extTree}";
    EXT_TREE_GIT = "${extTreeGit}";
    AI_SKILLS_SRC = "${aiSkillsSrc}";
  };

  wrapper-graphify = mkCheck "wrapper-graphify" {
    SKILL_STAMP = graphifySkillStamp;
    GRAPHIFY_VERSION = graphifyVersion;
  };

  wrapper-exec = mkCheck "wrapper-exec" { };

  # Runs the plan-subagent self-check (local-extensions/plan-subagent/check.mjs) against
  # the repo copy, so a drift between the globalThis hook and the plan-mode patch fails
  # the build. index.ts is erasable-syntax TS only, so type stripping needs no node_modules.
  plan-subagent-check =
    pkgs.runCommand "plan-subagent-check" { nativeBuildInputs = [ pkgs.nodejs ]; }
      ''
        HOME=$TMPDIR
        export HOME
        cd ${../local-extensions/plan-subagent}
        node --experimental-strip-types ./check.mjs
        touch $out
      '';
}
