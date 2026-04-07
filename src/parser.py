#!/usr/bin/env python3
"""Multi-format API key parser for SecretKeys vault.

Accepts API keys in various formats (.env, JSON, quoted env, messy plain text)
and normalizes them to KEY=VALUE lines on stdout.

Usage:
    python3 parser.py <file_path>   — parse a file
    python3 parser.py --stdin       — parse from stdin
"""

from __future__ import annotations

import json
import re
import sys
from typing import TextIO


# Common API key prefixes used to identify values in messy text
KEY_VALUE_PREFIXES: list[str] = [
    "sk-",
    "eyJ",
    "nvapi-",
    "pk_",
    "sk_live_",
    "sk_test_",
    "pk_live_",
    "pk_test_",
    "key-",
    "xox",
    "ghp_",
    "ghu_",
    "AKIA",
    "whsec_",
    "rk_live_",
    "rk_test_",
    "mm-",
    "eyJhb",
]

# Maps context words in messy text to canonical key names
CONTEXT_TO_KEY: dict[str, str] = {
    "openai": "OPENAI_API_KEY",
    "gpt": "OPENAI_API_KEY",
    "chatgpt": "OPENAI_API_KEY",
    "anthropic": "ANTHROPIC_API_KEY",
    "claude": "ANTHROPIC_API_KEY",
    "supabase": "SUPABASE_KEY",
    "supa": "SUPABASE_KEY",
    "nvidia": "NVIDIA_NIM_API_KEY",
    "nim": "NVIDIA_NIM_API_KEY",
    "stripe": "STRIPE_API_KEY",
    "github": "GITHUB_TOKEN",
    "gh": "GITHUB_TOKEN",
    "slack": "SLACK_TOKEN",
    "aws": "AWS_ACCESS_KEY_ID",
    "minimax": "MINIMAX_API_KEY",
    "mini": "MINIMAX_API_KEY",
}

# Regex for standard KEY=VALUE (with optional quotes and export prefix)
ENV_LINE_RE = re.compile(
    r"^(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=\s*[\"']?(.*?)[\"']?\s*$"
)


def parse_json(text: str) -> list[tuple[str, str]]:
    """Try to parse text as JSON and return key-value pairs.

    Args:
        text: Raw input text that might be JSON.

    Returns:
        List of (key_name, value) tuples if JSON parsing succeeds.

    Raises:
        ValueError: If text is not valid JSON or not a flat object.
    """
    data = json.loads(text)
    if not isinstance(data, dict):
        raise ValueError("JSON input must be a flat object")
    pairs: list[tuple[str, str]] = []
    for key, value in data.items():
        if not isinstance(key, str) or not isinstance(value, str):
            raise ValueError("JSON keys and values must be strings")
        pairs.append((key.strip(), value.strip()))
    return pairs


def parse_env_line(line: str) -> tuple[str, str] | None:
    """Try to parse a single line as KEY=VALUE (with optional export/quotes).

    Args:
        line: A single line of text.

    Returns:
        (key_name, value) tuple if the line matches, or None.
    """
    match = ENV_LINE_RE.match(line)
    if match:
        key = match.group(1)
        value = match.group(2)
        if key and value:
            return (key, value)
    return None


