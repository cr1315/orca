#!/bin/zsh
# Install an unsigned fork build (or the official release) of Orca into /Applications on Apple Silicon macOS.
# The current /Applications/Orca.app and the profile are backed up first; --rollback restores the latest official backup.
# Launchpad lists backups too (even as Orca.app.bak), so Orca is only ever started by path.
# Afterwards Orca is started and every SSH server it manages is force-updated to the build it bundles;
# terminals survive that restart, but chats on those servers lose their current turn.
# See cr1315/orca#2.
#
#   install-orca-macos.zsh --tag <tag>        fork Release asset orca-macos-arm64.dmg (public; no auth)
#   install-orca-macos.zsh --run <run-id>     fork-build run artifact (needs an api.github.com entry in ~/.netrc)
#   install-orca-macos.zsh --dmg <path>       a dmg already on disk
#   install-orca-macos.zsh --official         latest official release from stablyai/orca
#   install-orca-macos.zsh --rollback         restore the newest backed-up official Orca.app
#   --no-profile-backup                       skip copying ~/Library/Application Support/orca
#   --no-launch                               only install; do not start Orca or update its servers
set -euo pipefail

FORK_REPO=cr1315/orca
OFFICIAL_REPO=stablyai/orca
APP=/Applications/Orca.app
PROFILE="$HOME/Library/Application Support/orca"
BACKUPS="$HOME/OrcaBackups"
BACKUP_APP=Orca.app.bak
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
DMG_ASSET=orca-macos-arm64.dmg

die() { print -u2 -- "error: $*"; exit 1; }
info() { print -- "==> $*"; }

mode="" arg="" backup_profile=1 launch=1 update_servers=1
while (( $# )); do
  case "$1" in
    --tag|--run|--dmg) mode=${1#--}; arg=${2:-}; [[ -n $arg ]] || die "$1 needs a value"; shift 2 ;;
    --official|--rollback) mode=${1#--}; shift ;;
    --no-profile-backup) backup_profile=0; shift ;;
    --no-launch) launch=0; shift ;;
    *) die "unknown argument: $1" ;;
  esac
done
[[ -n $mode ]] || die "choose one of --tag, --run, --dmg, --official, --rollback"
[[ $(uname -s) == Darwin && $(uname -m) == arm64 ]] || die "this installs the arm64 macOS build only"

