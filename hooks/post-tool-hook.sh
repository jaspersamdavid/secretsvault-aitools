#!/usr/bin/env bash
# Post-tool hook: Scrubs key values from command output before Claude sees it
# Runs at harness level — Claude cannot see this output
#
# Invoked by Claude Code after every Bash tool use:
#   bash ~/.claude-vault/hooks/post-tool-hook.sh
#
# Reads command stdout from stdin, replaces any vault key values with
# [REDACTED], and writes the scrubbed output to stdout.

VAULT_PATH="$HOME/.claude-vault/keys.gpg"
KEYSTORE_SCRIPT="$HOME/.claude-vault/src/keystore.sh"

# If no vault exists, pass through unchanged
if [ ! -f "$VAULT_PATH" ]; then
    cat
    exit 0
fi

# Source keystore for passphrase retrieval; on failure, pass through
if [ ! -f "$KEYSTORE_SCRIPT" ]; then
    cat
    exit 0
fi
source "$KEYSTORE_SCRIPT"

# Retrieve passphrase from OS keychain; on failure, pass through
PASSPHRASE="$(keystore_retrieve 2>/dev/null)"
if [ $? -ne 0 ] || [ -z "$PASSPHRASE" ]; then
    cat
    exit 0
fi

# Decrypt vault to get values; on failure, pass through unchanged
DECRYPTED=$(printf '%s' "$PASSPHRASE" | gpg -d --quiet --batch --passphrase-fd 0 "$VAULT_PATH" 2>/dev/null)
if [ $? -ne 0 ] || [ -z "$DECRYPTED" ]; then
    # Clear passphrase from memory
    PASSPHRASE=""
    cat
    exit 0
fi

# Clear passphrase from memory
PASSPHRASE=""

# Collect all non-empty values, sorted by length descending
# (longest first prevents partial-match replacement bugs)
VALUES=()
while IFS='=' read -r key value; do
    [[ -z "$key" || "$key" == \#* ]] && continue
    if [ -n "$value" ]; then
        VALUES+=("$value")
    fi
done <<< "$DECRYPTED"

# Clear decrypted data from memory
DECRYPTED=""

# If no values to scrub, pass through
if [ ${#VALUES[@]} -eq 0 ]; then
    cat
    exit 0
fi

# Sort values by length descending using a simple insertion sort
# This ensures longer values are replaced first
for ((i = 1; i < ${#VALUES[@]}; i++)); do
    j=$i
    while ((j > 0)) && [ ${#VALUES[j]} -gt ${#VALUES[j-1]} ]; do
        tmp="${VALUES[j]}"
        VALUES[j]="${VALUES[j-1]}"
        VALUES[j-1]="$tmp"
        ((j--))
    done
done

# Read all output into memory
OUTPUT=$(cat)

# Replace each value with [REDACTED]
# Use awk for safe literal string replacement (no regex special char issues)
for val in "${VALUES[@]}"; do
    if [ -n "$val" ]; then
        OUTPUT=$(awk -v find="$val" -v rep="[REDACTED]" '
        {
            idx = index($0, find)
            while (idx > 0) {
                $0 = substr($0, 1, idx - 1) rep substr($0, idx + length(find))
                idx = index($0, find)
            }
            print
        }' <<< "$OUTPUT")
    fi
done

printf '%s' "$OUTPUT"
