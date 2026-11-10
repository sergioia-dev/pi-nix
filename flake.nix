{
  description = "Nix-Pi — Declarative Pi Coding Agent flake (fully isolated, reproducible)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs =
    {
      self,
      nixpkgs,
      flake-utils,
    }:
    let
      # ================================================================

      # USER TUNABLES — edit these to customise your pi install
      # ================================================================

      # --- npm extensions (single source of truth) ---
      # Each entry is "name" or "name@version". After editing, run
      #   nix run .#add-npm-dep
      # to regenerate extensions/package.json + extensions/package-lock.json.
      npmExtensionSpecs = [
        "pi-catppuccin-tui@0.1.3"
        "@nredd/pi-todo@2.13.11"
        "pi-web-access@0.47.0"
        "pi-loop-police@1.14.1"
        "pi-env-probe@0.1.12"
        "pi-hashline-edit-pro@7.1.1"
        "pi-hermes-memory@0.10.0"
        "@narumitw/pi-plan-mode@0.60.0"
        "bigpowers@2.88.2"
        "pi-subagents@0.87.0"
        "billion-context@0.1.213"
        "@dietrichgebert/ponytail@5.3.3"
        "@pi-unipi/notify@3.0.3"
        "@sergioia-dev/pi-nvim@0.2.7"
      ];
    in
    flake-utils.lib.eachDefaultSystem (
      system:
      import ./nix rec {
        inherit system;
        pkgs = nixpkgs.legacyPackages.${system};
        inherit npmExtensionSpecs;

        # --- Model & Thinking ---
        defaultProvider = "deepseek";
        defaultModel = "deepseek-flash";
        defaultThinkingLevel = null; # null = pi default ("off")
        hideThinkingBlock = true;
        showCacheMissNotices = false;
        thinkingBudgets = null; # null = pi default levels

        # --- UI & Display ---
        theme = "catppuccin-tui-mocha";
        externalEditor = null; # null = $VISUAL/$EDITOR/nano
        quietStartup = false;
        defaultProjectTrust = "always";
        collapseChangelog = false;
        enableInstallTelemetry = false;
        enableAnalytics = false;
        trackingId = null;
        doubleEscapeAction = "tree";
        treeFilterMode = "default";
        editorPaddingX = 3;
        outputPad = 1;
        autocompleteMaxVisible = 5;
        showHardwareCursor = false;

        # --- Network ---
        httpProxy = null; # e.g. "http://127.0.0.1:7890"

        # --- Warnings ---
        warningsAnthropicExtraUsage = true;

        # --- Compaction ---
        compactionEnabled = true;
        compactionReserveTokens = 16384;
        compactionKeepRecentTokens = 20000;

        # --- Branch Summary ---
        branchSummaryReserveTokens = 16384;
        branchSummarySkipPrompt = false;

        # --- Retry ---
        retryEnabled = true;
        retryMaxRetries = 10;
        retryBaseDelayMs = 2000;
        retryProviderTimeoutMs = 86400000;
        retryProviderMaxRetries = 10;
        retryProviderMaxRetryDelayMs = 300000;

        # --- Message Delivery ---
        steeringMode = "one-at-a-time";
        followUpMode = "one-at-a-time";
        transport = "auto";
        httpIdleTimeoutMs = 300000;
        websocketConnectTimeoutMs = 15000;

        # --- Terminal & Images ---
        terminalShowImages = true;
        terminalImageWidthCells = 60;
        terminalClearOnShrink = false;
        imagesAutoResize = true;
        imagesBlockImages = false;

        # --- Shell ---
        shellPath = null;
        shellCommandPrefix = null;
        npmCommand = null; # e.g. ["mise", "exec", "node@20", "--", "npm"]

        # --- Sessions ---
        sessionDir = null;

        # --- Model Cycling ---
        enabledModels = null; # e.g. ["claude-*", "gpt-4o"]

        # --- Markdown ---
        markdownCodeBlockIndent = "  ";

        # --- Resources ---
        enableSkillCommands = true;
        # pi-nvim is loaded from the neovim-nix submodule checkout: the fork routes
        # pi's slash commands and hardens the socket bridge, which npm 0.2.5 does not.
        # A missing/uninitialised checkout cannot be detected here: flake eval is
        # pure, so builtins.pathExists on a path outside the flake reports false.
        # The wrapper checks the path at launch instead (see nix/wrapper.nix).
        extraExtensions = [ "/home/sia/Neovim-Nix/plugins/pi-nvim" ];
        extraSkills = [ ];
        extraPrompts = [ ];
        extraThemes = [ ];

        # --- pi-subagents (declarative config, ~/.pi/agent/extensions/subagent/config.json) ---
        # "eager" registers the `subagent` tool from the first request instead of
        # the `subagents_enable` loader, which is what consumers that dispatch
        # children immediately (e.g. the graphify skill's Part B) rely on.
        subagentsToolActivation = "eager";
        # --- bili / billion-context (native-lane delegate, ~/.pi/agent/billion-context.json) ---
        # bili carries its own `acp_delegate` sub-agent system. pi-subagents is the one
        # this config standardises on, so bili's stays off: `enabled = false` registers
        # nothing and stops the per-session "pi-subagents detected — acp_delegate has
        # been automatically disabled" warning. Set true to keep acp_delegate instead
        # (pi-subagents roles then have no ACP tools and use bili's proxy-style channel).
        billionContextDelegate = false;
        # --- pi-plan-mode (declarative /plan config) ---
        # Wires through to ~/.pi/agent/pi-plan-mode.json. Empty safeSubcommands
        # preserves the built-in fail-closed shell policy; omit toggleShortcut to
        # keep the global Plan-mode keybinding disabled.
        planThinkingLevel = "inherit";
        planDefaultTools = [
          "acp_cache"
          "acp_read_original_image"
          "acp_status"
          "bg_wait"
          "bigpowers_skill"
          "compress"
          "decompress"
          "contact_supervisor"
          "fetch_content"
          "get_search_content"
          "grep"
          "memory_add"
          "memory_remove"
          "memory_replace"
          "memory_search"
          "notify_user"
          "read"
          "search_context"
          "session_search"
          "source_check"
          "todo"
          "web_search"
        ];
        planRetention = "clear-on-start";
        planExportPath = "PLAN.md";
        planSafeSubcommands = { };
        planShortcut = null;

        # --- Git extensions ---
        #   format: "git:github.com/owner/repo@rev" = "sha256-...";
        gitExtensions = {
        };

        # --- Npm extension source (must contain package-lock.json; package.json
        #     is regenerated from npmExtensionSpecs by `nix run .#add-npm-dep`) ---
        npmExtensionSrc = ./extensions;

        # --- Config file contents (read at eval time) ---
        modelsJsonContent = builtins.readFile ./models.json;
        keybindingsJsonContent = builtins.readFile ./keybindings.json;
      }
    )
    // {
      # Expose the specs as a top-level output so the add-npm-dep script can
      # read them with `nix eval --json .#npmExtensionSpecs` (no build needed).
      inherit npmExtensionSpecs;
    };
}
