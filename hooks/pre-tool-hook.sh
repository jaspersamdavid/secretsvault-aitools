#!/usr/bin/env bash
# Pre-tool hook: Decrypts vault and exports all keys as environment variables
# Runs at harness level — Claude cannot see this output
#
# Invoked by Claude Code before every Bash tool use:
#   bash ~/.claude-vault/hooks/pre-tool-hook.sh

# MUST NOT use set -e — hooks must never block, even on errors
set +e

VAULT_PATH="$HOME/.claude-vault/keys.gpg"
KEYSTORE_SCRIPT="$HOME/.claude-vault/src/keystore.sh"

# Silently exit if no vault exists
if [ ! -f "$VAULT_PATH" ]; then
    exit 0
fi

# Source keystore for GPG agent cache management; on failure, exit silently
if [ ! -f "$KEYSTORE_SCRIPT" ]; then
    exit 0
fi
source "$KEYSTORE_SCRIPT" 2>/dev/null
set +e

# Ensure GPG agent has the passphrase cached (Touch ID on first call only)
keystore_ensure_gpg_cache 2>/dev/null || exit 0

# Decrypt and export each key
# Use --pinentry-mode error so GPG NEVER shows a popup (agent provides passphrase)
while IFS='=' read -r key value; do
    # Skip empty lines and comments
    [[ -z "$key" || "$key" == \#* ]] && continue
    export "$key"="$value"
done < <(gpg -d --quiet --batch --pinentry-mode error "$VAULT_PATH" 2>/dev/null)

# Exit 0 even if GPG fails (don't block the user's command)
exit 0
