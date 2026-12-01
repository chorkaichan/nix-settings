{ config, lib, pkgs, ... }:

# 作業するリポジトリを、どの Mac でも同じ場所 (ホームからの相対パス) にそろえる。
# switch のたびに、まだ無いものだけを clone する。すでにあるフォルダには触らない (pull も remote の書き換えもしない)。
# agent-cats の猫の cwd (apps/daemon/houses/<小屋>.json) は、ここに挙げた場所を指す。
let
  # ホームからの相対パス = clone 元
  projects = {
    "Desktop/projects/chorkaichan/agent-cats" = "git@github.com:chorkaichan/agent-cats.git";
    "Desktop/projects/chorkaichan/choral-lib" = "git@github.com:chorkaichan/choral-lib.git";
    "Desktop/projects/chorkaichan/chorkaichan.github.io" = "git@github.com:chorkaichan/chorkaichan.github.io.git";
    "Desktop/projects/musicolare/acappellabo-strapi" = "git@github.com:musicolare/acappellabo-strapi.git";
    "Desktop/projects/musicolare/ifcm-website" = "git@github.com:musicolare/ifcm-website.git";
    "Desktop/projects/musicolare/musicolare-homepage" = "git@github.com:musicolare/musicolare-homepage.git";
    "Desktop/projects/SOL/ntt-cid-frontend" = "git@github.com:AncarInsight/ancar-insight-frontend.git";
    "Desktop/projects/SOL/onlive.studio" = "git@github.com:soundonlive/onlive.studio.git";
    "Desktop/projects/SOL/project-onlive" = "git@github.com:soundonlive/project-onlive.git";
    "Desktop/projects/SOL/tomogo-mobile-guest" = "git@github.com:tomogo-dev-team/tomogo-mobile-guest.git";
    "Desktop/projects/SOL/workspace" = "git@github.com:soundonlive/workspace.git";
    "Desktop/projects/u-motion/u-concierge-js-api" = "git@github.com:u-motion/u-concierge-js-api.git";
    "Desktop/projects/u-motion/u-feed-api" = "https://github.com/u-motion/u-feed-api.git";
    "Desktop/projects/u-motion/u-motion-apps" = "https://github.com/u-motion/u-motion-apps.git";
  };

  git = "${pkgs.git}/bin/git";
  timeout = "${pkgs.coreutils}/bin/timeout";

  cloneOne = path: url: ''
    cloneProject ${lib.escapeShellArg path} ${lib.escapeShellArg url}
  '';
in
{
  # ~/.ssh/config (programs.ssh) と git の設定がリンクされてから clone する
  home.activation.cloneProjects = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    # darwin-rebuild は sudo 越しに動くので、SSH_AUTH_SOCK や GIT_SSH_COMMAND は引き継がれない。
    # agent-cats のデーモンの ssh-agent に鍵が入っていればそれを使い、無ければ ~/.ssh/config どおり 1Password のエージェントを使う。
    # 1Password の承認を待って止まらないよう、1 件ごとに時間を区切る。clone できなくても switch は続ける
    catsAgent="$HOME/.agent-cats/ssh-agent.sock"
    sshCommand="ssh -o BatchMode=yes -o ConnectTimeout=15"
    if [ -S "$catsAgent" ] && SSH_AUTH_SOCK="$catsAgent" /usr/bin/ssh-add -l >/dev/null 2>&1; then
      sshCommand="$sshCommand -o IdentityAgent=\"$catsAgent\""
    fi

    cloneProject() {
      local dest="$HOME/$1" url="$2"
      if [ -e "$dest" ]; then
        if [ ! -e "$dest/.git" ]; then
          warnEcho "$dest はあるが git リポジトリではないので、clone しない"
        fi
        return 0
      fi
      verboseEcho "clone: $url -> $dest"
      run mkdir -p "$(dirname "$dest")"
      if ! run env GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND="$sshCommand" \
        ${timeout} 600 ${git} clone --quiet "$url" "$dest"; then
        warnEcho "$url を $dest に clone できなかった。SSH 鍵か権限を確かめて switch し直す"
        run rm -rf "$dest"
      fi
    }

    ${lib.concatStrings (lib.mapAttrsToList cloneOne projects)}
  '';
}
