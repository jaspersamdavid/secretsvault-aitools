#!/usr/bin/env python3
"""Fuzzy alias matching for SecretKeys vault.

Resolves user input (potentially misspelled) to canonical key names
using the alias map stored in aliases.json.

Usage:
    python3 fuzzy.py resolve <user_input>       — resolve to canonical key name
    python3 fuzzy.py generate                   — auto-generate aliases (key names from stdin)
    python3 fuzzy.py list                       — list all aliases
"""

from __future__ import annotations

import json
import os
import sys
from datetime import date
from typing import Any

# Path to the alias map file (same directory as this script)
ALIASES_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "aliases.json")

# Try to import thefuzz; fall back to simple substring matching if unavailable
try:
    from thefuzz import fuzz  # type: ignore[import-untyped]
    HAS_THEFUZZ = True
except ImportError:
    HAS_THEFUZZ = False

# Well-known alias mappings for common services
KNOWN_ALIASES: dict[str, list[str]] = {
    "OPENAI_API_KEY": ["openai", "gpt", "chatgpt", "oai"],
    "ANTHROPIC_API_KEY": ["anthropic", "claude", "ant"],
    "SUPABASE_KEY": ["supabase", "supa"],
    "NVIDIA_NIM_API_KEY": ["nvidia", "nim"],
    "STRIPE_API_KEY": ["stripe"],
    "STRIPE_SECRET_KEY": ["stripe_secret"],
    "STRIPE_PUBLISHABLE_KEY": ["stripe_pub"],
    "GITHUB_TOKEN": ["github", "gh"],
    "SLACK_TOKEN": ["slack"],
    "AWS_ACCESS_KEY_ID": ["aws_access", "aws_key"],
    "AWS_SECRET_ACCESS_KEY": ["aws_secret"],
    "MINIMAX_API_KEY": ["minimax", "mini"],
}


def load_aliases() -> dict[str, Any]:
    """Load the alias map from disk.

    Returns:
        The alias map dictionary, or empty dict if file doesn't exist.
    """
    if not os.path.exists(ALIASES_PATH):
        return {}
    with open(ALIASES_PATH, "r", encoding="utf-8") as f:
        return json.load(f)


def save_aliases(alias_map: dict[str, Any]) -> None:
    """Save the alias map to disk.

    Args:
        alias_map: The alias map dictionary to persist.
    """
    with open(ALIASES_PATH, "w", encoding="utf-8") as f:
        json.dump(alias_map, f, indent=2)
        f.write("\n")


def generate_aliases_for_key(key_name: str) -> list[str]:
    """Generate alias list for a given key name.

    Uses known aliases if available, otherwise splits on underscores
    and drops common suffixes (API, KEY, TOKEN, SECRET).

    Args:
        key_name: The canonical key name (e.g., OPENAI_API_KEY).

    Returns:
        List of lowercase alias strings.
    """
    # Check known aliases first
    if key_name in KNOWN_ALIASES:
        return list(KNOWN_ALIASES[key_name])

    # Generic: split on _, drop common suffixes, use remaining words
    drop_words = {"API", "KEY", "TOKEN", "SECRET", "ACCESS", "ID"}
    parts = key_name.upper().split("_")
    meaningful = [p.lower() for p in parts if p not in drop_words]

    aliases: list[str] = []
    if meaningful:
        # Full joined name as first alias
        full = "_".join(meaningful)
        aliases.append(full)
        # Each individual word if there are multiple
        if len(meaningful) > 1:
            aliases.extend(meaningful)

    return aliases if aliases else [key_name.lower()]


def fuzzy_score(query: str, candidate: str) -> int:
    """Compute a similarity score between query and candidate.

    Uses thefuzz if available, otherwise falls back to simple
    substring containment check.

    Args:
        query: The user's input string.
        candidate: An alias or key name to compare against.

    Returns:
        Integer score from 0 to 100.
    """
    if HAS_THEFUZZ:
        return fuzz.ratio(query.lower(), candidate.lower())
    # Fallback: exact match = 100, substring = 85, else 0
    q = query.lower()
    c = candidate.lower()
    if q == c:
        return 100
    if q in c or c in q:
        return 85
    return 0