def find_key_value_in_messy_text(line: str) -> tuple[str, str] | None:
    """Extract a key name and value from messy/natural language text.

    Uses known API key prefixes to locate values and context words
    to infer the canonical key name.

    Args:
        line: A single line of messy text.

    Returns:
        (key_name, value) tuple if a key-value pair is found, or None.
    """
    # Find any token that looks like an API key value
    tokens = line.split()
    value_token: str | None = None
    for token in tokens:
        # Strip common trailing punctuation
        cleaned = token.strip(",.;:\"'`")
        for prefix in KEY_VALUE_PREFIXES:
            if cleaned.startswith(prefix):
                value_token = cleaned
                break
        if value_token:
            break

    # If no known prefix matched, look for any long token (likely an API key)
    if not value_token:
        for token in tokens:
            cleaned = token.strip(",.;:\"'`")
            # A token 20+ chars with mixed alphanumeric is likely a key value
            if len(cleaned) >= 20 and re.search(r"[a-zA-Z]", cleaned) and re.search(r"[0-9]", cleaned):
                value_token = cleaned
                break

    if not value_token:
        return None

    # Try to infer the key name from context words in the line
    line_lower = line.lower()
    key_name: str | None = None

    # Special handling for stripe secret vs publishable keys
    if value_token.startswith("sk_live_") or value_token.startswith("sk_test_"):
        if "stripe" in line_lower:
            key_name = "STRIPE_SECRET_KEY"
    if value_token.startswith("pk_live_") or value_token.startswith("pk_test_"):
        if "stripe" in line_lower:
            key_name = "STRIPE_PUBLISHABLE_KEY"

    # Special handling for AWS keys
    if value_token.startswith("AKIA"):
        key_name = "AWS_ACCESS_KEY_ID"

    if key_name is None:
        for context_word, canonical_name in CONTEXT_TO_KEY.items():
            if context_word in line_lower:
                key_name = canonical_name
                break

    # If no known context word matched, try to build a key name from words in the line
    if key_name is None:
        # Extract meaningful words (skip common filler words and the value itself)
        filler = {"my", "the", "a", "an", "is", "key", "api", "token", "secret", "for", "of", "it", "and", "or"}
        words = [w for w in re.findall(r"[a-zA-Z]+", line) if w.lower() not in filler and w != value_token and len(w) > 1]
        if words:
            key_name = "_".join(w.upper() for w in words[:3]) + "_API_KEY"

    return (key_name, value_token) if key_name else None


def parse_input(stream: TextIO) -> list[tuple[str, str]]:
    """Parse API keys from an input stream in any supported format.

    Tries JSON first, then line-by-line env/messy parsing.

    Args:
        stream: Input text stream to parse.

    Returns:
        List of (key_name, value) tuples.
    """
    text = stream.read()
    if not text.strip():
        return []

    # Try JSON first
    try:
        return parse_json(text)
    except (json.JSONDecodeError, ValueError):
        pass

    # Line-by-line parsing
    pairs: list[tuple[str, str]] = []
    unknown_counter = 0

    for raw_line in text.splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#"):
            continue

        # Try standard env line
        env_result = parse_env_line(line)
        if env_result:
            pairs.append(env_result)
            continue

        # Try messy text heuristics
        messy_result = find_key_value_in_messy_text(line)
        if messy_result:
            key_name, value = messy_result
            if key_name:
                pairs.append((key_name, value))
            else:
                unknown_counter += 1
                pairs.append((f"UNKNOWN_KEY_{unknown_counter}", value))
            continue

        # If the line contains an = but didn't match env regex, try a looser split
        if "=" in line:
            parts = line.split("=", 1)
            key_candidate = parts[0].strip().strip("\"'")
            val_candidate = parts[1].strip().strip("\"'")
            if key_candidate and val_candidate:
                # Normalize key: uppercase, replace spaces/dashes with underscores
                normalized_key = re.sub(r"[\s\-]+", "_", key_candidate).upper()
                pairs.append((normalized_key, val_candidate))

    return pairs


def main() -> None:
    """Entry point: parse keys from file or stdin and output KEY=VALUE lines."""
    if len(sys.argv) < 2:
        print("Usage: parser.py <file_path> | parser.py --stdin", file=sys.stderr)
        sys.exit(1)

    if sys.argv[1] == "--stdin":
        stream = sys.stdin
    else:
        file_path = sys.argv[1]
        try:
            stream = open(file_path, "r", encoding="utf-8")
        except FileNotFoundError:
            print(f"File not found: {file_path}", file=sys.stderr)
            sys.exit(1)
        except PermissionError:
            print(f"Permission denied: {file_path}", file=sys.stderr)
            sys.exit(1)

    try:
        pairs = parse_input(stream)
    except Exception as exc:
        print(f"Failed to parse input: {exc}", file=sys.stderr)
        sys.exit(1)
    finally:
        if stream is not sys.stdin:
            stream.close()

    if not pairs:
        print("No keys found in input", file=sys.stderr)
        sys.exit(1)

    # Deduplicate, keeping last occurrence
    seen: dict[str, str] = {}
    for key, value in pairs:
        seen[key] = value

    for key, value in seen.items():
        print(f"{key}={value}")


if __name__ == "__main__":
    main()
