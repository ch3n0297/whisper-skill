---
name: whisper
description: Install or configure Whisper, and transcribe audio or video using local OpenAI Whisper large-v3 or an OpenAI-compatible transcription API. Use for meeting recordings, subtitles, and timestamped transcripts.
---

# Whisper

An unspecified transcription request uses the official OpenAI API and gpt-transcribe by default. Select local Whisper only when explicitly requested. When an official key is needed for a single run, use --ask-key. Keep the key ephemeral unless the user requests storage.

Honor the requested backend and the established workflow in the conversation. For local or offline transcription, use `scripts/whisper-transcribe-local` and read [local setup and operation](references/local.md). For API transcription, use `scripts/whisper-transcribe` and the API workflow below. Do not silently fall back from local inference to uploading audio.

The local backend uses OpenAI official large-v3 weights and implementation. Its reusable environment and model are separate from the skill folder. API credentials, upload limits, and approval for multiple paid requests apply only to the API backend.

## Required Agent Installation Workflow for API

Install with `scripts/install-whisper-skill.command --skill-only` to copy all resources. Run the bundled scripts relative to this skill's directory, from any working directory. For a one-time key use `scripts/whisper-transcribe INPUT --ask-key`. This prompts on macOS in a hidden dialog (on other systems via the terminal) after the upload size check, and sends requests to the official OpenAI endpoint.

For persistent setup explicitly requested by the user, run the installer without --skill-only. On macOS do not add `--no-gui` when a dialog is wanted. The installer saves keys outside the skill with mode 600. Existing trusted configuration can be supplied with --env-file. A config for another provider must include its matching base URL. Never put keys in chat, CLI arguments, or shared artifacts.

## Required Agent Workflow for API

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
- prompts for the API base URL, defaulting to `https://api.openai.com/v1`;
- installs the skill under `${CODEX_HOME:-$HOME/.codex}/skills/whisper`;
- writes credentials to `${XDG_CONFIG_HOME:-$HOME/.config}/whisper/openai-official.env` with mode `600`.

Run `scripts/install-whisper-skill.command --no-gui` for terminal prompts or on systems without macOS dialogs. Never add the generated `openai.env` to the skill folder or a shared archive.

## Defaults

- Base URL: `OPENAI_BASE_URL` when set, otherwise `https://api.openai.com/v1`
- Endpoint: `/audio/transcriptions`
- Model: `gpt-transcribe`
- Response format: `json`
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
