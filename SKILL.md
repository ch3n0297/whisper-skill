---
name: whisper
description: Use when installing or configuring this Whisper skill, or when transcribing local audio or video files with Whisper, OpenAI-compatible audio transcriptions, CGU LLM API, STT, meeting recordings, subtitles, or transcript extraction.
---

# Whisper

Use the bundled CLI first for local audio/video transcription. It encodes the workflow that was verified against the CGU OpenAI-compatible API and avoids rebuilding ad hoc Python Whisper environments.

## Required Agent Installation Workflow

When a user asks an Agent to install this Skill:

1. Install the complete Skill folder at `${CODEX_HOME:-$HOME/.codex}/skills/whisper`. Copying the files alone is not a completed first-time installation.
2. If `${XDG_CONFIG_HOME:-$HOME/.config}/whisper/openai.env` is missing or empty, immediately run the installer from the installed path and wait for it to finish:

   ```bash
   "${CODEX_HOME:-$HOME/.codex}/skills/whisper/scripts/install-whisper-skill.command"
   ```

   On macOS, do not add `--no-gui`: the installer must show the hidden API Key dialog followed by the API Base URL dialog, defaulting to `https://air.cgu.edu.tw/cgullmapi/v1`.
3. Never ask the user to paste an API key into chat, pass it in a command, or print configuration contents. The installer dialog owns credential collection.
4. After a successful installer exit, verify only that the config file is non-empty and has mode `600`, then check for `curl`, `ffmpeg`, and `jq`. Do not display or source the config while verifying it.
5. If the user cancels or the installer fails, report that the Skill files are installed but configuration is incomplete. Do not make a transcription API request.

For an update with an existing non-empty config file, preserve the configuration and do not force the user to enter credentials again unless they ask to reconfigure it.

## Required Agent Workflow

Before any transcription API call, resolve the requested deliverable:

1. If the user has not already specified it, ask: **「你只需要逐字稿，還是需要逐字稿加彙整版本？」**
2. Record the choice as either `transcript-only` or `transcript-and-summary`. Do not ask again when the request is already explicit.
3. Run the bundled CLI. It measures the decoded upload audio before any server request.
4. If the CLI exits with code `3` or `preflight.json` contains `reason_code: "UPLOAD_FILE_TOO_LARGE"`, read that file and tell the user:
   - no API request was sent;
   - the measured upload size and configured safety limit;
   - the estimated number of chunks and recommended chunk duration.
5. Ask permission before splitting because chunking creates multiple API calls. Use a concise prompt such as: **「檔案尚未上傳；預計切成 N 段、每段約 M 分鐘。要繼續分段轉錄嗎？」**
6. After approval, split in original order with `ffmpeg`, using `recommended_chunk_seconds` from `preflight.json`. Preserve per-chunk artifacts and original-media interval headings, then transcribe sequentially and merge the text.
7. Produce a separate summary only for `transcript-and-summary`. Keep the checkable raw transcript unchanged.

Do not treat a successful HTTP response as the only quality check for long media. Inspect repeated phrases or unexpected language changes before merging. Do not remove silence unless a quality problem is confirmed; silence removal breaks exact timestamp mapping.

## Quick Start

```bash
"${CODEX_HOME:-$HOME/.codex}/skills/whisper/scripts/whisper-transcribe" INPUT_FILE \
  --out-dir ./transcripts
```

Run `scripts/whisper-transcribe --help` for all flags.

## Installation

On macOS, open `scripts/install-whisper-skill.command`. The installer:

- prompts for the API key in a hidden field;
- prompts for the API base URL, defaulting to `https://air.cgu.edu.tw/cgullmapi/v1`;
- installs the skill under `${CODEX_HOME:-$HOME/.codex}/skills/whisper`;
- writes credentials to `${XDG_CONFIG_HOME:-$HOME/.config}/whisper/openai.env` with mode `600`.

Run `scripts/install-whisper-skill.command --no-gui` for terminal prompts or on systems without macOS dialogs. Never add the generated `openai.env` to the skill folder or a shared archive.

## Defaults

- Base URL: `OPENAI_BASE_URL` when set, otherwise `https://air.cgu.edu.tw/cgullmapi/v1`
- Endpoint: `/audio/transcriptions`
- Model: `whisper-1`
- Response format: `verbose_json`
- Client-side upload safety limit: 24 MiB, configurable with `--max-upload-mib` or `WHISPER_MAX_UPLOAD_MIB`. This is a conservative client setting, not a claim about the provider's exact limit.
- Required tools: `curl`, `ffmpeg`, `jq`
- Auth: read the API key from `OPENAI_API_KEY` or `--api-key-env`; when neither `--env-file` nor an API key is supplied, load the installer-created config file automatically.
- Never pass a plaintext key as a CLI argument.

## Guardrails

Do not add `prompt` by default. A prior real transcription returned repeated prompt text when a strong prompt was sent.

Do not force `language=zh` just because the user speaks Chinese. A prior real transcription converted English speech into Chinese-like text when language was forced.

Do not use translation endpoints for transcription requests. Preserve the spoken language unless the user explicitly asks for translation after transcription.

Only send optional `--language` or `--unsafe-prompt` when the user explicitly asks and the tradeoff is clear.

## Outputs

Each run writes to `<out-dir>/<timestamp>-<input-stem>/`:

- `preflight.json`: machine-readable upload-size decision and chunk recommendation
- `transcript.txt`: plain transcript text
- `segments.txt`: segment timestamps when available
- `response.json`: parsed API JSON
- `response.raw`: raw API response
- `request.json`: request metadata without API key
- `stderr.log`: ffmpeg/curl diagnostics

The CLI only transcribes. If the user asks for summary, email draft, action items, or details, first generate the transcript, then read `transcript.txt` and produce the requested writing separately.

An oversized run intentionally stops with exit code `3` before `curl` and may contain only `request.json`, `preflight.json`, and `stderr.log`. Treat this as `requires_chunking`, not as an unknown failure.

If a provider still returns HTTP `413` below the configured safety limit, do not retry the same file with another response format. Preserve the response, explain that the provider's exact limit is lower or otherwise different, and ask permission to split with a lower `--max-upload-mib`.

## Verification

For local CLI changes, run:

```bash
"${CODEX_HOME:-$HOME/.codex}/skills/whisper/scripts/test-whisper-transcribe.sh"
"${CODEX_HOME:-$HOME/.codex}/skills/whisper/scripts/test-install-whisper-skill.sh"
```

For live smoke tests, use a trusted local env file:

```bash
"${CODEX_HOME:-$HOME/.codex}/skills/whisper/scripts/whisper-transcribe" /path/to/audio-or-video \
  --env-file /path/to/openai.env \
  --out-dir ./transcripts
```

Check that `transcript.txt` is non-empty and is not repeated prompt text.

## Common Mistakes

| Mistake | Fix |
|---|---|
| Installing Python Whisper first | Use the bundled shell CLI first. |
| Sending a helpful-looking prompt | Leave prompt unset unless explicitly requested. |
| Sending `language=zh` for a Chinese user | Leave language unset unless the audio language is confirmed. |
| Falling back silently to another model | Fail and ask for `--model`; do not silently change models. |
| Putting API keys in commands or logs | Use env vars or `--env-file`; inspect presence without printing values. |
| Checking the original video size | Check decoded upload audio via `preflight.json`; container size is not the upload size. |
| Automatically starting multiple chunk requests | Explain the preflight result and obtain user approval first. |
