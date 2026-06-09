#!/usr/bin/env python3

import argparse
import json
import sys


def fail(message: str, code: int = 1) -> None:
    print(message, file=sys.stderr)
    raise SystemExit(code)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Transcribe audio with mlx-whisper.")
    parser.add_argument("--audio", required=True, help="Path to the audio file.")
    parser.add_argument("--model", required=True, help="MLX Whisper model path or Hugging Face repo.")
    parser.add_argument("--language", default="auto", help="Language code, or 'auto'.")
    return parser.parse_args()


def make_json_safe(value):
    if isinstance(value, dict):
        return {str(key): make_json_safe(item) for key, item in value.items()}
    if isinstance(value, list):
        return [make_json_safe(item) for item in value]
    if hasattr(value, "item"):
        return value.item()
    return value


def main() -> None:
    args = parse_args()

    try:
        import mlx_whisper
    except ImportError:
        fail("Missing mlx-whisper. Install dependencies with: python3 -m pip install -r requirements.txt", 2)

    kwargs = {
        "path_or_hf_repo": args.model,
        "word_timestamps": False,
        "verbose": None,
    }
    if args.language and args.language.lower() != "auto":
        kwargs["language"] = args.language

    result = mlx_whisper.transcribe(args.audio, **kwargs)
    print(json.dumps(make_json_safe(result), ensure_ascii=False))


if __name__ == "__main__":
    main()
