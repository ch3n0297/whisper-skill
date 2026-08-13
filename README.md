# Whisper Skill for Codex

使用 OpenAI 相容語音轉錄 API 的 Codex Skill，預設支援長庚大學 CGU LLM API。

## 需求

- macOS
- `curl`
- `ffmpeg`
- `jq`

## 安裝

下載或 clone 此 repository，接著雙擊：

```text
scripts/install-whisper-skill.command
```

安裝程式會詢問 API Key 與 API Base URL。API Key 只會儲存在本機，不會寫入 Skill 目錄。

### 請 Agent 安裝

Agent 必須在複製完整 Skill 後檢查本機設定；首次安裝若尚無設定，應立即從已安裝位置執行：

```bash
"${CODEX_HOME:-$HOME/.codex}/skills/whisper/scripts/install-whisper-skill.command"
```

macOS 不加 `--no-gui`，安裝程式會主動顯示隱藏的 API Key 視窗與 API Base URL 視窗。API Key 不應貼在聊天或命令列中。

終端機安裝：

```bash
./scripts/install-whisper-skill.command --no-gui
```

## 使用

```bash
~/.codex/skills/whisper/scripts/whisper-transcribe INPUT_FILE \
  --out-dir ./transcripts
```

完整行為與安全規則請參閱 [SKILL.md](SKILL.md)。
