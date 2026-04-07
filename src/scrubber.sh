#!/usr/bin/env bash
# Standalone scrubber: reads stdin, replaces vault key values with [REDACTED]
#
# Usage:
#   echo "output" | bash src/scrubber.sh           # Scrub mode (default)
#   echo "output" | bash src/scrubber.sh --check    # Check mode: exit 0 if clean, exit 1 if keys found
#
# Scrub mode:  replaces key values with [REDACTED], writes to stdout
# Check mode:  silent, exits 0 if no keys found in input, exits 1 if keys detected

VAULT_PATH="$HOME/.claude-vault/keys.gpg"
KEYSTORE_SCRIPT="$HOME/.claude-vault/src/keystore.sh"
CHECK_MODE=0

# Parse arguments
if [ "${1:-}" = "--check" ]; then
    CHECK_MODE=1
fi

# If no vault exists, pass through (scrub mode) or exit clean (check mode)
if [ ! -f "$VAULT_PATH" ]; then
    if [ "$CHECK_MODE" -eq 1 ]; then
        cat > /dev/null
        exit 0
    else
        cat
        exit 0
    fi
fi

# Source keystore for passphrase retrieval; on failure, pass through / exit clean
if [ ! -f "$KEYSTORE_SCRIPT" ]; then
    if [ "$CHECK_MODE" -eq 1 ]; then
        cat > /dev/null
        exit 0
    else
        cat
        exit 0
    fi
fi
source "$KEYSTORE_SCRIPT"

# Retrieve passphrase from OS keychain; on failure, pass through / exit clean
PASSPHRASE="$(keystore_retrieve 2>/dev/null)"
if [ $? -ne 0 ] || [ -z "$PASSPHRASE" ]; then
    if [ "$CHECK_MODE" -eq 1 ]; then
        cat > /dev/null
        exit 0
    else
        cat
        exit 0
    fi
fi

# Decrypt vault to get values; on failure, pass through / exit clean
DECRYPTED=$(printf '%s' "$PASSPHRASE" | gpg -d --quiet --batch --passphrase-fd 0 "$VAULT_PATH" 2>/dev/null)
if [ $? -ne 0 ] || [ -z "$DECRYPTED" ]; then
    # Clear passphrase from memory
    PASSPHRASE=""
    if [ "$CHECK_MODE" -eq 1 ]; then
        cat > /dev/null
        exit 0
    else
        cat
        exit 0
    fi
fi

# Clear passphrase from memory
PASSPHRASE=""

# Collect all non-empty values, sorted by length descending
VALUES=()
while IFS='=' read -r key value; do
    [[ -z "$key" || "$key" == \#* ]] && continue
    if [ -n "$value" ]; then
        VALUES+=("$value")
    fi
done <<< "$DECRYPTED"

# Clear decrypted data from memory
DECRYPTED=""

# If no values to scrub, pass through / exit clean
if [ ${#VALUES[@]} -eq 0 ]; then
    if [ "$CHECK_MODE" -eq 1 ]; then
        cat > /dev/null
        exit 0
    else
        cat
        exit 0
    fi
fi

# Sort values by length descending (longest first to prevent partial matches)
for ((i = 1; i < ${#VALUES[@]}; i++)); do
    j=$i
    while ((j > 0)) && [ ${#VALUES[j]} -gt ${#VALUES[j-1]} ]; do
        tmp="${VALUES[j]}"
        VALUES[j]="${VALUES[j-1]}"
        VALUES[j-1]="$tmp"
        ((j--))
    done
done

# Read all input
OUTPUT=$(cat)

if [ "$CHECK_MODE" -eq 1 ]; then
    # Check mode: look for any value in the output
    for val in "${VALUES[@]}"; do
        if [ -n "$val" ]; then
            # Use awk for literal string search (no regex issues)
            FOUND=$(awk -v find="$val" '
            {
                if (index($0, find) > 0) {
                    print "FOUND"
                    exit
                }
            }' <<< "$OUTPUT")
            if [ "$FOUND" = "FOUND" ]; then
                exit 1
            fi
        fi
    done
    exit 0
else
    # Scrub mode: replace each value with [REDACTED]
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
fi
