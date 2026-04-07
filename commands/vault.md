---
description: Manage your encrypted API key vault
---

# Vault Management

The user wants to manage their encrypted vault. Parse their intent from what they said after `/vault`.

If they just said `/vault` with no subcommand, default to **list**.

## Available operations:

### `list` (default)
Show all stored key names (never show values):
```bash
bash "$HOME/.claude-vault/src/vault.sh" list
```
Display as a clean numbered list. If the vault is empty, tell the user to run `/vault-setup` or `/vault-add`.

### `add`
Ask the user for the key name and value if not already provided. Then:
```bash
bash "$HOME/.claude-vault/src/vault.sh" add <KEY_NAME> <KEY_VALUE>
```
Then regenerate aliases:
```bash
bash "$HOME/.claude-vault/src/vault.sh" list | python3 "$HOME/.claude-vault/src/fuzzy.py" generate
```
Confirm: "Added KEY_NAME to vault."

### `remove <name>`
Resolve the name (could be an alias or misspelling):
```bash
python3 "$HOME/.claude-vault/src/fuzzy.py" resolve <name>
```
If the resolution is ambiguous, show the user the candidates and ask them to pick.

Once resolved, confirm with the user: "Remove RESOLVED_KEY_NAME from vault? (yes/no)"

If yes:
```bash
bash "$HOME/.claude-vault/src/vault.sh" remove <RESOLVED_KEY_NAME>
```

### `export [path]`
Export decrypted keys as a `.env` file:
```bash
bash "$HOME/.claude-vault/src/vault.sh" export [path]
```
**Always warn the user first:** "This will create an unencrypted .env file. Make sure it's in your .gitignore. Continue? (yes/no)"

If no path is given, default to `./.env` in the current working directory.

### `reset`
The user forgot their passphrase or wants to start over. **This is destructive — the old vault is unrecoverable.**

1. Warn the user clearly: "This will permanently delete your encrypted vault. Your API keys inside it will be unrecoverable. You'll need to set up your vault again with /vault-setup."
2. Ask for confirmation: "Type RESET to confirm:"
3. Only proceed if they type exactly `RESET` (case-sensitive)
4. If confirmed:
```bash
bash "$HOME/.claude-vault/src/vault.sh" reset
```
5. Tell them: "Vault deleted. Run /vault-setup to create a new vault."

### `aliases`
Show the alias map:
```bash
python3 "$HOME/.claude-vault/src/fuzzy.py" list
```
Display as a table of key names and their aliases. Offer to let the user add or change aliases.
