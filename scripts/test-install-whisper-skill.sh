#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INSTALLER="$SCRIPT_DIR/install-whisper-skill.command"

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

assert_file() {
  [ -s "$1" ] || fail "expected non-empty file: $1"
}

file_mode() {
  if stat -f '%Lp' "$1" >/dev/null 2>&1; then
    stat -f '%Lp' "$1"
  else
    stat -c '%a' "$1"
  fi
}

test -x "$INSTALLER" || fail "missing executable installer: $INSTALLER"
bash -n "$INSTALLER"

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

INSTALL_DIR="$TMP_ROOT/codex/skills/whisper"
CONFIG_FILE="$TMP_ROOT/config/whisper/openai-official.env"
LOG_FILE="$TMP_ROOT/install.log"

printf 'stub-secret\n\n' | "$INSTALLER" \
  --no-gui \
  --install-dir "$INSTALL_DIR" \
  --config-file "$CONFIG_FILE" >"$LOG_FILE" 2>&1

assert_file "$INSTALL_DIR/SKILL.md"
assert_file "$INSTALL_DIR/scripts/whisper-transcribe"
assert_file "$INSTALL_DIR/scripts/install-whisper-skill.command"
assert_file "$CONFIG_FILE"
test -x "$INSTALL_DIR/scripts/whisper-transcribe" || fail "installed CLI is not executable"
grep -Fq 'UPLOAD_FILE_TOO_LARGE' "$INSTALL_DIR/scripts/whisper-transcribe" \
  || fail "installed CLI is missing the upload preflight contract"
grep -Fq 'Required Agent Workflow' "$INSTALL_DIR/SKILL.md" \
  || fail "installed skill is missing the output-choice workflow"
grep -Fq 'Required Agent Installation Workflow' "$INSTALL_DIR/SKILL.md" \
  || fail "installed skill is missing the post-install configuration workflow"
grep -Fq 'do not add `--no-gui`' "$INSTALL_DIR/SKILL.md" \
  || fail "installed skill does not require the macOS configuration dialogs"
[ "$(file_mode "$CONFIG_FILE")" = "600" ] || fail "config file mode is not 600"
if grep -Fq 'stub-secret' "$LOG_FILE"; then
  fail "installer logged the API key"
fi

unset OPENAI_API_KEY OPENAI_BASE_URL
# shellcheck disable=SC1090
source "$CONFIG_FILE"
[ "$OPENAI_API_KEY" = "stub-secret" ] || fail "API key did not round-trip"
[ "$OPENAI_BASE_URL" = "https://api.openai.com/v1" ] || fail "default Base URL was not saved"

# shellcheck disable=SC2016
SPECIAL_KEY='stub secret $value "quoted"'
CUSTOM_CONFIG="$TMP_ROOT/custom/whisper/openai-official.env"
printf '%s\n%s\n' "$SPECIAL_KEY" 'https://provider.example/v1/' | "$INSTALLER" \
  --no-gui \
  --install-dir "$INSTALL_DIR" \
  --config-file "$CUSTOM_CONFIG" >"$TMP_ROOT/custom.log" 2>&1

unset OPENAI_API_KEY OPENAI_BASE_URL
# shellcheck disable=SC1090
source "$CUSTOM_CONFIG"
[ "$OPENAI_API_KEY" = "$SPECIAL_KEY" ] || fail "special API key did not round-trip"
[ "$OPENAI_BASE_URL" = "https://provider.example/v1" ] || fail "custom Base URL was not normalized"
if grep -Fq "$SPECIAL_KEY" "$TMP_ROOT/custom.log"; then
  fail "installer logged the special API key"
fi

INVALID_CONFIG="$TMP_ROOT/invalid/whisper/openai-official.env"
if printf 'stub-secret\nftp://invalid.example\n' | "$INSTALLER" \
  --no-gui \
  --install-dir "$INSTALL_DIR" \
  --config-file "$INVALID_CONFIG" >"$TMP_ROOT/invalid.log" 2>&1; then
  fail "invalid Base URL unexpectedly succeeded"
fi
test ! -e "$INVALID_CONFIG" || fail "invalid run wrote a config file"

printf 'All install-whisper-skill tests passed.\n'
