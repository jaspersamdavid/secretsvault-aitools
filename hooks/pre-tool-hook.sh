#!/usr/bin/env bash
# Pre-tool hook: Decrypts vault and exports all keys as environment variables
# Runs at harness level — Claude cannot see this output
#
# Invoked by Claude Code before every Bash tool use:
#   bash ~/.claude-vault/hooks/pre-tool-hook.sh

VAULT_PATH="$HOME/.claude-vault/keys.gpg"
KEYSTORE_SCRIPT="$HOME/.claude-vault/src/keystore.sh"

# Silently exit if no vault exists
if [ ! -f "$VAULT_PATH" ]; then
    exit 0
fi

# Source keystore for passphrase retrieval
if [ ! -f "$KEYSTORE_SCRIPT" ]; then
    exit 0
fi
source "$KEYSTORE_SCRIPT"

# Retrieve passphrase from OS keychain
PASSPHRASE="$(keystore_retrieve 2>/dev/null)" || exit 0

# Decrypt and export each key
while IFS='=' read -r key value; do
    # Skip empty lines and comments
    [[ -z "$key" || "$key" == \#* ]] && continue
    export "$key"="$value"
done < <(printf '%s' "$PASSPHRASE" | gpg -d --quiet --batch --passphrase-fd 0 "$VAULT_PATH" 2>/dev/null)

# Clear passphrase from memory
PASSPHRASE=""

# Exit 0 even if GPG fails (don't block the user's command)
exit 0
