#!/usr/bin/env python3

import argparse
import json
import sys


SYSTEM_PROMPT = """You are Glyph, a private local assistant for meeting transcripts and notes.
Answer the user's question using only the provided recording context.
If the context does not contain the answer, say that it is not captured in the recordings.
Be concise, concrete, and cite recording titles when the answer uses multiple recordings.
Do not invent names, dates, decisions, or action items."""


def fail(message: str, code: int = 1) -> None:
    print(message, file=sys.stderr)
    raise SystemExit(code)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Answer questions over Glyph recording context with mlx-lm.")
    parser.add_argument("--model", required=True, help="MLX LLM model path or Hugging Face repo.")
    parser.add_argument("--max-tokens", type=int, default=700)
    return parser.parse_args()


def main() -> None:
    args = parse_args()
    raw_input = sys.stdin.read().strip()
    if not raw_input:
        fail("No question was provided on stdin.")

    try:
        payload = json.loads(raw_input)
    except json.JSONDecodeError:
        fail("Question payload was not valid JSON.")

    question = str(payload.get("question", "")).strip()
    context = str(payload.get("context", "")).strip()
    if not question:
        fail("Question was empty.")
    if not context:
        fail("No recording context was provided.")

    try:
        from mlx_lm import generate, load
    except ImportError:
        fail("Missing mlx-lm. Install dependencies with: python3 -m pip install -r requirements.txt", 2)

    model, tokenizer = load(args.model)
    user_content = f"""Recording context:
{context}

Question:
{question}
"""
    messages = [
        {"role": "system", "content": SYSTEM_PROMPT},
        {"role": "user", "content": user_content},
    ]

    if hasattr(tokenizer, "apply_chat_template"):
        prompt = tokenizer.apply_chat_template(
            messages,
            tokenize=False,
            add_generation_prompt=True,
        )
    else:
        prompt = f"{SYSTEM_PROMPT}\n\n{user_content}\n\nAnswer:\n"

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
