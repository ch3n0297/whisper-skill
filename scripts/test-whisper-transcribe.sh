#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLI="$SCRIPT_DIR/whisper-transcribe"

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

assert_file() {
  [ -s "$1" ] || fail "expected non-empty file: $1"
}

assert_contains() {
  local file="$1"
  local pattern="$2"
  grep -Fq "$pattern" "$file" || fail "expected $file to contain: $pattern"
}

assert_not_contains() {
  local file="$1"
  local pattern="$2"
  if grep -Fq "$pattern" "$file"; then
    fail "expected $file not to contain: $pattern"
  fi
}

assert_json() {
  local file="$1"
  local query="$2"
  jq -e "$query" "$file" >/dev/null || fail "jq assertion failed for $file: $query"
}

write_stubs() {
  local stub_dir="$1"
  mkdir -p "$stub_dir"

  cat >"$stub_dir/ffmpeg" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"${WHISPER_TEST_LOG_DIR}/ffmpeg.args"
out="${@: -1}"
mkdir -p "$(dirname "$out")"
if [ -n "${WHISPER_TEST_FFMPEG_BYTES:-}" ]; then
  bytes="$WHISPER_TEST_FFMPEG_BYTES"
  dd if=/dev/zero of="$out" bs=1 count=1 seek="$((bytes - 1))" 2>/dev/null
else
  printf 'fake wav\n' >"$out"
fi
STUB

  cat >"$stub_dir/curl" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"${WHISPER_TEST_LOG_DIR}/curl.args"
out=""
format=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    -o)
      out="$2"
      shift 2
      ;;
    -F)
      case "$2" in
        response_format=*) format="${2#response_format=}" ;;
      esac
      shift 2
      ;;
    *)
      shift
      ;;
  esac
done
[ -n "$out" ] || { printf 'HTTP_STATUS=599\n'; exit 0; }
case "${WHISPER_TEST_CURL_MODE:-success}" in
  reject_verbose)
    if [ "$format" = "verbose_json" ]; then
      printf '{"error":{"message":"response_format verbose_json is not supported"}}\n' >"$out"
      printf 'HTTP_STATUS=400\n'
    else
      printf '{"text":"fallback ok"}\n' >"$out"
      printf 'HTTP_STATUS=200\n'
    fi
    ;;
  success)
    printf '{"text":"hello transcript","language":"english","duration":2.5,"segments":[{"start":0,"end":2.5,"text":"hello transcript"}]}\n' >"$out"
    printf 'HTTP_STATUS=200\n'
    ;;
  empty)
    printf '{"text":""}\n' >"$out"
    printf 'HTTP_STATUS=200\n'
    ;;
  too_large)
    printf '{"error":{"message":"request entity too large"}}\n' >"$out"
    printf 'HTTP_STATUS=413\n'
    ;;
  *)
    printf '{"error":{"message":"unknown stub mode"}}\n' >"$out"
    printf 'HTTP_STATUS=500\n'
    ;;
esac
STUB

  chmod +x "$stub_dir/ffmpeg" "$stub_dir/curl"
}

make_input() {
  local file="$1"
  printf 'fake mov\n' >"$file"
}

run_with_stubs() {
  local work="$1"
  local mode="${2:-success}"
  shift 2 || true
  mkdir -p "$work/logs"
  : >"$work/logs/curl.args"
  : >"$work/logs/ffmpeg.args"
  WHISPER_TEST_LOG_DIR="$work/logs" \
  WHISPER_TEST_CURL_MODE="$mode" \
  WHISPER_TEST_FFMPEG_BYTES="${WHISPER_TEST_FFMPEG_BYTES:-}" \
  PATH="$STUB_DIR:$PATH" \
  "$CLI" "$@"
}

test -x "$CLI" || fail "missing executable CLI: $CLI"

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

STUB_DIR="$TMP_ROOT/bin"
write_stubs "$STUB_DIR"

INPUT="$TMP_ROOT/input.mov"
ENV_FILE="$TMP_ROOT/openai.env"
make_input "$INPUT"
printf 'OPENAI_API_KEY=stub-secret\n' >"$ENV_FILE"

