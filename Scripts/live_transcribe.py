#!/usr/bin/env python3

import argparse
import json
import sys


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Persistent JSONL worker for live MLX Whisper captions.")
    parser.add_argument("--model", required=True, help="MLX Whisper model path or Hugging Face repo.")
    parser.add_argument("--language", default="auto", help="Language code, or 'auto'.")
    return parser.parse_args()


def make_request_kwargs(args: argparse.Namespace) -> dict:
    kwargs = {
        "path_or_hf_repo": args.model,
        "word_timestamps": False,
        "condition_on_previous_text": False,
        "verbose": None,
    }
    if args.language and args.language.lower() != "auto":
        kwargs["language"] = args.language
    return kwargs


def main() -> None:
    args = parse_args()

    try:
        import mlx_whisper
    except ImportError:
        print(
            json.dumps({
                "error": "Missing mlx-whisper. Install dependencies with: python3 -m pip install -r requirements.txt"
            }),
            flush=True,
        )
        return

    kwargs = make_request_kwargs(args)

    for line in sys.stdin:
        try:
            request = json.loads(line)
            audio = request["audio"]
            result = mlx_whisper.transcribe(audio, **kwargs)
            print(json.dumps({"text": result.get("text", "")}, ensure_ascii=False), flush=True)
        except Exception as exc:
            print(json.dumps({"error": str(exc)}, ensure_ascii=False), flush=True)


if __name__ == "__main__":
    main()
