# CLAUDE.md — SecretsVault for AI Tools

## Project Overview

Encrypted API key vault for LLM CLI tools. Users provide keys once via file path, the plugin parses, encrypts, and stores them. A hook system auto-injects keys as environment variables at runtime — the AI never sees raw key values.

**Repo name:** `secretsvault-aitools`

## Architecture

```
secretsvault-aitools/
├── setup.sh                 # One-command installer
├── src/
│   ├── vault.sh             # Core vault operations (encrypt, decrypt, add, remove, list, reset)
│   ├── keystore.sh          # Cross-platform OS keychain integration (macOS/Windows/Linux)
│   ├── parser.py            # Multi-format key parser (.env, JSON, plain text, messy notes)
│   ├── fuzzy.py             # Fuzzy alias matching (Levenshtein via thefuzz)
│   ├── scrubber.sh          # Output scrubber (redacts key values)
│   └── aliases.json         # Auto-generated alias map
├── hooks/
│   ├── pre-tool-hook.sh     # Decrypts vault + exports env vars before bash commands
│   └── post-tool-hook.sh    # Scrubs key values from command output
└── commands/
    ├── vault-setup.md       # /vault-setup slash command
    ├── vault.md             # /vault management slash command
    └── vault-add.md         # /vault-add slash command
```

## Security Design

- Vault passphrase is auto-generated (64-char random) and stored in OS keychain
- Authentication: Touch ID (macOS), Windows Hello, or system password
- `setup-secure` command parses + encrypts in one step — AI never sees raw values
- Post-hook scrubs any leaked values from command output (longest-first replacement)
- AI only ever sees key names, never values
- All GPG calls use `--pinentry-mode error` or `--pinentry-mode loopback` — pinentry popup is never triggered
- Passphrase flows: OS Keychain → hook process → GPG stdin. Never exposed to AI context
- Hooks use `set +e` and never source `set -euo pipefail` from keystore.sh (fault-tolerant)

## Coding Conventions

- Bash: POSIX-compatible, shellcheck clean, `$HOME` not hardcoded paths
- Python: type hints on all functions, docstrings on public functions
- No secrets hardcoded anywhere
- User-friendly error messages
- Destructive actions require explicit confirmation
