# Glyph

Glyph is a native macOS SwiftUI prototype for private meeting notes. It records microphone input and Mac system audio, lets you write rough notes during the call, imports existing audio, transcribes it with MLX Whisper, and turns the transcript plus your notes into generated outputs with a local MLX language model.

The app intentionally keeps model work outside the Swift UI process:

- `Scripts/transcribe.py` calls `mlx_whisper.transcribe(...)`.
- `Scripts/summarize.py` calls `mlx_lm.load(...)` and `mlx_lm.generate(...)` for prompt-driven text transformations.
- Swift handles the native macOS UI, microphone recording, system-audio capture, persistence, and app orchestration.

## Workflow

1. Click `New recording`.
2. Write rough notes during the call while live captions stream in.
3. Stop the recording to create the final mixed audio file and full transcript.
4. Pick a premade prompt such as `Meeting Notes`, `Action Plan`, `Product Feedback`, `Sales Follow-up`, or `Team Sync`.
5. Click `Generate` to transform the transcript plus your notes locally with MLX.

## Requirements

- Apple silicon Mac
- macOS 13 or newer
- Xcode command line tools
- Python 3
- FFmpeg

Install the Python dependencies:

```bash
brew install ffmpeg
python3.13 -m venv .venv
.venv/bin/python -m pip install -r requirements.txt
```

`mlx-whisper` defaults to `mlx-community/whisper-tiny`. The app defaults the note model to `mlx-community/Llama-3.2-3B-Instruct-4bit`; you can change both in Settings.

## Run In Development

```bash
swift run LocalScribe
```

Run this from the project root so the app can find the Python bridge scripts.

## Build A macOS App Bundle

```bash
make app
open build/Glyph.app
```

The bundle includes `NSMicrophoneUsageDescription`, copies the Python bridge scripts into `Contents/Resources/Scripts`, and signs the app ad hoc for local use.

## Agent CLI

Glyph includes a JSON-first CLI for agents and automation. By default it reads app data from `~/Library/Application Support/LocalScribe`.

```bash
Scripts/glyph_cli.py list --pretty
Scripts/glyph_cli.py show D1C8E773 --pretty
Scripts/glyph_cli.py search "action items" --pretty
Scripts/glyph_cli.py settings --pretty
Scripts/glyph_cli.py ask "What decisions were made?" --meeting D1C8E773 --pretty
Scripts/glyph_cli.py ask "What risks came up across all recordings?" --scope all --save --pretty
```

Use `--data-dir /path/to/LocalScribe` to point the CLI at another Glyph data directory. The `ask` command invokes `Scripts/ask.py` with the Python executable and local MLX model configured in Glyph settings.

## Notes

- The first transcription or summary can take time because MLX may download model weights from Hugging Face.
- Recording both local and remote meeting audio requires Microphone permission and System Audio Recording permission in macOS System Settings.
- Audio recordings and meeting data are stored in `~/Library/Application Support/LocalScribe`.
- This local build defaults the Python executable to `.venv/bin/python`. To use another environment, set the Python executable in Settings to its `python` path.
