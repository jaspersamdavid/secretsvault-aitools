# SecretsVault for AI Tools

Encrypted API key vault for LLM CLI tools like Claude Code, Codex, and others. Your secrets stay secret — the AI never sees your raw API keys.

## The Problem

When using AI coding assistants (Claude Code, OpenAI Codex, etc.), you need API keys for external services. But:

- Pasting keys into chat **exposes them to the AI model**
- Keys in `.env` files get **accidentally committed to git**
- Keys scattered across projects are **hard to manage**
- AI assistants can **read and leak** keys from environment variables

## How SecretsVault Solves This

SecretsVault encrypts your API keys with GPG and stores them in a local vault. A hook system auto-injects keys as environment variables at runtime — so the AI can **use** your keys without ever **seeing** them.

```
You: "build me an app that calls the OpenAI API"

AI writes: os.environ["OPENAI_API_KEY"]     (just a reference, not the actual key)

Pre-hook fires (invisible to AI):
  -> Retrieves passphrase from OS keychain (Touch ID / system password)
  -> Decrypts vault
  -> Exports keys as env vars

Command runs with real keys available

Post-hook fires (invisible to AI):
  -> Scrubs any leaked key values from output

AI sees: clean output with [REDACTED] values
```

### What the AI never sees

- Your raw API key values
- The vault passphrase (stored in OS keychain, protected by Touch ID / system password)
- Hook internals (they run at the harness level, outside AI context)

### What gets committed to git (safe)

```python
# This is all that ends up in your code — just variable references
client = OpenAI(api_key=os.environ["OPENAI_API_KEY"])
```

## Supported AI Tools

- **Claude Code** (Anthropic) — full hook integration
- Any tool that runs bash commands with environment variables

## Quick Start

### 1. Install

```bash
git clone https://github.com/jaspersamdavidthomas/secretsvault-aitools.git
cd secretsvault-aitools
bash setup.sh
```

Or one-command:

```bash
curl -fsSL https://raw.githubusercontent.com/jaspersamdavidthomas/secretsvault-aitools/main/setup.sh | bash
```

### 2. Set up your vault

In Claude Code:

```
/vault-setup
```

It will ask for a file path containing your keys. Create a text file with your keys in any format:

**Standard .env:**
```
OPENAI_API_KEY=sk-xxxxx
SUPABASE_KEY=eyJxxxxx
```

**JSON:**
```json
{"OPENAI_API_KEY": "sk-xxxxx", "SUPABASE_KEY": "eyJxxxxx"}
```

**Messy notes (auto-detected):**
```
openai key: sk-xxxxx
my supabase is eyJxxxxx
```

The vault will:
1. Parse your keys (auto-detect format)
2. Encrypt with GPG (AES-256)
3. Store the passphrase in your OS keychain (Touch ID / system password)
4. Securely delete the original file

### 3. Use your keys

Just code normally. Your keys auto-load in every session:

```
You: "make a request to the OpenAI API"
AI writes: os.environ["OPENAI_API_KEY"]
It just works.
```

## Commands

| Command | Description |
|---------|-------------|
| `/vault-setup` | First-time vault setup |
| `/vault` | List stored key names |
| `/vault add` | Add a new key |
| `/vault remove <name>` | Remove a key (fuzzy matched) |
| `/vault export [path]` | Export keys to .env file |
| `/vault aliases` | View/edit key aliases |
| `/vault reset` | Delete vault and start over |

## Security Model

### Encryption
- **GPG AES-256** symmetric encryption
- Passphrase auto-generated (64-char random) and stored in OS keychain
- User authenticates via Touch ID, system password, or Windows Hello

### What's encrypted
- All API key values in `~/.claude-vault/keys.gpg`

### What's NOT encrypted (safe as plain text)
- Key names (e.g., `OPENAI_API_KEY`) — not secrets
- Alias map — just nicknames for key names
- Hook scripts — contain logic, no secrets

### AI access boundaries
- Cannot read `keys.gpg` — encrypted
- Cannot see hook output — runs at harness level
- Cannot see env var values — injected in subprocess only
- Cannot see leaked keys — post-hook scrubs output

### OS Keychain Integration

| OS | Credential Store | Auth Method |
|----|-----------------|-------------|
| macOS | Keychain | Touch ID / system password |
| Windows | PasswordVault | Windows Hello / PIN |
| Linux | GNOME Keyring | Session password |

## Alias System

Keys get auto-generated aliases for fuzzy matching:

```
OPENAI_API_KEY    -> openai, gpt, chatgpt, oai
ANTHROPIC_API_KEY -> anthropic, claude, ant
SUPABASE_KEY      -> supabase, supa
MINIMAX_API_KEY   -> minimax, mini
```

Misspellings resolve automatically:
- `openaai` -> `OPENAI_API_KEY`
- `subapase` -> `SUPABASE_KEY`

## Supported Key Formats

The parser auto-detects and handles:
- Standard `.env` (`KEY=value`)
- JSON objects (`{"KEY": "value"}`)
- Quoted `.env` variants (`export KEY="value"`)
- Messy plain text / notes (`openai key: sk-xxxxx`)
- Common prefixes: `sk-`, `eyJ`, `nvapi-`, `pk_`, `ghp_`, `AKIA`, `mm-`, and more

## Architecture

```
secretsvault-aitools/
├── setup.sh                 # One-command installer
├── src/
│   ├── vault.sh             # Core vault operations
│   ├── keystore.sh          # Cross-platform OS keychain integration
│   ├── parser.py            # Multi-format key parser
│   ├── fuzzy.py             # Fuzzy alias matching
│   ├── scrubber.sh          # Output scrubber (redacts key values)
│   └── aliases.json         # Auto-generated alias map
├── hooks/
│   ├── pre-tool-hook.sh     # Decrypts + exports env vars before commands
│   └── post-tool-hook.sh    # Scrubs key values from command output
└── commands/
    ├── vault-setup.md       # /vault-setup slash command
    ├── vault.md             # /vault slash command
    └── vault-add.md         # /vault-add slash command
```

## Requirements

### macOS
```bash
brew install gnupg python3
pip3 install thefuzz  # optional, for fuzzy alias matching
```

### Windows (WSL recommended)
```bash
sudo apt update && sudo apt install gnupg python3 python3-pip
pip3 install thefuzz  # optional
```
Windows PasswordVault is used for credential storage (accessed via PowerShell).

### Linux (Ubuntu/Debian)
```bash
sudo apt install gnupg python3 python3-pip libsecret-tools
pip3 install thefuzz  # optional
```
GNOME Keyring (`secret-tool`) is used for credential storage.

### Linux (Fedora/RHEL)
```bash
sudo dnf install gnupg2 python3 python3-pip libsecret
pip3 install thefuzz  # optional
```

## License

MIT
