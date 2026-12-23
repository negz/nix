{
  config,
  lib,
  pkgs,
  ...
}:

let
  # Vale rules that flag the tells of LLM-written prose. It isn't in Vale's
  # package registry, so pin the released package rather than have Vale sync
  # it into an unmanaged StylesPath at runtime.
  vale-ai-tells = pkgs.fetchzip {
    url = "https://github.com/tbhb/vale-ai-tells/releases/download/v1.37.0/ai-tells.zip";
    hash = "sha256-c8J9B6sv4DlEpI3w6jVik8ughU3iqyc8X5IJZnhr1v4=";
  };

  # Google's developer documentation style guide. Most of it is tailored to
  # product documentation rather than design docs, so the config below enables
  # five of its rules by name rather than the whole style.
  vale-google = pkgs.fetchzip {
    url = "https://github.com/vale-cli/Google/releases/download/v0.7.1/Google.zip";
    hash = "sha256-Oiaz1Eu6jwocHr0j06ZJJ82knpMSvGVZP5Pif2C2+4Y=";
    stripRoot = false;
  };

  # Vale takes a single StylesPath, so both rulesets have to sit under one tree.
  vale-styles = pkgs.symlinkJoin {
    name = "vale-styles";
    paths = [
      "${vale-ai-tells}/styles"
      vale-google
    ];
  };

  # Vale finds this at $XDG_CONFIG_HOME/vale/.vale.ini when nothing more
  # specific applies, so installing it globally means a bare `vale foo.md` works
  # in any directory. Vale merges configs rather than replacing them, so a
  # project that ships its own .vale.ini adds to these rules on the CLI, and can
  # opt individual ones out. vale-ls still gets this path explicitly, so the
  # editor always applies the AI tells rules whatever a repo ships.
  vale-config-path = "${config.xdg.configHome}/vale/.vale.ini";

  # opencode 2 accepts the lsp config below but has no language server client
  # of its own. This plugin runs the servers that config defines, and gives
  # the agent their diagnostics and an lsp tool. It's TypeScript with no
  # dependencies, which opencode loads as is.
  opencode-lsp = pkgs.fetchFromGitHub {
    owner = "christensenjairus";
    repo = "opencode-v2-lsp-support";
    rev = "4a17bc8379e572ab104ec26b55f92ee9b51dce37";
    hash = "sha256-vSlq1GVtqEdqYBVZU3+UyCH5Ke4nQwY1Y9VWcoUWiu8=";
  };

  # Runs zsh in its own systemd scope with a memory limit, so a runaway command
  # dies alone rather than using up the machine's memory. It moves itself into
  # the scope and then becomes zsh, so opencode still signals and waits for the
  # process it started. systemd-run would do much the same, but exits if it
  # can't start the scope. This runs zsh without a limit instead.
  #
  # The heaviest command I measured was golangci-lint on a large Go module with
  # a cold cache, at about 10 GiB. Seven commands can reach a 16 GiB limit at
  # once before they fill bottle's memory.
  #
  # opencode picks a shell's arguments by its name, so this has to be named zsh.
  opencode-zsh = pkgs.writeShellScriptBin "zsh" ''
    unit=opencode-shell-$$-$SRANDOM.scope
    properties=(
      PIDs au 1 $$
      MemoryMax t ${toString (16 * 1024 * 1024 * 1024)}
      MemorySwapMax t 0
      # Kill only the process the kernel picks, so the rest of the command can
      # report it.
      OOMPolicy s continue
      CollectMode s inactive-or-failed
    )
    count=5

    # Stop with the opencode service, as processes in its cgroup do.
    cgroup=$(</proc/self/cgroup)
    if [[ $cgroup == *.service ]]; then
      properties+=(BindsTo as 1 "''${cgroup##*/}")
      count=6
    fi

    if ${pkgs.systemd}/bin/busctl --user --timeout=5 call \
      org.freedesktop.systemd1 /org/freedesktop/systemd1 \
      org.freedesktop.systemd1.Manager StartTransientUnit 'ssa(sv)a(sa(sv))' \
      "$unit" fail "$count" "''${properties[@]}" 0 </dev/null &>/dev/null; then
      # systemd replies before it moves this process, and anything zsh started
      # before the move would escape the limit.
      for ((i = 0; i < 100; i++)); do
        [[ $(</proc/self/cgroup) == */"$unit" ]] && break
        sleep 0.01
      done
    fi

    exec ${pkgs.zsh}/bin/zsh "$@"
  '';
