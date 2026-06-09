#!/usr/bin/env python3

"""JSON-first CLI for Glyph/LocalScribe meeting data.

The CLI intentionally reads the same JSON files the macOS app writes:
~/Library/Application Support/LocalScribe/sessions.json and settings.json.
It avoids importing app code so agents can use it from a shell or subprocess.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
import uuid
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path
from typing import Any


APP_SUPPORT_DIR = Path.home() / "Library" / "Application Support" / "LocalScribe"
SWIFT_REFERENCE_DATE = datetime(2001, 1, 1, tzinfo=timezone.utc).timestamp()
DEFAULT_LLM_MODEL = "mlx-community/Llama-3.2-3B-Instruct-4bit"


class CliError(Exception):
    def __init__(self, message: str, code: int = 1):
        super().__init__(message)
        self.code = code


@dataclass
class Store:
    data_dir: Path
    sessions: list[dict[str, Any]]
    settings: dict[str, Any]

    @property
    def sessions_path(self) -> Path:
        return self.data_dir / "sessions.json"

    @property
    def settings_path(self) -> Path:
        return self.data_dir / "settings.json"


def swift_time_now() -> float:
    return datetime.now(tz=timezone.utc).timestamp() - SWIFT_REFERENCE_DATE


def swift_time_to_iso(value: Any) -> str | None:
    if not isinstance(value, (int, float)):
        return None
    timestamp = SWIFT_REFERENCE_DATE + float(value)
    return datetime.fromtimestamp(timestamp, tz=timezone.utc).isoformat().replace("+00:00", "Z")


def load_json(path: Path, fallback: Any) -> Any:
    if not path.exists():
        return fallback
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        raise CliError(f"Could not parse {path}: {exc}") from exc


def load_store(data_dir: Path) -> Store:
    data_dir = data_dir.expanduser()
    sessions = load_json(data_dir / "sessions.json", [])
    settings = load_json(data_dir / "settings.json", {})
    if not isinstance(sessions, list):
        raise CliError(f"{data_dir / 'sessions.json'} must contain a JSON array.")
    if not isinstance(settings, dict):
        raise CliError(f"{data_dir / 'settings.json'} must contain a JSON object.")
    return Store(data_dir=data_dir, sessions=sessions, settings=settings)


def save_sessions(store: Store) -> None:
    store.data_dir.mkdir(parents=True, exist_ok=True)
    tmp = store.sessions_path.with_suffix(".json.tmp")
    tmp.write_text(json.dumps(store.sessions, ensure_ascii=False, indent=2, sort_keys=True), encoding="utf-8")
    tmp.replace(store.sessions_path)


def meeting_status(session: dict[str, Any]) -> str:
    if str(session.get("transcript", "")).strip():
        return "transcribed"
    if session.get("audioPath"):
        return "audio_saved"
    return "draft"


def compact_meeting(session: dict[str, Any]) -> dict[str, Any]:
    transcript = str(session.get("transcript", "") or "")
    notes = str(session.get("notes", "") or "")
    user_notes = str(session.get("userNotes", "") or "")
    audio_path = session.get("audioPath")
    return {
        "id": session.get("id"),
        "title": session.get("title", "Untitled Meeting"),
        "createdAt": session.get("createdAt"),
        "createdAtISO": swift_time_to_iso(session.get("createdAt")),
        "updatedAt": session.get("updatedAt"),
        "updatedAtISO": swift_time_to_iso(session.get("updatedAt")),
        "status": meeting_status(session),
        "lastPromptID": session.get("lastPromptID"),
        "hasTranscript": bool(transcript.strip()),
        "hasNotes": bool(notes.strip()),
        "hasUserNotes": bool(user_notes.strip()),
        "hasAudio": bool(audio_path),
        "audioPath": audio_path,
        "transcriptChars": len(transcript),
        "notesChars": len(notes),
        "userNotesChars": len(user_notes),
        "chatMessages": len(session.get("chatMessages") or []),
    }


def full_meeting(session: dict[str, Any]) -> dict[str, Any]:
    output = compact_meeting(session)
    output.update(
        {
            "titleEditedByUser": session.get("titleEditedByUser", False),
            "transcript": session.get("transcript", ""),
            "notes": session.get("notes", ""),
            "userNotes": session.get("userNotes", ""),
            "chatMessagesList": session.get("chatMessages") or [],
        }
    )
    return output


def resolve_meeting(store: Store, selector: str | None) -> dict[str, Any]:
    if not store.sessions:
        raise CliError("No meetings were found.")
    if not selector:
        return store.sessions[0]

    needle = selector.casefold()
    id_matches = [
        session
        for session in store.sessions
        if str(session.get("id", "")).casefold().startswith(needle)
    ]
    if len(id_matches) == 1:
        return id_matches[0]
    if len(id_matches) > 1:
        raise CliError(f"Meeting id prefix is ambiguous: {selector}")

    title_matches = [
        session
        for session in store.sessions
        if needle in str(session.get("title", "")).casefold()
    ]
    if len(title_matches) == 1:
        return title_matches[0]
    if len(title_matches) > 1:
        raise CliError(f"Meeting title search is ambiguous: {selector}")

    raise CliError(f"No meeting matched: {selector}", 2)


def normalize_text(value: Any) -> str:
    return re.sub(r"\s+", " ", str(value or "")).strip()


def make_snippet(text: str, query: str, radius: int = 90) -> str:
    flat = normalize_text(text)
    if not flat:
        return ""
    index = flat.casefold().find(query.casefold())
    if index < 0:
        return flat[: radius * 2].strip()
    start = max(index - radius, 0)
    end = min(index + len(query) + radius, len(flat))
    prefix = "..." if start > 0 else ""
    suffix = "..." if end < len(flat) else ""
    return f"{prefix}{flat[start:end].strip()}{suffix}"


def search_sessions(store: Store, query: str, limit: int) -> list[dict[str, Any]]:
    terms = [term.casefold() for term in query.split() if term.strip()]
    if not terms:
        raise CliError("Search query was empty.")

    results: list[dict[str, Any]] = []
    fields = ("title", "notes", "userNotes", "transcript")

    for session in store.sessions:
        haystacks = {field: str(session.get(field, "") or "") for field in fields}
        combined = "\n".join(haystacks.values()).casefold()
        if not all(term in combined for term in terms):
            continue

        matched_field = next(
            (field for field, value in haystacks.items() if query.casefold() in value.casefold()),
            next((field for field, value in haystacks.items() if any(term in value.casefold() for term in terms)), "transcript"),
        )
        item = compact_meeting(session)
        item["matchedField"] = matched_field
        item["snippet"] = make_snippet(haystacks[matched_field], query)
        results.append(item)
        if len(results) >= limit:
            break

    return results


def recording_context_section(session: dict[str, Any], budget: int) -> str:
    parts = [
        f"Title: {session.get('title', 'Untitled Meeting')}",
        f"Date: {swift_time_to_iso(session.get('createdAt')) or 'Unknown'}",
    ]

    notes = str(session.get("notes", "") or "").strip()
    if notes:
        parts.append(f"Generated notes:\n{notes}")

    user_notes = str(session.get("userNotes", "") or "").strip()
    if user_notes:
        parts.append(f"User notes:\n{user_notes}")

    transcript = str(session.get("transcript", "") or "").strip()
    if transcript:
        parts.append(f"Transcript:\n{transcript}")

    if len(parts) <= 2:
        return ""
    return "\n\n".join(parts)[:budget]


def chat_context(store: Store, selected: dict[str, Any], scope: str) -> tuple[str, list[dict[str, Any]]]:
    if scope == "current":
        source_sessions = [selected]
    elif scope == "all":
        source_sessions = store.sessions
    else:
        raise CliError(f"Unsupported ask scope: {scope}")

    remaining_budget = 34_000
    sections: list[str] = []
    included: list[dict[str, Any]] = []

    for session in source_sessions:
        if remaining_budget <= 0:
            break
        section_budget = min(remaining_budget, 34_000 if scope == "current" else 7_000)
        section = recording_context_section(session, section_budget)
        if not section:
            continue
        sections.append(section)
        included.append({"id": session.get("id"), "title": session.get("title", "Untitled Meeting")})
        remaining_budget -= len(section)

    return "\n\n---\n\n".join(sections), included


def repo_scripts_dir() -> Path:
    return Path(__file__).resolve().parent


def run_ask(store: Store, question: str, context: str, max_tokens: int) -> str:
    python_executable = str(store.settings.get("pythonExecutable") or sys.executable)
    llm_model = str(store.settings.get("llmModel") or DEFAULT_LLM_MODEL)
    ask_script = repo_scripts_dir() / "ask.py"
    if not ask_script.exists():
        raise CliError(f"ask.py was not found next to glyph_cli.py: {ask_script}")

    payload = json.dumps({"question": question, "context": context}, ensure_ascii=False)
    env = os.environ.copy()
    env["PATH"] = ":".join(
        [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin",
        ]
    )
    env["HF_HUB_DISABLE_XET"] = "1"
    env["HF_HUB_ETAG_TIMEOUT"] = "30"
    env["HF_HUB_DOWNLOAD_TIMEOUT"] = "60"

    process = subprocess.run(
        [
            python_executable,
            str(ask_script),
            "--model",
            llm_model,
            "--max-tokens",
            str(max_tokens),
        ],
        input=payload,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        env=env,
        check=False,
    )
    if process.returncode != 0:
        message = process.stderr.strip() or process.stdout.strip() or "ask.py failed."
        raise CliError(message, process.returncode)
    return process.stdout.strip()


def append_saved_chat(session: dict[str, Any], question: str, answer: str, scope: str) -> None:
    now = swift_time_now()
    chat_messages = session.setdefault("chatMessages", [])
    chat_messages.append(
        {
            "id": str(uuid.uuid4()).upper(),
            "role": "user",
            "text": question,
            "createdAt": now,
            "scope": scope,
        }
    )
    chat_messages.append(
        {
            "id": str(uuid.uuid4()).upper(),
            "role": "assistant",
            "text": answer,
            "createdAt": swift_time_now(),
            "scope": scope,
        }
    )
    session["updatedAt"] = swift_time_now()


def print_json(payload: Any, pretty: bool) -> None:
    if pretty:
        print(json.dumps(payload, ensure_ascii=False, indent=2, sort_keys=True))
    else:
        print(json.dumps(payload, ensure_ascii=False, separators=(",", ":"), sort_keys=True))


def command_list(args: argparse.Namespace, store: Store) -> dict[str, Any]:
    sessions = store.sessions[: args.limit] if args.limit else store.sessions
    return {
        "dataDir": str(store.data_dir),
        "count": len(sessions),
        "total": len(store.sessions),
        "meetings": [compact_meeting(session) for session in sessions],
    }


def command_show(args: argparse.Namespace, store: Store) -> dict[str, Any]:
    session = resolve_meeting(store, args.meeting)
    return {"dataDir": str(store.data_dir), "meeting": full_meeting(session)}


def command_search(args: argparse.Namespace, store: Store) -> dict[str, Any]:
    results = search_sessions(store, args.query, args.limit)
    return {
        "dataDir": str(store.data_dir),
        "query": args.query,
        "count": len(results),
        "meetings": results,
    }


def command_settings(_args: argparse.Namespace, store: Store) -> dict[str, Any]:
    return {"dataDir": str(store.data_dir), "settings": store.settings}


def command_ask(args: argparse.Namespace, store: Store) -> dict[str, Any]:
    selected = resolve_meeting(store, args.meeting)
    context, included = chat_context(store, selected, args.scope)
    if not context:
        raise CliError("No transcript, notes, or user notes are available for the requested scope.")

    answer = run_ask(store, args.question, context, args.max_tokens)
    if args.save:
        append_saved_chat(selected, args.question, answer, args.scope)
        save_sessions(store)

    return {
        "dataDir": str(store.data_dir),
        "scope": args.scope,
        "question": args.question,
        "answer": answer,
        "saved": bool(args.save),
        "targetMeeting": {"id": selected.get("id"), "title": selected.get("title", "Untitled Meeting")},
        "contextMeetings": included,
    }


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Agent-friendly JSON CLI for Glyph meetings.",
    )
    parser.add_argument(
        "--data-dir",
        default=str(APP_SUPPORT_DIR),
        help="Glyph data directory. Defaults to ~/Library/Application Support/LocalScribe.",
    )
    parser.add_argument("--pretty", action="store_true", help="Pretty-print JSON output.")

    subparsers = parser.add_subparsers(dest="command", required=True)

    list_parser = subparsers.add_parser("list", help="List meetings.")
    list_parser.add_argument("--pretty", action="store_true", default=argparse.SUPPRESS, help="Pretty-print JSON output.")
    list_parser.add_argument("--limit", type=int, default=0, help="Maximum meetings to return. 0 means all.")
    list_parser.set_defaults(handler=command_list)

    show_parser = subparsers.add_parser("show", help="Show one meeting by id prefix or title search.")
    show_parser.add_argument("--pretty", action="store_true", default=argparse.SUPPRESS, help="Pretty-print JSON output.")
    show_parser.add_argument("meeting", nargs="?", help="Meeting id prefix or title substring. Defaults to newest.")
    show_parser.set_defaults(handler=command_show)

    search_parser = subparsers.add_parser("search", help="Search titles, notes, user notes, and transcripts.")
    search_parser.add_argument("--pretty", action="store_true", default=argparse.SUPPRESS, help="Pretty-print JSON output.")
    search_parser.add_argument("query")
    search_parser.add_argument("--limit", type=int, default=10)
    search_parser.set_defaults(handler=command_search)

    settings_parser = subparsers.add_parser("settings", help="Show Glyph settings.")
    settings_parser.add_argument("--pretty", action="store_true", default=argparse.SUPPRESS, help="Pretty-print JSON output.")
    settings_parser.set_defaults(handler=command_settings)

    ask_parser = subparsers.add_parser("ask", help="Ask the local MLX assistant about meeting content.")
    ask_parser.add_argument("--pretty", action="store_true", default=argparse.SUPPRESS, help="Pretty-print JSON output.")
    ask_parser.add_argument("question", help="Question to answer from captured meeting context.")
    ask_parser.add_argument(
        "--meeting",
        help="Meeting id prefix or title substring. Defaults to newest. Required context target for --scope current.",
    )
    ask_parser.add_argument("--scope", choices=("current", "all"), default="current")
    ask_parser.add_argument("--max-tokens", type=int, default=700)
    ask_parser.add_argument("--save", action="store_true", help="Append this Q&A turn to the target meeting chat history.")
    ask_parser.set_defaults(handler=command_ask)

    return parser


def main() -> int:
    parser = build_parser()
    args = parser.parse_args()
    try:
        store = load_store(Path(args.data_dir))
        payload = args.handler(args, store)
        print_json(payload, pretty=args.pretty)
        return 0
    except CliError as exc:
        print_json({"error": str(exc), "code": exc.code}, pretty=True)
        return exc.code
    except KeyboardInterrupt:
        print_json({"error": "Interrupted.", "code": 130}, pretty=True)
        return 130


if __name__ == "__main__":
    raise SystemExit(main())
