# Local OpenAI Whisper

Use `scripts/whisper-transcribe-local INPUT --out-dir OUTPUT` for local transcription. The current local backend uses the official `openai-whisper` implementation and the unmodified OpenAI `large-v3.pt` checkpoint; it does not call a transcription API or read API credentials.

## Runtime and model

- Python environment: `~/.local/share/whisper-local/.venv` (Python 3.11).
- Default model: `~/.cache/whisper/large-v3.pt`.
- Official SHA-256: `e5b1a55b89c1367dacf97e3e19bfd829a01529dbfdeefa8caeb59b3f1b81dadb`.
- The CLI verifies that checksum and refuses missing or different weights. It does not download models automatically.
- `--device auto` uses Apple MPS when available, otherwise CPU. Use `--device mps` or `--device cpu` for an explicit choice. Errors do not trigger an API fallback.
- MPS uses a dense representation of the small boolean alignment-head metadata buffer because sparse buffers cannot be moved to MPS. Learned model weights remain unchanged. No low-bit quantization is used.

On a new machine, create a dedicated environment with `uv venv --python 3.11 ~/.local/share/whisper-local/.venv`, then install `openai-whisper` and `torch` there with `uv pip install --python ~/.local/share/whisper-local/.venv/bin/python openai-whisper torch`. Install `ffmpeg` separately if missing. Download the official checkpoint from the URL in the installed `whisper._MODELS['large-v3']` mapping, verify its hash, and save it at the path above. Initial setup needs network access; transcription with the saved model does not. Do not request an API key for local setup.

## Operation

- `--duration 30` runs a short first-30-seconds functional test; use a separate output directory from the full run.
- `--chunk-seconds 120` is the default. Local chunking creates no paid requests and is not subject to the API 24 MiB upload guard. Do not ask for API chunking approval in local mode.
- Language is detected per chunk; no prompt or forced language is sent. Task is transcription, not translation.
- Beam size is 5; previous-window text conditioning is disabled to reduce repetition loops. Chunk-boundary phrases may require review.
- Resume by using the same input and output directory. The CLI compares source/model hashes and options before reusing completed chunk results. Do not run two processes against the same directory.
- Preserve the raw JSON and transcript. Inspect `quality_audit.json`, boundaries, repeated phrases, language changes, and timestamp bounds before delivering a reading copy. High `no_speech_prob` alone does not establish silence when speech confidence is otherwise adequate.
- `request.json` records device, model hash, package versions, source hash, decoding options, and zero API requests. `progress.json` records completion. `chunks/part_*/response.json` retains each raw result.
- All merged timestamps refer to the original input. Audio is not silence-trimmed. `transcript.txt` and `segments.txt` are raw auto-transcription; create the requested Markdown summary separately.
- Local speech recognition does not imply local summarization: text passed to the Codex conversation is processed by the conversation model.
