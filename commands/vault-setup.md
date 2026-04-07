---
description: Set up the SecretKeys encrypted vault for the first time
---

# Vault Setup

You are helping the user set up their encrypted API key vault. Follow these steps exactly.

**CRITICAL: You must NEVER see, read, or have access to raw API key values. All parsing and encryption happens inside a single secure command that only returns key names to you.**

## Step 1: Collect Keys

Ask the user to provide a **file path** to a file containing their API keys. Tell them:
- "Create a text file with your API keys (any format: .env, JSON, or plain text notes)"
- "Then give me the file path — I'll parse, encrypt, and securely delete the original in one step"
- "I will never see your actual key values — only the key names"

Drag & drop works to provide the path.

**Do NOT offer a "paste directly" option.** Pasting keys into the chat exposes them to Claude's context. The file path approach keeps keys completely private.

If the user tries to paste keys directly, warn them:
"I can see everything you paste in chat. For security, please save your keys to a file first, then give me the file path. This way I never see your actual key values."

## Step 2: Secure Parse + Encrypt

Once the user provides a file path, run the secure setup command. This single command parses the file, shows only masked key names, encrypts everything, and optionally deletes the original — **without ever exposing raw values to Claude**:

```bash
bash "$HOME/.claude-vault/src/vault.sh" setup-secure <file_path>
```

This will:
1. Parse the file (auto-detects .env, JSON, plain text formats)
2. Print only key names with masked values (e.g., `OPENAI_API_KEY = sk-...xxxx`)
3. Prompt the user for a GPG passphrase via a **popup dialog** (not the terminal)
4. Encrypt all keys into the vault

Before running, tell the user:
- "A popup will appear asking you to choose a passphrase — this is your vault password"
- "Choose something memorable — you'll need it once per session"
- "GPG caches it for 10 minutes so you won't be asked repeatedly"

Ask the user if the parsed key names look correct. If not, ask them to fix the file and re-run.

## Step 3: Cleanup

Ask: "Would you like to securely delete the original file at `<path>`? It's no longer needed since your keys are now encrypted. (yes/no)"

If yes:
```bash
bash "$HOME/.claude-vault/src/vault.sh" setup-secure <file_path> delete-original
```
(If setup-secure already ran without delete-original, just securely delete the file:)
```bash
dd if=/dev/urandom of=<file_path> bs=1024 count=4 conv=notrunc 2>/dev/null && rm -f <file_path>
```

## Step 4: Verify

Run a verification:
```bash
bash "$HOME/.claude-vault/src/vault.sh" list
```

Show the user their stored key names and confirm setup is complete.

Print this message:
"Your vault is set up! Your API keys are encrypted and will auto-load in all future Claude Code sessions. Use /vault to manage your keys."
