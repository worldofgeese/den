{den, ...}: {
  # Shared terminal experience — polished terminal tooling for all workstations.
  # sharedDevtools supplies Rex; this aspect configures the tools inside it.
  den.aspects.terminal = {
    homeManager = {pkgs, ...}: {
      programs.delta = {
        enable = true;
        options = {
          navigate = true;
          side-by-side = true;
          line-numbers = true;
          syntax-theme = "Dracula";
          dark = true;
        };
      };

      programs.fzf = {
        enable = true;
        defaultCommand = "fd --type f --hidden --follow --exclude .git";
        defaultOptions = [
          "--height 40%"
          "--border"
          "--layout=reverse"
          "--info=inline"
          "--color=fg:#f8f8f2,bg:#282a36,hl:#bd93f9"
          "--color=fg+:#f8f8f2,bg+:#44475a,hl+:#bd93f9"
          "--color=info:#ffb86c,prompt:#50fa7b,pointer:#ff79c6"
          "--color=marker:#ff79c6,spinner:#ffb86c,header:#6272a4"
        ];
        fileWidget.command = "fd --type f --hidden --follow --exclude .git";
        fileWidget.options = ["--preview 'bat --color=always --style=numbers --line-range=:500 {}'"];
        changeDirWidget.command = "fd --type d --hidden --follow --exclude .git";
        changeDirWidget.options = ["--preview 'eza --tree --color=always --icons {} | head -200'"];
        # Atuin owns Ctrl-R; keep fzf off that key to avoid the clash.
        historyWidget.command = "";
      };

      programs.dircolors.enable = true;
      programs.lazygit.enable = true;

      programs.neovim = {
        enable = true;
        vimAlias = true;
        vimdiffAlias = true;
        withRuby = false;
        withPython3 = false;
      };

      programs.btop = {
        enable = true;
        settings = {
          color_theme = "dracula";
          theme_background = false;
          vim_keys = true;
        };
      };

      programs.lf = {
        enable = true;
        settings = {
          icons = true;
          hidden = true;
          drawbox = true;
          ignorecase = true;
          preview = true;
          ratios = "1:2:3";
        };
        previewer.source = pkgs.writeShellScript "lf-preview" ''
          case "$1" in
            *.tar*|*.zip|*.gz|*.bz2|*.xz) ${pkgs.atool}/bin/als "$1" ;;
            *.pdf) ${pkgs.poppler-utils}/bin/pdftotext "$1" - ;;
            *) ${pkgs.bat}/bin/bat --color=always --style=numbers --line-range=:200 "$1" 2>/dev/null || echo "binary file" ;;
          esac
        '';
        commands = {
          open = ''
            ''${{
              case $(${pkgs.file}/bin/file --mime-type -Lb "$f") in
                text/*|application/json) $EDITOR "$f" ;;
                *) xdg-open "$f" 2>/dev/null || open "$f" ;;
              esac
            }}
          '';
          mkdir = ''
            ''${{
              printf "Directory name: "
              read ans
              mkdir -p "$ans"
            }}
          '';
        };
        keybindings = {
          "." = "set hidden!";
          D = "delete";
          "<enter>" = "open";
        };
      };
    };
  };
}