app_version() { /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$1/Contents/Info.plist" 2>/dev/null || print unknown; }

# Replacing a running bundle breaks the live app; Orca must be quit (and its menu bar helper with it).
# Checked right before the replacement, so Orca can stay open while the download runs.
require_orca_quit() {
  if pgrep -f "^$APP/" >/dev/null; then
    die "Orca is running. Quit it (Cmd+Q) and run this again."
  fi
}

backup_current() {
  local dest="$BACKUPS/$(date +%Y%m%d-%H%M%S)"
  mkdir -p "$dest"
  if [[ -d $APP ]]; then
    info "Backing up $APP ($(app_version $APP)) to $dest/$BACKUP_APP"
    # Unregister before the move, so LaunchServices does not keep the backup as an Orca it can open.
    "$LSREGISTER" -u "$APP" 2>/dev/null || true
    mv "$APP" "$dest/$BACKUP_APP"
  fi
  if (( backup_profile )) && [[ -d $PROFILE ]]; then
    info "Backing up the profile ($(du -sh "$PROFILE" | cut -f1)) to $dest/profile"
    # The terminal daemon outlives Cmd+Q, so its live sockets stay in the profile; ditto cannot copy them and they mean nothing restored.
    local err=$work/profile-backup.err
    ditto "$PROFILE" "$dest/profile" 2>"$err" || { cat "$err" >&2; die "profile backup failed"; }
    grep -v ': Operation not supported on socket$' "$err" >&2 || true
  fi
}

attach_dmg() {
  local dmg=$1 mnt=$2
  # macOS 26 deprecates hdiutil attach in favor of diskutil image, which earlier releases lack.
  if (( ${$(sw_vers -productVersion)%%.*} >= 26 )); then
    diskutil image attach --mountOptions nobrowse --readOnly --mountPoint "$mnt" "$dmg" >/dev/null
  else
    hdiutil attach -nobrowse -readonly -noautoopen -mountpoint "$mnt" "$dmg" >/dev/null
  fi
}

install_dmg() {
  local dmg=$1 mnt
  require_orca_quit
  mnt=$(mktemp -d /tmp/orca-dmg.XXXXXX)
  info "Mounting $dmg"
  attach_dmg "$dmg" "$mnt"
  [[ -d $mnt/Orca.app ]] || { hdiutil detach -quiet "$mnt"; die "no Orca.app in $dmg"; }
  backup_current
  info "Copying Orca.app into /Applications"
  ditto "$mnt/Orca.app" "$APP"
  hdiutil detach -quiet "$mnt"
  rmdir "$mnt" 2>/dev/null || true
  # Unsigned and not notarized: drop quarantine so Gatekeeper does not reject it as damaged.
  xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true
  "$LSREGISTER" -f "$APP" 2>/dev/null || true
  info "Installed $(app_version $APP)"
  codesign -dv "$APP" 2>&1 | grep -E '^(Identifier|Signature|TeamIdentifier)=' || true
}

work=$(mktemp -d /tmp/orca-install.XXXXXX)
trap 'rm -rf "$work"' EXIT

case $mode in
  tag)
    info "Downloading $DMG_ASSET from $FORK_REPO release $arg"
    curl -fL --progress-bar -o "$work/$DMG_ASSET" "https://github.com/$FORK_REPO/releases/download/$arg/$DMG_ASSET"
    install_dmg "$work/$DMG_ASSET"
    ;;
  run)
    info "Looking up the macOS artifact of run $arg"
    curl -fsS --netrc -o "$work/artifacts.json" "https://api.github.com/repos/$FORK_REPO/actions/runs/$arg/artifacts?per_page=100"
    # JXA ships with macOS; /usr/bin/python3 may only be a stub that prompts for developer tools.
    url=$(osascript -l JavaScript -e 'function run(argv) {
      ObjC.import("Foundation")
      const text = $.NSString.stringWithContentsOfFileEncodingError(argv[0], $.NSUTF8StringEncoding, null).js
      const hit = JSON.parse(text).artifacts.find((a) => a.name.startsWith("orca-mac-arm64-") && !a.expired)
      return hit ? hit.archive_download_url : ""
    }' "$work/artifacts.json")
    [[ -n $url ]] || die "run $arg has no unexpired orca-mac-arm64-* artifact"
    curl -fL --netrc --progress-bar -o "$work/artifact.zip" "$url"
    ditto -x -k "$work/artifact.zip" "$work/artifact"
    install_dmg "$work/artifact/$DMG_ASSET"
    ;;
  dmg)
    [[ -f $arg ]] || die "no such file: $arg"
    install_dmg "$arg"
    ;;
  official)
    info "Downloading the latest official $DMG_ASSET from $OFFICIAL_REPO"
    curl -fL --progress-bar -o "$work/$DMG_ASSET" "https://github.com/$OFFICIAL_REPO/releases/latest/download/$DMG_ASSET"
    install_dmg "$work/$DMG_ASSET"
    ;;
  rollback)
    # Newest backup whose version is an official release (fork builds carry a -local suffix).
    pick=""
    for d in "$BACKUPS"/*(N/On); do
      if [[ -d $d/$BACKUP_APP && $(app_version "$d/$BACKUP_APP") != *-local* ]]; then
        pick=$d
        break
      fi
    done
    [[ -n $pick ]] || die "no backed-up official Orca.app under $BACKUPS; use --official instead"
    backup_profile=0
    # Forcing would push this older app's server over the newer one the host runs.
    update_servers=0
    require_orca_quit
    backup_current
    info "Restoring $(app_version "$pick/$BACKUP_APP") from $pick"
    ditto "$pick/$BACKUP_APP" "$APP"
    "$LSREGISTER" -f "$APP" 2>/dev/null || true
    info "The profile is left as is; its backup from that install is $pick/profile"
    ;;
esac

# The CLI inside the new bundle launches that bundle by path and asks it to update, so Orca must run first.
# ORCA_CLI_COMMAND (set in Orca terminals) would hand the call to another install's CLI.
orca_cli() { env -u ORCA_CLI_COMMAND "$APP/Contents/Resources/bin/orca" "$@"; }

update_managed_servers() {
  local ids id failed=0
  orca_cli environment list --json >"$work/environments.json" || return 1
  ids=$(osascript -l JavaScript -e 'function run(argv) {
    ObjC.import("Foundation")
    const text = $.NSString.stringWithContentsOfFileEncodingError(argv[0], $.NSUTF8StringEncoding, null).js
    return JSON.parse(text).result.environments
      .filter((e) => e.orcadDeployment && e.orcadDeployment.kind !== "wsl")
      .map((e) => e.id).join("\n")
  }' "$work/environments.json")
  [[ -n $ids ]] || { info "No SSH servers managed by Orca"; return 0; }
  for id in ${(f)ids}; do
    info "Updating server $id"
    orca_cli environment update --environment "$id" --force --yes || { print -u2 -- "warning: server $id was not updated"; failed=1; }
  done
  return $failed
}

info "Done. Before connecting a host, set Settings > Updates to off while on a fork build, and back to on after rollback."
if (( ! launch )); then
  info "Start it with: open $APP"
  exit 0
fi
info "Starting $APP"
orca_cli open >/dev/null
rc=0
if (( update_servers )); then
  update_managed_servers || rc=1
fi
open "$APP"
exit $rc