OUT1="$TMP_ROOT/out-default"
run_with_stubs "$TMP_ROOT/default" success "$INPUT" --env-file "$ENV_FILE" --out-dir "$OUT1"
RUN1="$(find "$OUT1" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
[ -n "$RUN1" ] || fail "default run directory not created"
assert_file "$RUN1/transcript.txt"
assert_file "$RUN1/segments.txt"
assert_file "$RUN1/response.json"
assert_file "$RUN1/response.raw"
assert_file "$RUN1/request.json"
assert_file "$RUN1/preflight.json"
assert_file "$RUN1/stderr.log"
assert_contains "$RUN1/transcript.txt" "hello transcript"
assert_json "$RUN1/request.json" '.base_url == "https://api.openai.com/v1"'
assert_json "$RUN1/request.json" '.endpoint == "https://api.openai.com/v1/audio/transcriptions"'
assert_json "$RUN1/request.json" '.model == "gpt-transcribe"'
assert_json "$RUN1/request.json" '.response_format == "json"'
assert_json "$RUN1/request.json" '.sent_language == false'
assert_json "$RUN1/request.json" '.sent_prompt == false'
assert_json "$RUN1/request.json" '.max_upload_mib == 24'
assert_json "$RUN1/preflight.json" '.status == "ready"'
assert_json "$RUN1/preflight.json" '.reason_code == null'
assert_json "$RUN1/preflight.json" '.request_allowed == true'
assert_json "$RUN1/preflight.json" '.api_request_sent == null'
assert_not_contains "$RUN1/request.json" "stub-secret"
assert_not_contains "$RUN1/preflight.json" "stub-secret"
assert_contains "$TMP_ROOT/default/logs/curl.args" "https://api.openai.com/v1/audio/transcriptions"
assert_contains "$TMP_ROOT/default/logs/curl.args" "model=gpt-transcribe"
assert_contains "$TMP_ROOT/default/logs/curl.args" "response_format=json"
assert_not_contains "$TMP_ROOT/default/logs/curl.args" "prompt="
assert_not_contains "$TMP_ROOT/default/logs/curl.args" "language=zh"

OUT2="$TMP_ROOT/out-fallback"
run_with_stubs "$TMP_ROOT/fallback" reject_verbose "$INPUT" --response-format verbose_json --env-file "$ENV_FILE" --out-dir "$OUT2"
RUN2="$(find "$OUT2" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
[ -n "$RUN2" ] || fail "fallback run directory not created"
assert_contains "$RUN2/transcript.txt" "fallback ok"
assert_json "$RUN2/request.json" '.response_format == "json"'
assert_json "$RUN2/request.json" '.fallback_response_format == "json"'
assert_contains "$TMP_ROOT/fallback/logs/curl.args" "response_format=verbose_json"
assert_contains "$TMP_ROOT/fallback/logs/curl.args" "response_format=json"

OUT3="$TMP_ROOT/out-missing-key"
mkdir -p "$TMP_ROOT/missing-key/logs"
: >"$TMP_ROOT/missing-key/logs/ffmpeg.args"
: >"$TMP_ROOT/missing-key/logs/curl.args"
if env -u OPENAI_API_KEY -u OPENAI_BASE_URL \
  XDG_CONFIG_HOME="$TMP_ROOT/no-config" \
  WHISPER_TEST_LOG_DIR="$TMP_ROOT/missing-key/logs" \
  WHISPER_TEST_CURL_MODE=success \
  PATH="$STUB_DIR:$PATH" \
  "$CLI" "$INPUT" --out-dir "$OUT3" >"$TMP_ROOT/missing-key.out" 2>&1; then
  fail "missing key run unexpectedly succeeded"
fi
assert_contains "$TMP_ROOT/missing-key.out" "OPENAI_API_KEY"
assert_not_contains "$TMP_ROOT/missing-key.out" "stub-secret"

NO_CURL_BIN="$TMP_ROOT/no-curl-bin"
mkdir -p "$NO_CURL_BIN"
ln -s /bin/bash "$NO_CURL_BIN/bash"
ln -s /bin/mkdir "$NO_CURL_BIN/mkdir"
ln -s /bin/date "$NO_CURL_BIN/date"
ln -s /usr/bin/mktemp "$NO_CURL_BIN/mktemp"
ln -s /usr/bin/basename "$NO_CURL_BIN/basename"
ln -s /usr/bin/dirname "$NO_CURL_BIN/dirname"
ln -s /usr/bin/jq "$NO_CURL_BIN/jq"
ln -s /usr/bin/stat "$NO_CURL_BIN/stat"
ln -s /usr/bin/tr "$NO_CURL_BIN/tr"
ln -s "$STUB_DIR/ffmpeg" "$NO_CURL_BIN/ffmpeg"
mkdir -p "$TMP_ROOT/no-curl/logs"
: >"$TMP_ROOT/no-curl/logs/ffmpeg.args"
: >"$TMP_ROOT/no-curl/logs/curl.args"
if env \
  OPENAI_API_KEY=stub-secret \
  WHISPER_TEST_LOG_DIR="$TMP_ROOT/no-curl/logs" \
  WHISPER_TEST_CURL_MODE=success \
  PATH="$NO_CURL_BIN" \
  "$CLI" "$INPUT" --out-dir "$TMP_ROOT/out-no-curl" >"$TMP_ROOT/no-curl.out" 2>&1; then
  fail "missing curl run unexpectedly succeeded"
fi
assert_contains "$TMP_ROOT/no-curl.out" "Missing dependency: curl"