in
{
  home = {
    enableNixpkgsReleaseCheck = true;

    sessionVariables = {
      EDITOR = "nvim";
      TMPDIR = "/tmp"; # Prevent nix-shell from using $XDG_RUNTIME_DIR.
      STEAM_EXTRA_COMPAT_TOOLS_PATHS = "\${HOME}/.steam/root/compatibilitytools.d";

      # opencode's TUI rewrites cli.json to save UI state, so it can't be a
      # symlink into the store. It merges this over that file instead. Home
      # Manager doesn't escape these values, so this escapes the JSON's quotes.
      OPENCODE_CLI_CONFIG_CONTENT = lib.escape [ "\"" ] (
        builtins.toJSON {
          theme.name = "github";
        }
      );
    };

    shellAliases = {
      rmd = "rm -rf";
      psa = "ps aux";
      l = "eza --classify=auto";
      t = "tmux attach-session";
      view = "nvim -R"; # programs.neovim can't symlink this.
      k = "kubectl";
    };

    packages = [
      # Language servers. Neovim's wrapper only appends to PATH, so anything
      # here is what it actually runs. opencode only sees this profile.
      pkgs.unstable.gopls
      pkgs.unstable.golangci-lint
      pkgs.unstable.golangci-lint-langserver
      pkgs.unstable.ty
      pkgs.unstable.ruff
      pkgs.unstable.nil
      pkgs.lua-language-server
      pkgs.unstable.buf

      # Spelling and grammar, for Neovim
      pkgs.unstable.harper
      pkgs.unstable.typos-lsp

      # Prose linting, for opencode. vale-ls shells out to vale, which it
      # expects to find on PATH.
      pkgs.unstable.vale
      pkgs.unstable.vale-ls

      # Go things
      pkgs.go-outline
      pkgs.gcc # For cgo
      pkgs.gotestsum

      # Formatters
      pkgs.nixfmt

      # For crossplane/crossplane build
      pkgs.unstable.earthly

      # Things https://github.com/crossplane/build needs
      pkgs.gnumake
      pkgs.perl

      # Kubernetes tools
      pkgs.kubectl
      pkgs.kubernetes-helm
      pkgs.kind

      # AI things
      # Claude Code 2.1.354 adds Opus 5.6, which opencode offers only once
      # Claude Code reports it. Drop this override once NixOS/nixpkgs#605669
      # reaches nixos-unstable. The checksums come from that PR.
      (pkgs.unstable.claude-code.override {
        manifest = {
          version = "2.1.354";
          platforms = {
            linux-arm64 = {
              binary = "claude.zst";
              checksum = "c7b5fbd26effa3ae3de5dfd302e590cba4e4fc334869b5010550899d2440512c";
            };
            linux-x64 = {
              binary = "claude.zst";
              checksum = "0c55b4b22dc71e21a9083c3850a413c9659d820ef7fd56dd3faaacd463317b3b";
            };
            darwin-arm64 = {
              binary = "claude.zst";
              checksum = "a1b0784bb7e33f44664f9d5017838ccd266b2d63264b9087eb4b24e790a58ec0";
            };
          };
        };
      })
      pkgs.unstable.opencode

      # Useful dependencies for AI tools, and for Neovim
      pkgs.ripgrep
      pkgs.fd

      # Tools I find handy to have around.
      pkgs.file
      pkgs.bottom

      (pkgs.google-cloud-sdk.withExtraComponents (
        with pkgs.google-cloud-sdk.components;
        [
          gke-gcloud-auth-plugin
        ]
      ))
    ];

    file = {
      hushlogin = {
        target = ".hushlogin";
        text = "";
      };
    };

    sessionPath = [
      "$HOME/bin"
      "$HOME/control/go/bin"
    ];

    stateVersion = "21.11";
  };

  xdg = {
    enable = true;

    configFile = {
      "vale/.vale.ini" = {
        text = ''
          StylesPath = ${vale-styles}

          [*.md]
          BasedOnStyles = ai-tells

          # "Implementation" is the precise word in an engineering document, and
          # the plainer alternatives this rule suggests are all worse. Warnings
          # still reach Neovim, but opencode only reports errors to an agent, so
          # this stops it rewriting the word on every edit.
          ai-tells.FormalRegister = warning

          # Four rules from the Google style that apply to design docs as much as
          # to product documentation. Naming them individually leaves the rest of
          # that style off, including the ones that fight this project's voice:
          # First person, We, and sentence-case headings. Google ships these at
          # suggestion level, which opencode doesn't report to an agent, so raise
          # them to error.
          #
          # Acronyms is deliberately absent. It matches any three to five letter
          # capitalised token, so it flags SKILL.md, placeholders like #XXXX, and
          # the word NOT in a heading. Its exception list also covers general
          # developer vocabulary rather than this project's, so it asks for GCP,
          # GKE and LLM to be spelled out.
          Google.Anthropomorphism = error
          Google.ExcessiveClaims = error
          Google.Passive = error
          Google.Semicolons = error
        '';
      };
      "ghostty/config" = {
        text = ''
          theme = light:GitHub Light Default,dark:GitHub Dark Default
          font-family = Menlo
          font-size = 12
          macos-option-as-alt = true
          link-url = true
          adjust-cursor-thickness = 100%
          clipboard-paste-protection = false
          clipboard-read = allow
        '';
      };

      # OpenCode configuration. Run /connect to set up API keys.
      "opencode/opencode.json" = {
        text = builtins.toJSON {
          "$schema" = "https://opencode.ai/config.json";
          shell =
            if pkgs.stdenv.hostPlatform.isLinux then "${opencode-zsh}/bin/zsh" else "${pkgs.zsh}/bin/zsh";
          # opencode loads a local plugin from a directory, not a file. It
          # imports the directory's server or index module, ignoring
          # package.json.
          plugins = [ "${opencode-lsp}" ];
          # Search through Claude Code, so searches count toward my Claude plan
          # rather than needing a search API key.
          websearch.provider = "claude-agent";
          # Compact a 1M window at about 367K tokens, where Claude Code does by
          # default since 2.1.334. opencode runs Claude Code with its own
          # auto-compaction off, so this is the only threshold that applies.
          # opencode ignores a buffer at least as large as the window, so
          # models with a 200K window keep opencode's default, as they do in
          # Claude Code.
          compaction.buffer = 633000;
          mcp.servers = {
            context7 = {
              type = "remote";
              url = "https://mcp.context7.com/mcp";
            };
            linear = {
              type = "remote";
              url = "https://mcp.linear.app/mcp";
            };
          };
          # opencode-lsp reports errors from these servers to the agent after
          # it edits a file, and gives it an lsp tool. They mirror the servers
          # Neovim uses, and come from home.packages. opencode-lsp has no
          # built-in servers, so these are the only ones that run.
          #
          # opencode-lsp has no equivalent of Neovim's per-server settings
          # table. It answers workspace/configuration requests with
          # initialization, so servers configured either way are configured
          # through that.
          lsp = {
            gopls = {
              command = [ "gopls" ];
              extensions = [ ".go" ];
            };
            golangci-lint = {
              command = [ "golangci-lint-langserver" ];
              extensions = [ ".go" ];
              initialization = {
                # golangci-lint v2 renamed the JSON output flags. Neovim
                # detects the version at runtime; here we can rely on
                # unstable being v2.
                command = [
                  "golangci-lint"
                  "run"
                  "--output.json.path"
                  "stdout"
                  "--show-stats=false"
                  "--issues-exit-code=1"
                ];
              };
            };
            ty = {
              command = [
                "ty"
                "server"
              ];
              extensions = [
                ".py"
                ".pyi"
              ];
            };
            ruff = {
              command = [
                "ruff"
                "server"
              ];
              extensions = [
                ".py"
                ".pyi"
              ];
            };
            nil = {
              command = [ "nil" ];
              extensions = [ ".nix" ];
            };
            lua-ls = {
              command = [ "lua-language-server" ];
              extensions = [ ".lua" ];
            };
            buf = {
              command = [
                "buf"
                "beta"
                "lsp"
              ];
              extensions = [ ".proto" ];
            };
            harper = {
              command = [
                "harper-ls"
                "--stdio"
              ];
              extensions = [
                ".md"
                ".txt"
              ];
              initialization = {
                # Same suppressions as Neovim - see nvim/lspconfig.lua.
                "harper-ls" = {
                  linters = {
                    ToDoHyphen = false;
                    SentenceCapitalization = false;
                    SpellCheck = false;
                  };
                };
              };
            };
            vale = {
              command = [ "vale-ls" ];
              extensions = [ ".md" ];
              initialization = {
                configPath = vale-config-path;
                # Both already default to false. Set them anyway, because the
                # only thing they do is fetch Vale and its styles over the
                # network, which is Nix's job here.
                installVale = false;
                syncOnStartup = false;
              };
            };
            typos = {
              command = [ "typos-lsp" ];
              extensions = [
                ".go"
                ".py"
                ".pyi"
                ".nix"
                ".lua"
                ".proto"
                ".md"
                ".txt"
                ".sh"
                ".ts"
                ".js"
                ".json"
                ".yaml"
                ".yml"
              ];
              initialization = {
                diagnosticSeverity = "Info";
              };
            };
          };
          # opencode applies the last rule that matches. These follow its
          # defaults, which allow everything but reading .env files.
          permissions =
            let
              rule = effect: action: resource: { inherit action resource effect; };
              allow = rule "allow";
              ask = rule "ask";
              deny = rule "deny";
            in
            [
              (allow "edit" "*")
              (deny "question" "*")

              (allow "shell" "*")
              (ask "shell" "git * push *") # git -C dir push
              (ask "shell" "git push *")
              # In these * matches slashes and spaces too, so "rm -rf /*" would
              # deny every absolute path. ? matches the * of a literal /*. A
              # trailing " *" also matches the end of the command.
              (deny "shell" "rm -* / *")
              (deny "shell" "rm -* /? *")
              (deny "shell" "sudo *")

              (ask "external_directory" "*")
              (allow "external_directory" "/nix/store/*")
              (allow "external_directory" "/tmp/*")
              (allow "external_directory" "~/control/*")
              # opencode points the agent at its skills, at tool and shell
              # output too long to return, and at its temporary directory, which
              # macOS resolves to /private/tmp.
              (allow "external_directory" "${config.xdg.configHome}/opencode/skills/*")
              (allow "external_directory" "${config.xdg.dataHome}/opencode/tool-output/*")
              (allow "external_directory" "${config.xdg.dataHome}/opencode/shell/*")
              (allow "external_directory" "/private/tmp/*")
              # The model thinks it's Claude Code, so it probes Claude Code's
              # config paths before working out it's in opencode. Allow them so
              # that guessing doesn't cost a prompt. ~/.config/Claude/ doesn't
              # exist, but the system prompt names it, so the model still tries.
              (allow "external_directory" "~/.claude/*")
              (allow "external_directory" "~/.config/Claude/*")
            ]
            # Nothing under my home directory, as any argument.
            ++
              lib.concatMap
                (home: [
                  (deny "shell" "rm -rf*${home}*")
                  (deny "shell" "rm -fr*${home}*")
                ])
                [
                  " ~"
                  " ${dirOf config.home.homeDirectory}"
                  "$HOME"
                  "\${HOME}"
                ];
        };
      };
      # Global rules, loaded into every opencode session. A project's own
      # AGENTS.md adds to this rather than replacing it - opencode treats
      # local and global rules as separate categories and loads both.
      "opencode/AGENTS.md" = {
        source = ./opencode/AGENTS.md;
      };
      "opencode/skills" = {
        source = ./opencode/skills;
        recursive = true;
      };
    };

    # For Neovim's dashboard - see nvim/snacks.lua.
    dataFile = {
      "nvim/neovim-mark.png" = {
        source = ./nvim/neovim-mark.png;
      };
    };
  };

  programs = {
    zsh = {
      enable = true;
      dotDir = "${config.xdg.configHome}/zsh";
      history.path = "${config.xdg.dataHome}/zsh/zsh_history";
      autosuggestion = {
        enable = true;
        strategy = [
          "history"
          "completion"
        ];
      };
      syntaxHighlighting = {
        enable = true;
      };
      defaultKeymap = "emacs";
      plugins = [
        {
          name = "powerlevel10k";
          src = pkgs.zsh-powerlevel10k;
          file = "share/zsh-powerlevel10k/powerlevel10k.zsh-theme";
        }
        {
          name = "powerlevel10k-config";
          src = lib.cleanSource ./zsh;
          file = "p10k.zsh";
        }
        {
          name = "ghostty-integration";
          src = lib.cleanSource ./zsh;
          file = "ghostty.zsh";
        }
        {
          name = "zsh-nix-shell";
          file = "nix-shell.plugin.zsh";
          src = pkgs.fetchFromGitHub {
            owner = "chisui";
            repo = "zsh-nix-shell";
            rev = "v0.8.0";
            sha256 = "Z6EYQdasvpl1P78poj9efnnLj7QQg13Me8x1Ryyw+dM=";
          };
        }
      ];
      # opencode's shells read .zshenv but not .zshrc, and OPENCODE is only set
      # in them. Agents don't know to get a missing tool from Nix, and a chain
      # of commands carries on without it. This tells them how, then ends the
      # whole command.
      envExtra = ''
        if [[ -n ''${OPENCODE-} ]]; then
          command_not_found_handler() {
            local message="$1: not installed, so this whole command was stopped.
        Run it with: nix shell nixpkgs#<package> -c $1 ...
        A project with a flake.nix provides its own tools: nix develop -c $1 ..."
            # The missing command's stderr may be redirected. Prefer the shell's.
            print -r -- "$message" 2>/dev/null >>/proc/$$/fd/2 ||
              print -ru2 -- "$message"
            # This runs in a subshell. opencode starts each command in its own
            # process group, but a zsh script inside one only ends itself.
            kill -TERM -- -$$ 2>/dev/null || kill -TERM $$
          }
        fi
      '';
      initContent = lib.mkOrder 550 ''
        P10KP="$XDG_CACHE_HOME/p10k-instant-prompt-''${(%):-%n}.zsh"; [[ ! -r "$P10KP" ]] || source "$P10KP"
      '';
    };

    carapace = {
      enable = true;
      enableZshIntegration = true;
      package = pkgs.unstable.carapace;
    };

    tmux = {
      enable = true;
      prefix = "C-a";
      terminal = "tmux-256color";
      shell = "${pkgs.zsh}/bin/zsh";
      escapeTime = 0;
      newSession = true;
      extraConfig = ''
        set -g renumber-windows on
        set -g visual-bell on
        set -g mouse on
        set -g allow-passthrough on

        set -g status-interval 1
        set -g status-justify left
        set -g status-style fg=default,bg=default
        set -g status-left ' '
        set -g status-left-length 0
        set -g status-right ' '
        set -g status-right-length 0

        set -g pane-border-status bottom
        set -g pane-active-border-style fg=default
        set -g pane-border-style fg=#58a6ff
        set -g pane-border-format ' #{?pane_active,#[bold],} #T #[fg=nobold] '
        set -g mode-style "fg=default,bg=default,reverse"

        set-window-option -g aggressive-resize
        set-window-option -g window-status-current-style 'bold bg=default fg=default'
        set-window-option -g window-status-style 'fg=#58a6ff'
        set-window-option -g window-status-current-format '#I #W '
        set-window-option -g window-status-format '#I #W '
        set-window-option -g message-style 'bold bg=#cce4ff fg=#000000'

        unbind -Tcopy-mode-vi Enter
        unbind '"'
        unbind %
        unbind -n MouseDown3Pane

        bind-key A command-prompt 'rename-window "%%"'
        bind-key m run 'tmux show -g mouse | grep -q on && T=off || T=on;tmux set -g mouse $T;tmux display "Mouse $T"'
        bind-key -Tcopy-mode-vi 'v' send -X begin-selection
        bind-key | split-window -h -c "#{pane_current_path}"
        bind-key - split-window -v -c "#{pane_current_path}"
        bind-key C-a last-window
      '';
    };

    neovim = {
      enable = true;
      package = pkgs.unstable.neovim-unwrapped;
      viAlias = true;
      vimAlias = true;
      vimdiffAlias = true;
      withRuby = true;
      withPython3 = true;
      # Only things nothing outside Neovim needs. Language servers live in
      # home.packages, because opencode has to be able to run them too.
      extraPackages = [
        # Rendering images - see nvim/snacks.lua
        pkgs.imagemagick
        pkgs.ghostscript_headless
        pkgs.mermaid-cli
        pkgs.chafa

        # Diffs
        pkgs.delta
      ];
      extraConfig = ''
        let mapleader = "\<Space>"

        set hidden
        set cursorline
        set guicursor=i:blinkon100-blinkoff100-blinkwait100-ver10
        set autoindent
        set smartindent
        set showmatch
        set incsearch
        set noerrorbells
        set number
        set numberwidth=4
        set nowrap
        set showcmd
        set scrolloff=3
        set sidescroll=3
        set backspace=2
        set textwidth=80
        set formatoptions=cq
        set clipboard+=unnamedplus
        set mousemodel=extend

        filetype indent on
      '';
      initLua = builtins.readFile ./nvim/lspconfig.lua;
      plugins = [
        # Intentionally loaded first, to make sure it applies to other plugins.
        {
          plugin = pkgs.unstable.vimUtils.buildVimPlugin {
            name = "github-nvim-theme";
            src = pkgs.fetchFromGitHub {
              owner = "projekt0n";
              repo = "github-nvim-theme";
              # No tagged release past v1.1.2; main has treesitter/cmp highlight
              # fixes we want, so pin to the exact commit.
              rev = "c106c9472154d6b2c74b74565616b877ae8ed31d";
              hash = "sha256-/A4hkKTzjzeoR1SuwwklraAyI8oMkhxrwBBV9xb59PA=";
            };
          };
          type = "lua";
          config = builtins.readFile ./nvim/github-theme.lua;
        }
        {
          plugin = pkgs.unstable.vimUtils.buildVimPlugin {
            name = "neominimap";
            src = pkgs.fetchFromGitHub {
              owner = "Isrothy";
              repo = "neominimap.nvim";
              rev = "v3.15.6";
              sha256 = "TZGIVY/KJ3XWP3+AxCWb3vl0uycSXNwIMisxDf74C9g=";
            };
          };
          type = "lua";
          config = builtins.readFile ./nvim/neominimap.lua;
        }
        pkgs.unstable.vimPlugins.plenary-nvim
        {
          plugin = pkgs.unstable.vimPlugins.mini-icons;
          type = "lua";
          config = builtins.readFile ./nvim/mini-icons.lua;
        }
        {
          plugin = pkgs.unstable.vimPlugins.snacks-nvim;
          type = "lua";
          config = builtins.readFile ./nvim/snacks.lua;
        }
        {
          plugin = pkgs.unstable.vimPlugins.gitsigns-nvim;
          type = "lua";
          config = builtins.readFile ./nvim/gitsigns.lua;
        }
        {
          plugin = pkgs.unstable.vimPlugins.lualine-nvim;
          type = "lua";
          config = builtins.readFile ./nvim/lualine.lua;
        }
        {
          plugin = pkgs.unstable.vimPlugins.nvim-treesitter.withAllGrammars;
          type = "lua";
          config = builtins.readFile ./nvim/treesitter.lua;
        }
        {
          plugin = pkgs.unstable.vimPlugins.nvim-treesitter-context;
          type = "lua";
          config = builtins.readFile ./nvim/treesitter-context.lua;
        }
        {
          plugin = pkgs.unstable.vimPlugins.blink-cmp;
          type = "lua";
          config = builtins.readFile ./nvim/blink-cmp.lua;
        }
        {
          plugin = pkgs.unstable.vimPlugins.which-key-nvim;
          type = "lua";
          config = builtins.readFile ./nvim/which-key.lua;
        }
        {
          plugin = pkgs.unstable.vimPlugins.flash-nvim;
          type = "lua";
          config = builtins.readFile ./nvim/flash.lua;
        }
        {
          plugin = pkgs.unstable.vimPlugins.render-markdown-nvim;
          type = "lua";
          config = builtins.readFile ./nvim/render-markdown.lua;
        }
        {
          plugin = pkgs.unstable.vimPlugins.actions-preview-nvim;
          type = "lua";
          config = builtins.readFile ./nvim/actions-preview.lua;
        }
        {
          plugin = pkgs.unstable.vimPlugins.nvim-bqf;
          type = "lua";
          config = builtins.readFile ./nvim/bqf.lua;
        }
        {
          plugin = pkgs.unstable.vimPlugins.neotest;
          type = "lua";
          config = builtins.readFile ./nvim/neotest.lua;
        }
        pkgs.unstable.vimPlugins.neotest-golang
        pkgs.unstable.vimPlugins.neotest-python
        {
          plugin = pkgs.unstable.vimPlugins.nvim-coverage;
          type = "lua";
          config = builtins.readFile ./nvim/coverage.lua;
        }
        {
          plugin = pkgs.unstable.vimPlugins.colorful-menu-nvim;
          type = "lua";
          config = builtins.readFile ./nvim/colorful-menu.lua;
        }
      ];
    };

    ssh = {
      enable = true;
      enableDefaultConfig = false;

      settings = {
        # ghostty uses its own terminfo, which most hosts won't have
        "!mael,!tehol,!dragnipur,!roach,!bottle,*" = {
          SetEnv = {
            TERM = "xterm-256color";
          };
        };
        "*" = {
          ServerAliveInterval = 0;
          ServerAliveCountMax = 3;
          Compression = false;
          AddKeysToAgent = "no";
          HashKnownHosts = false;
          UserKnownHostsFile = "~/.ssh/known_hosts";
          ControlMaster = "no";
          ControlPath = "~/.ssh/master-%r@%n:%p";
          ControlPersist = "no";
        };
      };
    };

    git = {
      enable = true;
      ignores = [
        ".DS_Store"
        "shell.nix"
      ];
      settings = {
        user = {
          name = "Nic Cope";
          email = "nicc@rk0n.org";
        };
        alias = {
          b = "branch";
          ca = "commit -a";
          co = "checkout";
          d = "diff";
          p = "status";
          ll = "log --graph --abbrev-commit --decorate --format=format:'%C(bold blue)%h%C(reset) - %C(bold green)(%ar)%C(reset) %C(white)%s%C(reset) %C(dim white)- %an%C(reset)%C(auto)%d%C(reset)' --all";
        };
        push = {
          default = "current";
        };
        url = {
          "https://github.com/" = {
            insteadOf = "git@github.com:";
          };
        };
      };
    };

    gh = {
      enable = true;
    };

    eza = {
      enable = true;
    };

    go = {
      enable = true;
      package = pkgs.unstable.go_1_27;
      env = {
        GOPATH = "${config.home.homeDirectory}/control/go";
        GOBIN = "${config.home.homeDirectory}/control/go/bin";
        GOPRIVATE = "github.com/upbound";
      };
    };

    jq = {
      enable = true;
    };
  };
}
