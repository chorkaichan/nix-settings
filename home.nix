{ config, lib, pkgs, inputs, ... }:

{
  imports = [ ./nvim.nix ./projects.nix ];
  # Home Manager needs a bit of information about you and the paths it should
  # manage.
  home.username = "kaito";
  home.homeDirectory = "/Users/kaito";

  # This value determines the Home Manager release that your configuration is
  # compatible with. This helps avoid breakage when a new Home Manager release
  # introduces backwards incompatible changes.
  #
  # You should not change this value, even if you update Home Manager. If you do
  # want to update the value, then make sure to first check the Home Manager
  # release notes.
  home.stateVersion = "26.05"; # Please read the comment before changing.

  # The home.packages option allows you to install Nix packages into your
  # environment.
  home.packages = with pkgs; [
    tig
    ni # nr, nlx, nup など。lockfile を見て npm/yarn/pnpm/bun を使い分ける
    yarn # ni は yarn が無いと npm -g で入れようとするが、/nix/store には書けないので Nix で入れる
    nodejs # npm
    bun
    cocoapods # iOS の pod install 用（Podfile.lock の 1.16.2 と一致）
    maestro # モバイルアプリの UI テスト
    python3 # tsuzuri のスクリプトは Python 3.10 以上が要る（macOS の /usr/bin/python3 は 3.9）
    jdk21 # choral-lib の形式検証（formal/tickets/check.sh）で TLC を動かす
    # tsuzuri の閲覧アプリ。スキルに含まれないので、flake input のリポジトリから起動する
    (writeShellApplication {
      name = "tsuzuri-app";
      runtimeInputs = [ python3 ];
      text = ''
        export PYTHONDONTWRITEBYTECODE=1
        exec python3 ${inputs.tsuzuri}/app/server.py "$@"
      '';
    })
    # サプライチェーン攻撃対策として、公開から7日以上経ったリリースだけに
    # スキルの flake input を更新してから darwin-rebuild switch する
    (writeShellApplication {
      name = "rebuild";
      runtimeInputs = [ curl jq gnused ];
      text = ''
        flake_dir="$HOME/.config/home-manager"
        min_age_days=7

        # 引数: flake input 名, GitHub の owner/repo
        update_input() {
          local input=$1 repo=$2 tag current
          tag=$(curl -fsSL "https://api.github.com/repos/$repo/releases?per_page=100" \
            | jq -r --argjson days "$min_age_days" '
                [.[] | select((.draft or .prerelease) | not)
                     | select((.published_at | fromdateiso8601) <= now - $days * 86400)]
                | sort_by(.published_at) | last | .tag_name // empty')
          current=$(sed -n "s|.*\"github:$repo/\([^\"]*\)\".*|\1|p" "$flake_dir/flake.nix")

          if [ -z "$tag" ]; then
            echo "$input: no release older than $min_age_days days; keeping $current" >&2
          elif [ "$tag" != "$current" ]; then
            echo "$input: $current -> $tag"
            sed -i "s|github:$repo/$current\"|github:$repo/$tag\"|" "$flake_dir/flake.nix"
            nix flake update "$input" --flake "$flake_dir"
          fi
        }

        update_input yomiyasu nanaism/yomiyasu
        update_input natural-japanese coji/natural-japanese
        update_input tsuzuri MaryCache/tsuzuri

        # 引数: flake input 名, GitHub の owner/repo, ブランチ
        # リリースの無いリポジトリは、7日以上前のコミットのうち最新のものに固定する
        update_commit() {
          local input=$1 repo=$2 branch=$3 cutoff sha current
          cutoff=$(jq -rn --argjson days "$min_age_days" 'now - $days * 86400 | todate')
          sha=$(curl -fsSL "https://api.github.com/repos/$repo/commits?sha=$branch&until=$cutoff&per_page=1" \
            | jq -r '.[0].sha // empty')
          current=$(sed -n "s|.*\"github:$repo/\([^\"]*\)\".*|\1|p" "$flake_dir/flake.nix")

          if [ -z "$sha" ]; then
            echo "$input: no commit older than $min_age_days days; keeping $current" >&2
          elif [ "$sha" != "$current" ]; then
            echo "$input: $current -> $sha"
            sed -i "s|github:$repo/$current\"|github:$repo/$sha\"|" "$flake_dir/flake.nix"
            nix flake update "$input" --flake "$flake_dir"
          fi
        }

        update_commit cursor-plugins cursor/plugins main
        update_commit japanese-guard minorun365/claude-code-japanese-guard main

        sudo darwin-rebuild switch --flake "$flake_dir" "$@"
      '';
    })
  ];

  programs.claude-code = {
    enable = true;
    package = null; # 本体は Homebrew cask で管理
    # ~/.claude/settings.json は Nix store へのシンボリックリンクになるので、
    # /config などで変えた値は保存されない。変更はここに書く
    settings = {
      tui = "fullscreen";
      theme = "dark";
      editorMode = "vim";
      switchModelsOnFlag = false;
      agentPushNotifEnabled = true;
      remoteControlAtStartup = true;
      env = {
        # tsuzuri の init がリポジトリの .gitignore に *.tsuzuri/ を足さないようにする。
        # 代わりに programs.git.ignores で全体の ignore に入れている
        TSUZURI_NO_GITIGNORE = "1";
      };
      # claude plugin marketplace add soundonlive/project-onlive に相当
      extraKnownMarketplaces = {
        onlive = {
          source = {
            source = "github";
            repo = "soundonlive/project-onlive";
          };
        };
        # pstack はプロジェクトごとに .claude/settings.json で有効にする
        cursor-plugins = {
          source = {
            source = "directory";
            path = "${inputs.cursor-plugins}";
          };
        };
      };
      enabledPlugins = {
        "vercel@claude-plugins-official" = true;
        # Sentry 公式のプラグイン (getsentry/plugin-claude)。Sentry MCP が入っていて、
        # 初回に /mcp から OAuth でログインする。programs.claude-code.mcpServers は
        # package = null だと使えない (claude をラップして渡す仕組みのため) ので、プラグインで入れる
        "sentry@claude-plugins-official" = true;
        "backstage@onlive" = true;
      };
      # 応答が英語になったら、ターンの終わりに日本語で書き直させる (minorun365/claude-code-japanese-guard)。
      # PreToolUse はデスクトップアプリの「次の一手」の箱を、英語のまま出る前に止める。
      # 英訳や英語の文章を頼んだターンは、ラッパーが hook を素通りさせる
      hooks =
        let
          japaneseGuard = {
            type = "command";
            command = "${pkgs.python3}/bin/python3 ${./claude/japanese-guard-wrapper.py} ${inputs.japanese-guard}/hooks/japanese-guard.py";
          };
        in
        {
          Stop = [ { hooks = [ japaneseGuard ]; } ];
          PreToolUse = [
            {
              matcher = "mcp__.*__wrap_up";
              hooks = [ japaneseGuard ];
            }
          ];
        };
    };
    skills = {
      yomiyasu = "${inputs.yomiyasu}/skills/yomiyasu";
      natural-japanese = "${inputs.natural-japanese}/skills/natural-japanese";
      tsuzuri = "${inputs.tsuzuri}/skills/tsuzuri";
    };
    # ~/.claude/CLAUDE.md（すべてのプロジェクトに効く指示）
    context = ./claude/CLAUDE.md;
  };

  # enabledPlugins は有効にするだけで、プラグインを入れはしない。
  # switch のたびに、まだ入っていないプラグインを claude plugin install で入れ、
  # updatedPlugins に挙げたプラグインは claude plugin update で最新に上げる。
  # install と update は settings.json を書き換えようとし、Nix store へのリンクのままだと失敗するので、
  # その間だけ書き込めるコピーに差し替え、終わったらリンクに戻す (中身の変更は捨てる)
  home.activation.claudePlugins =
    let
      enabledPlugins = lib.attrNames (
        lib.filterAttrs (_: enabled: enabled) config.programs.claude-code.settings.enabledPlugins
      );
      # 社内のプラグインは7日待たずに最新を使う。onlive のマーケットプレイスを Nix で
      # コミットに固定しないのは、soundonlive/workspace の .claude/settings.json が
      # 同じ名前で github のソースを宣言していて、ディレクトリのソースと食い違うため
      updatedPlugins = [ "backstage@onlive" ];
    in
    lib.hm.dag.entryAfter [ "linkGeneration" ] ''
      claudeBin=/opt/homebrew/bin/claude
      claudeSettings="$HOME/.claude/settings.json"
      installedPlugins="$HOME/.claude/plugins/installed_plugins.json"

      missingPlugins=()
      for plugin in ${lib.escapeShellArgs enabledPlugins}; do
        if [ ! -f "$installedPlugins" ] \
          || ! ${pkgs.jq}/bin/jq -e --arg p "$plugin" \
            '(.plugins[$p] // []) | any(.scope == "user")' "$installedPlugins" >/dev/null; then
          missingPlugins+=("$plugin")
        fi
      done

      outdatedPlugins=()
      for plugin in ${lib.escapeShellArgs updatedPlugins}; do
        case " ''${missingPlugins[*]} " in
          *" $plugin "*) ;;
          *) outdatedPlugins+=("$plugin") ;;
        esac
      done

      if [ ''${#missingPlugins[@]} -gt 0 ] || [ ''${#outdatedPlugins[@]} -gt 0 ]; then
        if [ ! -x "$claudeBin" ]; then
          warnEcho "claude が見つからないので、プラグインを入れられない: ''${missingPlugins[*]} ''${outdatedPlugins[*]}"
        else
          settingsTarget=$(readlink "$claudeSettings" || true)
          if [ -n "$settingsTarget" ]; then
            run rm -f "$claudeSettings"
            run install -m 644 "$settingsTarget" "$claudeSettings"
          fi
          for plugin in "''${missingPlugins[@]}"; do
            # 手元のマーケットプレイスの一覧が古いと見つからないので、先に更新する
            run env -u CLAUDE_CONFIG_DIR "$claudeBin" plugin marketplace update "''${plugin#*@}" >/dev/null 2>&1 || true
            run env -u CLAUDE_CONFIG_DIR "$claudeBin" plugin install "$plugin" \
              || warnEcho "プラグイン $plugin を入れられなかった。claude を一度起動してから switch し直す"
          done
          for plugin in "''${outdatedPlugins[@]}"; do
            run env -u CLAUDE_CONFIG_DIR "$claudeBin" plugin marketplace update "''${plugin#*@}" >/dev/null 2>&1 || true
            run env -u CLAUDE_CONFIG_DIR "$claudeBin" plugin update --scope user "$plugin" \
              || warnEcho "プラグイン $plugin を更新できなかった"
          done
          if [ -n "$settingsTarget" ]; then
            run ln -sfn "$settingsTarget" "$claudeSettings"
          fi
        fi
      fi
    '';

  programs.ssh = {
    enable = true;
    enableDefaultConfig = false;
    settings."*" = {
      IdentityAgent = ''"~/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock"'';
    };
    # acappellabo のサーバー。22 番は閉じているので Cloudflare Tunnel + Access 経由で入る
    settings."ssh.acappellabo.com" = {
      ProxyCommand = "${pkgs.cloudflared}/bin/cloudflared access ssh --hostname %h";
      # 1Password に鍵が多いと順に試して MaxAuthTries を超えるので、使う鍵を公開鍵で指定する
      IdentityFile = "~/.ssh/acappellabo.pub";
      IdentitiesOnly = true;
    };
  };

  programs.git = {
    enable = true;
    # 旧 PC の ~/.config/git/ignore と同じ。Claude Code の個人設定をコミットしない
    ignores = [
      "**/.claude/settings.local.json"
      "*.tsuzuri/" # tsuzuri の記録フォルダ。執筆意図やコメントを公開しない
    ];
    settings = {
      user.name = "Kaito Kikuchi";
      user.email = "sin180degree@gmail.com";
      pull.rebase = false;
    };
  };

  programs.gh = {
    enable = true;
    settings.git_protocol = "ssh"; # SSH 鍵は 1Password のエージェントから使う
  };

  programs.ghostty = {
    enable = true;
    package = pkgs.ghostty-bin;
    enableZshIntegration = true;

    settings = {
      # カラースキーム
      theme = "Nightfox";

      # フォント
      font-family = "Cica";
      font-size = 20;
      font-feature = [ "-calt" "-dlig" ];  # リガチャを無効にする

      # ウィンドウ
      fullscreen = true;

      # キーバインド
      keybind = [
        "shift+enter=text:\\n"  # Shift+Enter で改行を送る
      ];
    };
  };

  programs.zsh = {
    enable = true;
    autosuggestion.enable = true;       # 履歴からのコマンド候補（zsh-autosuggestions）
    syntaxHighlighting.enable = true;   # コマンドの色分け
    history = {
      size = 10000;
      ignoreDups = true;
      share = true;                     # 複数タブで履歴を共有
    };
    plugins = [
      {
        name = "zsh-vi-mode";           # 前の環境で使っていたviモード
        src = pkgs.zsh-vi-mode;
        file = "share/zsh-vi-mode/zsh-vi-mode.plugin.zsh";
      }
    ];
  };

  programs.starship.enable = true;      # プロンプト（Gitブランチ等を表示）
  programs.fzf.enable = true;           # Ctrl+Rで履歴をあいまい検索
  programs.zoxide.enable = true;        # z ディレクトリ名 で賢く移動

  # Home Manager is pretty good at managing dotfiles. The primary way to manage
  # plain files is through 'home.file'.
  home.file = {
    # 1Password にある acappellabo サーバー用 SSH キーの公開鍵。秘密鍵は 1Password から出さない
    ".ssh/acappellabo.pub".text = ''
      ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIByHMr1/raVkyY/F/h7pzj9sVqtRW6dWio33HeU688Sp
    '';

    # サプライチェーン攻撃対策として、公開から7日以上経ったバージョンだけを入れる（単位は秒）
    ".bunfig.toml".text = ''
      [install]
      minimumReleaseAge = 604800
    '';

    # # Building this configuration will create a copy of 'dotfiles/screenrc' in
    # # the Nix store. Activating the configuration will then make '~/.screenrc' a
    # # symlink to the Nix store copy.
    # ".screenrc".source = dotfiles/screenrc;

    # # You can also set the file content immediately.
    # ".gradle/gradle.properties".text = ''
    #   org.gradle.console=verbose
    #   org.gradle.daemon.idletimeout=3600000
    # '';
  };

  # Home Manager can also manage your environment variables through
  # 'home.sessionVariables'. These will be explicitly sourced when using a
  # shell provided by Home Manager. If you don't want to manage your shell
  # through Home Manager then you have to manually source 'hm-session-vars.sh'
  # located at either
  #
  #  ~/.nix-profile/etc/profile.d/hm-session-vars.sh
  #
  # or
  #
  #  ~/.local/state/nix/profiles/profile/etc/profile.d/hm-session-vars.sh
  #
  # or
  #
  #  /etc/profiles/per-user/kaito/etc/profile.d/hm-session-vars.sh
  #
  home.sessionVariables = {
    # EDITOR = "emacs";
    # サプライチェーン攻撃対策として、公開から7日以上経ったバージョンだけを入れる（単位は日）。
    # ~/.npmrc で設定すると読み取り専用になり npm login でトークンを書けなくなるので、環境変数にする
    npm_config_min_release_age = "7";
    # claude --chrome と同じく、Claude in Chrome を常に有効にして起動する
    CLAUDE_CODE_ENABLE_CFC = "1";
    # choral-lib の形式検証で使う TLC の jar。nixpkgs の tlaplus の版が上がっても変わらないよう、1.7.4 をハッシュで固定する
    TLA2TOOLS = "${pkgs.fetchurl {
      url = "https://github.com/tlaplus/tlaplus/releases/download/v1.7.4/tla2tools.jar";
      hash = "sha256-k2omIGHJFGlN/WaaVDviRXPEXVqg/yCouWsj0B4FDog=";
    }}";
  };

  # Let Home Manager install and manage itself.
  programs.home-manager.enable = true;
}
