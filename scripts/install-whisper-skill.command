#!/usr/bin/env bash
set -euo pipefail

DEFAULT_BASE_URL="https://api.openai.com/v1"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SOURCE_SKILL_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

if [ -n "${CODEX_HOME:-}" ]; then
  DEFAULT_INSTALL_DIR="$CODEX_HOME/skills/whisper"
elif [ -n "${HOME:-}" ]; then
  DEFAULT_INSTALL_DIR="$HOME/.codex/skills/whisper"
else
  DEFAULT_INSTALL_DIR=""
fi

if [ -n "${XDG_CONFIG_HOME:-}" ]; then
  DEFAULT_CONFIG_FILE="$XDG_CONFIG_HOME/whisper/openai-official.env"
elif [ -n "${HOME:-}" ]; then
  DEFAULT_CONFIG_FILE="$HOME/.config/whisper/openai-official.env"
else
  DEFAULT_CONFIG_FILE=""
fi

INSTALL_DIR="$DEFAULT_INSTALL_DIR"
CONFIG_FILE="$DEFAULT_CONFIG_FILE"
SKILL_ONLY=""
NO_GUI=""
USE_GUI=""
API_KEY=""
BASE_URL=""

usage() {
  cat <<'USAGE'
Usage:
  install-whisper-skill.command [options]

Options:
  --skill-only         Install files; configure a key later or use --ask-key.
  --no-gui             Use hidden terminal input instead of macOS dialogs.
  --install-dir PATH   Override the Codex skill installation directory.
  --config-file PATH   Override the credential config file.
  -h, --help           Show this help.

The API key is never accepted as a command-line argument.
USAGE
}

die() {
  printf 'Error: %s\n' "$*" >&2
  exit 1
}

trim_trailing_slashes() {
  local value="$1"
  while [ "${value%/}" != "$value" ]; do
    value="${value%/}"
  done
  printf '%s' "$value"
}

prompt_with_dialogs() {
  set +e
  API_KEY="$(osascript <<'APPLESCRIPT'
tell application "System Events"
  activate
  set keyDialog to display dialog "請輸入 OpenAI 相容服務的 API Key。金鑰只會儲存在這台裝置。" default answer "" with hidden answer buttons {"取消", "繼續"} default button "繼續" cancel button "取消" with title "安裝 Whisper Skill"
  return text returned of keyDialog
end tell
APPLESCRIPT
)"
  local key_status=$?
  set -e
  [ "$key_status" -eq 0 ] || exit 130

  set +e
  BASE_URL="$(osascript - "$DEFAULT_BASE_URL" <<'APPLESCRIPT'
on run argv
  tell application "System Events"
    activate
    set endpointDialog to display dialog "請確認 API Base URL：" default answer (item 1 of argv) buttons {"取消", "安裝"} default button "安裝" cancel button "取消" with title "安裝 Whisper Skill"
    return text returned of endpointDialog
  end tell
end run
APPLESCRIPT
)"
  local endpoint_status=$?
  set -e
  [ "$endpoint_status" -eq 0 ] || exit 130
}

prompt_in_terminal() {
  printf 'API Key（輸入內容不會顯示）: ' >&2
  IFS= read -r -s API_KEY || die "Unable to read API key"
  printf '\nAPI Base URL [%s]: ' "$DEFAULT_BASE_URL" >&2
  IFS= read -r BASE_URL || die "Unable to read API Base URL"
  BASE_URL="${BASE_URL:-$DEFAULT_BASE_URL}"
}

write_config() {
  local config_dir
  local config_tmp
  config_dir="$(dirname "$CONFIG_FILE")"
  mkdir -p "$config_dir"
  umask 077
  config_tmp="$(mktemp "$config_dir/.openai.env.tmp.XXXXXX")"
  {
    printf 'OPENAI_API_KEY=%q\n' "$API_KEY"
    printf 'OPENAI_BASE_URL=%q\n' "$BASE_URL"
  } >"$config_tmp"
  chmod 600 "$config_tmp"
  mv "$config_tmp" "$CONFIG_FILE"
}

