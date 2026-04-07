---
description: Add a new API key to your encrypted vault
---

# Add Key to Vault

The user wants to add a new API key.

## Steps

1. **Get the key name.** Parse it from the user's message if provided, otherwise ask. Validate that it follows the expected format (uppercase letters, digits, underscores). If the user provides a lowercase or informal name like "openai", suggest the conventional form (e.g., `OPENAI_API_KEY`) and confirm.

2. **Get the key value.** Parse it from the user's message if provided, otherwise ask. Do not echo the full value back — only confirm with a masked version (e.g., `sk-...xxxx`).

3. **Add to vault:**
```bash
bash "$HOME/.claude-vault/src/vault.sh" add <KEY_NAME> <KEY_VALUE>
```

4. **Regenerate aliases:**
```bash
bash "$HOME/.claude-vault/src/vault.sh" list | python3 "$HOME/.claude-vault/src/fuzzy.py" generate
```

5. **Confirm:** "Added KEY_NAME to vault. It will be available as an environment variable in all future commands."