OUT4="$TMP_ROOT/out-dry-run"
run_with_stubs "$TMP_ROOT/dry-run" success "$INPUT" --env-file "$ENV_FILE" --out-dir "$OUT4" --dry-run
RUN4="$(find "$OUT4" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
[ -n "$RUN4" ] || fail "dry-run directory not created"
assert_file "$RUN4/request.json"
assert_json "$RUN4/request.json" '.dry_run == true'
if [ -s "$TMP_ROOT/dry-run/logs/curl.args" ]; then
  fail "dry-run should not call curl"
fi

AUTO_CONFIG_HOME="$TMP_ROOT/auto-config"
mkdir -p "$AUTO_CONFIG_HOME/whisper" "$TMP_ROOT/auto-config-run/logs"
printf 'OPENAI_API_KEY=auto-config-secret\nOPENAI_BASE_URL=https://example.test/v1\n' >"$AUTO_CONFIG_HOME/whisper/openai-official.env"
: >"$TMP_ROOT/auto-config-run/logs/curl.args"
: >"$TMP_ROOT/auto-config-run/logs/ffmpeg.args"
OUT5="$TMP_ROOT/out-auto-config"
env -u OPENAI_API_KEY -u OPENAI_BASE_URL \
  XDG_CONFIG_HOME="$AUTO_CONFIG_HOME" \
  WHISPER_TEST_LOG_DIR="$TMP_ROOT/auto-config-run/logs" \
  WHISPER_TEST_CURL_MODE=success \
  PATH="$STUB_DIR:$PATH" \
  "$CLI" "$INPUT" --out-dir "$OUT5"
RUN5="$(find "$OUT5" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
[ -n "$RUN5" ] || fail "auto-config run directory not created"
assert_json "$RUN5/request.json" '.base_url == "https://example.test/v1"'
assert_not_contains "$RUN5/request.json" "auto-config-secret"
assert_not_contains "$TMP_ROOT/auto-config-run/logs/curl.args" "auto-config-secret"

OUT6="$TMP_ROOT/out-oversize"
set +e
WHISPER_TEST_FFMPEG_BYTES=1049600 \
  run_with_stubs "$TMP_ROOT/oversize" success \
  "$INPUT" --env-file "$ENV_FILE" --out-dir "$OUT6" --max-upload-mib 1 \
  >"$TMP_ROOT/oversize.out" 2>"$TMP_ROOT/oversize.err"
OVERSIZE_STATUS=$?
set -e
[ "$OVERSIZE_STATUS" -eq 3 ] || fail "oversize run returned $OVERSIZE_STATUS instead of 3"
RUN6="$(find "$OUT6" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
[ -n "$RUN6" ] || fail "oversize run directory not created"
assert_file "$RUN6/preflight.json"
assert_json "$RUN6/request.json" '.max_upload_mib == 1'
assert_json "$RUN6/preflight.json" '.status == "requires_chunking"'
assert_json "$RUN6/preflight.json" '.reason_code == "UPLOAD_FILE_TOO_LARGE"'
assert_json "$RUN6/preflight.json" '.upload_bytes > .max_upload_bytes'
assert_json "$RUN6/preflight.json" '.request_allowed == false'
assert_json "$RUN6/preflight.json" '.api_request_sent == false'
assert_json "$RUN6/preflight.json" '.estimated_chunk_count >= 2'
assert_contains "$RUN6/stderr.log" "UPLOAD_FILE_TOO_LARGE"
assert_contains "$TMP_ROOT/oversize.err" "WHISPER_PREFLIGHT_BLOCKED"
assert_not_contains "$RUN6/preflight.json" "stub-secret"
if [ -s "$TMP_ROOT/oversize/logs/curl.args" ]; then
  fail "oversize preflight should not call curl"
fi
test ! -e "$RUN6/response.raw" || fail "oversize preflight unexpectedly created a response"

OUT7="$TMP_ROOT/out-provider-413"
if run_with_stubs "$TMP_ROOT/provider-413" too_large \
  "$INPUT" --response-format verbose_json --env-file "$ENV_FILE" --out-dir "$OUT7" >"$TMP_ROOT/provider-413.out" 2>&1; then
  fail "provider 413 run unexpectedly succeeded"
fi
RUN7="$(find "$OUT7" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
[ -n "$RUN7" ] || fail "provider 413 run directory not created"
assert_contains "$RUN7/stderr.log" "HTTP_STATUS=413"
assert_contains "$TMP_ROOT/provider-413.out" "HTTP 413"
[ "$(wc -l <"$TMP_ROOT/provider-413/logs/curl.args" | tr -d ' ')" = "1" ] \
  || fail "provider 413 should not retry with another API request"
assert_not_contains "$TMP_ROOT/provider-413/logs/curl.args" "response_format=json"

printf 'All whisper-transcribe tests passed.\n'
