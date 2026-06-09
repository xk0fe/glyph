#!/usr/bin/env python3

import argparse
import json
import sys


DEFAULT_PROMPT = """You are a private, local meeting-notes assistant. Convert rough in-call notes and a transcript into concise, useful notes.

Return Markdown with these sections:
# Summary
- 3 to 6 bullets with the important substance.

# Decisions
- Decisions made, or "None captured."

# Action Items
- Owner-prefixed action items when owners are present. Use "- Unassigned: ..." when unclear.

# Follow-ups
- Questions, risks, or topics to revisit.

Avoid inventing details that are not present in the transcript.
Use "None captured." for empty sections. Never include placeholder text or bracketed fill-ins.
"""


def fail(message: str, code: int = 1) -> None:
    print(message, file=sys.stderr)
    raise SystemExit(code)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Summarize a transcript with mlx-lm.")
    parser.add_argument("--model", required=True, help="MLX LLM model path or Hugging Face repo.")
    parser.add_argument("--max-tokens", type=int, default=900)
    return parser.parse_args()


def main() -> None:
    args = parse_args()
    raw_input = sys.stdin.read().strip()
    if not raw_input:
        fail("No transcript was provided on stdin.")

    try:
        payload = json.loads(raw_input)
        transcript = str(payload.get("transcript", "")).strip()
        user_notes = str(payload.get("user_notes", "")).strip()
        prompt_name = str(payload.get("prompt_name", "Meeting Notes")).strip()
        system_prompt = str(payload.get("system_prompt", DEFAULT_PROMPT)).strip() or DEFAULT_PROMPT
    except json.JSONDecodeError:
        transcript = raw_input
        user_notes = ""
        prompt_name = "Meeting Notes"
        system_prompt = DEFAULT_PROMPT

    if not transcript:
        fail("No transcript was provided on stdin.")

    try:
        from mlx_lm import generate, load
    except ImportError:
        fail("Missing mlx-lm. Install dependencies with: python3 -m pip install -r requirements.txt", 2)

    model, tokenizer = load(args.model)
    user_content = f"""Prompt template: {prompt_name}

In-call notes written by the user:
{user_notes or "None"}

Transcript:
{transcript}
"""
    messages = [
        {"role": "system", "content": system_prompt},
        {"role": "user", "content": user_content},
    ]

    if hasattr(tokenizer, "apply_chat_template"):
        prompt = tokenizer.apply_chat_template(
            messages,
            tokenize=False,
            add_generation_prompt=True,
        )
    else:
        prompt = f"{system_prompt}\n\n{user_content}\n\nOutput:\n"

    output = generate(
        model,
        tokenizer,
        prompt=prompt,
        max_tokens=args.max_tokens,
        verbose=False,
    )

    if hasattr(output, "text"):
        output = output.text

    print(str(output).strip())


if __name__ == "__main__":
    main()