def resolve(user_input: str) -> tuple[int, str]:
    """Resolve user input to a canonical key name.

    Checks exact matches first, then fuzzy matches against all aliases.

    Args:
        user_input: The user's (potentially misspelled) input.

    Returns:
        Tuple of (exit_code, output_message).
        exit_code 0: single match found, output is the key name.
        exit_code 1: no match found.
        exit_code 2: ambiguous, output is candidate key names (one per line).
    """
    alias_map = load_aliases()
    query = user_input.strip()
    query_lower = query.lower()
    query_upper = query.upper()

    # 1. Exact match against key names
    for key_name in alias_map:
        if query_upper == key_name.upper():
            return (0, key_name)

    # 2. Exact match against aliases
    for key_name, entry in alias_map.items():
        for alias in entry.get("aliases", []):
            if query_lower == alias.lower():
                return (0, key_name)

    # 3. Fuzzy matching against all aliases and key names
    candidates: dict[str, int] = {}  # key_name -> best score
    for key_name, entry in alias_map.items():
        # Score against key name itself
        score = fuzzy_score(query, key_name)
        if score >= 80:
            candidates[key_name] = max(candidates.get(key_name, 0), score)

        # Score against each alias
        for alias in entry.get("aliases", []):
            score = fuzzy_score(query, alias)
            if score >= 80:
                candidates[key_name] = max(candidates.get(key_name, 0), score)

    if len(candidates) == 0:
        return (1, "No matching key found")
    elif len(candidates) == 1:
        return (0, next(iter(candidates)))
    else:
        # Multiple matches — sort by score descending
        sorted_candidates = sorted(candidates.items(), key=lambda x: x[1], reverse=True)
        return (2, "\n".join(name for name, _ in sorted_candidates))


def cmd_resolve(user_input: str) -> None:
    """Handle the 'resolve' subcommand.

    Args:
        user_input: The user's query string.
    """
    exit_code, output = resolve(user_input)
    if exit_code == 1:
        print(output, file=sys.stderr)
    else:
        print(output)
    sys.exit(exit_code)


def cmd_generate() -> None:
    """Handle the 'generate' subcommand.

    Reads key names from stdin (one per line) and generates aliases.
    Merges with existing aliases, preserving any custom user additions.
    """
    alias_map = load_aliases()
    today = date.today().isoformat()

    key_names: list[str] = []
    for line in sys.stdin:
        name = line.strip()
        if name:
            key_names.append(name)

    if not key_names:
        print("No key names provided on stdin", file=sys.stderr)
        sys.exit(1)

    for key_name in key_names:
        generated = generate_aliases_for_key(key_name)
        if key_name in alias_map:
            # Merge: keep existing aliases, add any new generated ones
            existing = set(alias_map[key_name].get("aliases", []))
            merged = list(existing | set(generated))
            alias_map[key_name]["aliases"] = sorted(merged)
        else:
            alias_map[key_name] = {
                "aliases": sorted(generated),
                "added": today,
            }

    save_aliases(alias_map)
    print(f"Generated aliases for {len(key_names)} key(s)")


def cmd_list() -> None:
    """Handle the 'list' subcommand. Prints all key names and their aliases."""
    alias_map = load_aliases()
    if not alias_map:
        print("No aliases configured")
        return
    for key_name, entry in sorted(alias_map.items()):
        aliases = ", ".join(entry.get("aliases", []))
        print(f"{key_name}: {aliases}")


def main() -> None:
    """Entry point: dispatch to the appropriate subcommand."""
    if len(sys.argv) < 2:
        print(
            "Usage: fuzzy.py resolve <input> | fuzzy.py generate | fuzzy.py list",
            file=sys.stderr,
        )
        sys.exit(1)

    command = sys.argv[1]

    if command == "resolve":
        if len(sys.argv) < 3:
            print("Usage: fuzzy.py resolve <user_input>", file=sys.stderr)
            sys.exit(1)
        cmd_resolve(sys.argv[2])
    elif command == "generate":
        cmd_generate()
    elif command == "list":
        cmd_list()
    else:
        print(f"Unknown command: {command}", file=sys.stderr)
        print(
            "Usage: fuzzy.py resolve <input> | fuzzy.py generate | fuzzy.py list",
            file=sys.stderr,
        )
        sys.exit(1)


if __name__ == "__main__":
    main()
