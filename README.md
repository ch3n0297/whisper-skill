# Whisper 語音轉錄 Skill

將錄音或影片送至 OpenAI 官方 API，以 `gpt-transcribe` 產生逐字稿。需 Bash、curl、ffmpeg 和 jq。指定本機離線轉錄時，可使用附帶的 [Whisper large-v3 指南](references/local.md)。

## 安裝到另一台電腦

在下載並解壓的 Skill 根目錄執行：

```bash
./scripts/install-whisper-skill.command --skill-only
```

重新開啟 Codex 對話，即可輸入「用 whisper 轉錄這個檔案」。其他支援 SKILL.md 的工具也可直接載入整個資料夾。

## 在任意目錄執行

```bash
"${CODEX_HOME:-$HOME/.codex}/skills/whisper/scripts/whisper-transcribe" "/path/to/recording.mov" --ask-key --out-dir ./transcripts
```

`--ask-key` 會在 macOS 開啟隱藏輸入框，Linux 則在終端隱藏輸入。這個模式固定連到 `https://api.openai.com/v1`，金鑰僅供當次執行。自動化工作可提供 `OPENAI_API_KEY` 並省略 `--ask-key`。若要在裝置保存金鑰，可執行安裝程式而省略 `--skill-only`。

每次轉錄會在輸出目錄下建立獨立子目錄。閱讀 `transcript.txt` 即可取得全文。時間戳依服務回傳內容而定。其他相容服務可用 `--env-file` 提供各自的金鑰與網址，並以 `--model` 指定服務商支援的模型。舊版長庚或其他供應商的設定可用這個方式明確選取。