install_skill() {
  local resolved_source
  local resolved_destination

  mkdir -p "$INSTALL_DIR"
  resolved_source="$(cd "$SOURCE_SKILL_DIR" && pwd)"
  resolved_destination="$(cd "$INSTALL_DIR" && pwd)"
  if [ "$resolved_source" = "$resolved_destination" ]; then
    return
  fi

  mkdir -p "$INSTALL_DIR/evals" "$INSTALL_DIR/scripts" "$INSTALL_DIR/references"
  cp "$SOURCE_SKILL_DIR/README.md" "$INSTALL_DIR/"
  cp "$SOURCE_SKILL_DIR/references/local.md" "$INSTALL_DIR/references/"
  cp "$SOURCE_SKILL_DIR/scripts/whisper-transcribe-local" "$SOURCE_SKILL_DIR/scripts/transcribe_local.py" "$INSTALL_DIR/scripts/"
  cp "$SOURCE_SKILL_DIR/SKILL.md" "$INSTALL_DIR/SKILL.md"
  cp "$SOURCE_SKILL_DIR/evals/evals.json" "$INSTALL_DIR/evals/evals.json"
  cp "$SOURCE_SKILL_DIR/scripts/whisper-transcribe" "$INSTALL_DIR/scripts/whisper-transcribe"
  cp "$SOURCE_SKILL_DIR/scripts/test-whisper-transcribe.sh" "$INSTALL_DIR/scripts/test-whisper-transcribe.sh"
  cp "$SOURCE_SKILL_DIR/scripts/install-whisper-skill.command" "$INSTALL_DIR/scripts/install-whisper-skill.command"
  cp "$SOURCE_SKILL_DIR/scripts/test-install-whisper-skill.sh" "$INSTALL_DIR/scripts/test-install-whisper-skill.sh"
  chmod +x "$INSTALL_DIR/scripts/"*
}

show_completion() {
  local missing=""
  local dependency
  for dependency in curl ffmpeg jq; do
    if ! command -v "$dependency" >/dev/null 2>&1; then
      missing="${missing}${missing:+, }$dependency"
    fi
  done

  if [ -n "$USE_GUI" ]; then
    osascript - "$INSTALL_DIR" "$CONFIG_FILE" "$missing" <<'APPLESCRIPT'
on run argv
  set installPath to item 1 of argv
  set configPath to item 2 of argv
  set missingTools to item 3 of argv
  set messageText to "Whisper Skill 已安裝。" & return & return & "Skill：" & installPath & return & "設定：" & configPath
  if missingTools is not "" then
    set messageText to messageText & return & return & "仍需安裝：" & missingTools
  end if
  tell application "System Events"
    activate
    display dialog messageText buttons {"完成"} default button "完成" with title "安裝 Whisper Skill"
  end tell
end run
APPLESCRIPT
  else
    printf 'Whisper Skill installed at: %s\n' "$INSTALL_DIR"
    printf 'Credential config written to: %s\n' "$CONFIG_FILE"
    if [ -n "$missing" ]; then
      printf 'Missing runtime dependencies: %s\n' "$missing" >&2
    fi
  fi
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --skill-only) SKILL_ONLY=1; shift ;;
    --no-gui)
      NO_GUI="1"
      shift
      ;;
    --install-dir)
      [ "$#" -ge 2 ] || die "--install-dir requires a path"
      INSTALL_DIR="${2:-}"
      shift 2
      ;;
    --config-file)
      [ "$#" -ge 2 ] || die "--config-file requires a path"
      CONFIG_FILE="${2:-}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      die "Unknown option: $1"
      ;;
  esac
done

[ -n "$INSTALL_DIR" ] || die "Cannot determine the install directory"
[ -n "$CONFIG_FILE" ] || die "Cannot determine the config file path"
[ -d "$SOURCE_SKILL_DIR/scripts" ] || die "Installer must remain inside the Whisper skill folder"

if [ -n "$SKILL_ONLY" ]; then
  install_skill
  printf 'Installed: %s\n' "$INSTALL_DIR"
  exit 0
fi

if [ -z "$NO_GUI" ] && [ "$(uname -s)" = "Darwin" ] && command -v osascript >/dev/null 2>&1; then
  USE_GUI="1"
  prompt_with_dialogs
else
  prompt_in_terminal
fi

[ -n "$API_KEY" ] || die "API key cannot be empty"
BASE_URL="$(trim_trailing_slashes "$BASE_URL")"
case "$BASE_URL" in
  http://*|https://*) ;;
  *) die "API Base URL must start with http:// or https://" ;;
esac

write_config
install_skill
show_completion
