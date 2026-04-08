#!/usr/bin/env bash
#
# vault.sh — Core vault operations for SecretKeys plugin
# Manages encrypted API key storage using GPG symmetric encryption (AES-256)
#

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=keystore.sh
source "$SCRIPT_DIR/keystore.sh"

VAULT_DIR="$HOME/.claude-vault"
VAULT_FILE="$VAULT_DIR/keys.gpg"

# ─── Helpers ────────────────────────────────────────────────────────────────

_err() {
    printf 'Error: %s\n' "$1" >&2
    return 1
}

_info() {
    printf '%s\n' "$1"
}

_confirm() {
    local prompt="${1:-Continue?}"
    printf '%s [y/N] ' "$prompt" >&2
    read -r answer
    case "$answer" in
        [yY]|[yY][eE][sS]) return 0 ;;
        *) return 1 ;;
    esac
}

_vault_exists() {
    [ -f "$VAULT_FILE" ]
}

# Securely delete a file (overwrite then remove)
_secure_delete() {
    local file="$1"
    if [ -f "$file" ]; then
        # Overwrite with random data before unlinking
        dd if=/dev/urandom of="$file" bs=1024 count=4 conv=notrunc 2>/dev/null || true
        rm -f "$file"
    fi
}

# Create a temp file and register cleanup on EXIT
_make_temp() {
    local tmpfile
    tmpfile="$(mktemp "${TMPDIR:-/tmp}/vault.XXXXXXXXXX")"
    # shellcheck disable=SC2064
    trap "_secure_delete '$tmpfile'" EXIT
    printf '%s' "$tmpfile"
}

# Encrypt a plaintext KEY=VALUE file into the vault
# Retrieves passphrase from OS keychain and passes it explicitly to GPG.
# Pinentry is NEVER used — only Touch ID / system password.
_encrypt_file() {
    local input="$1"
    local passphrase
    # Try GPG agent first (no prompt), fall back to OS keychain (Touch ID once)
    if gpg -d --quiet --batch --pinentry-mode error "$VAULT_FILE" >/dev/null 2>&1; then
        # Agent has it cached — encrypt using agent
        gpg --symmetric --cipher-algo AES256 --batch --yes \
            --pinentry-mode error -o "$VAULT_FILE" "$input"
    else
        # Agent doesn't have it — get from keychain (Touch ID) and pass explicitly
        passphrase="$(_keystore_retrieve_from_os)" || {
            _err "Failed to authenticate. Check Touch ID / system password."
            return 1
        }
        printf '%s' "$passphrase" | gpg --symmetric --cipher-algo AES256 --batch --yes \
            --pinentry-mode loopback --passphrase-fd 0 -o "$VAULT_FILE" "$input"
        # Seed GPG agent for future calls
        _seed_gpg_agent "$passphrase"
        passphrase=""
    fi
}

# Decrypt vault to stdout as KEY=VALUE lines
# Uses GPG agent if cached, otherwise retrieves from OS keychain (Touch ID once).
# Pinentry popup is NEVER triggered.
_decrypt_to_stdout() {
    # Try GPG agent first (no prompt if cached)
    local output
    if output="$(gpg -d --quiet --batch --pinentry-mode error "$VAULT_FILE" 2>/dev/null)"; then
        printf '%s' "$output"
        return 0
    fi

    # Agent doesn't have it — get from keychain (Touch ID) and decrypt explicitly
    local passphrase
    passphrase="$(_keystore_retrieve_from_os)" || {
        _err "Failed to authenticate. Check Touch ID / system password."
        return 1
    }
    output="$(printf '%s' "$passphrase" | gpg -d --quiet --batch \
        --pinentry-mode loopback --passphrase-fd 0 "$VAULT_FILE" 2>/dev/null)"
    # Seed GPG agent for future calls
    _seed_gpg_agent "$passphrase"
    passphrase=""
    printf '%s' "$output"
}

# ─── Public Functions ───────────────────────────────────────────────────────

vault_init() {
    if [ -d "$VAULT_DIR" ]; then
        _info "Vault directory already exists at $VAULT_DIR"
    else
        mkdir -p "$VAULT_DIR"
        chmod 700 "$VAULT_DIR"
        _info "Created vault directory at $VAULT_DIR"
    fi
}

vault_encrypt() {
    local input_file="${1:-}"
    if [ -z "$input_file" ]; then
        _err "Usage: vault.sh encrypt <input_file>"
        return 1
    fi
    if [ ! -f "$input_file" ]; then
        _err "File not found: $input_file"
        return 1
    fi

    vault_init

    if _vault_exists; then
        _confirm "A vault already exists. Overwrite it?" || return 1
    fi

    # Ensure passphrase exists in keychain
    local passphrase
    if ! passphrase="$(_keystore_retrieve_from_os 2>/dev/null)"; then
        passphrase="$(keystore_generate)"
        keystore_store "$passphrase"
    fi

    # Direct encrypt for initial setup (GPG agent may not have cache yet)
    printf '%s' "$passphrase" | gpg --symmetric --cipher-algo AES256 --batch --yes --passphrase-fd 0 -o "$VAULT_FILE" "$input_file"
    _seed_gpg_agent "$passphrase"
    passphrase=""
    _info "Vault encrypted successfully at $VAULT_FILE"
}

vault_decrypt() {
    if ! _vault_exists; then
        _err "No vault found. Run /vault-setup first."
        return 1
    fi

    _decrypt_to_stdout
}

vault_list() {
    if ! _vault_exists; then
        _err "No vault found. Run /vault-setup first."
        return 1
    fi

    local decrypted
    decrypted="$(_decrypt_to_stdout)" || {
        _err "Failed to decrypt vault. Check your passphrase."
        return 1
    }

    _info "Keys stored in vault:"
    while IFS= read -r line; do
        # Skip empty lines and comments
        case "$line" in
            ''|'#'*) continue ;;
        esac
        # Extract key name (everything before first =)
        printf '  %s\n' "${line%%=*}"
    done <<< "$decrypted"
}

vault_add() {
    local key_name="${1:-}"
    local key_value="${2:-}"

    if [ -z "$key_name" ] || [ -z "$key_value" ]; then
        _err "Usage: vault.sh add <key_name> <key_value>"
        return 1
    fi

    vault_init

    local tmpfile
    tmpfile="$(_make_temp)"

    if _vault_exists; then
        # Decrypt existing vault to temp file
        _decrypt_to_stdout > "$tmpfile" || {
            _err "Failed to decrypt vault."
            return 1
        }

        # Check for duplicate key
        if grep -q "^${key_name}=" "$tmpfile" 2>/dev/null; then
            _confirm "Key '$key_name' already exists. Replace it?" || return 1
            local filtered
            filtered="$(grep -v "^${key_name}=" "$tmpfile")"
            printf '%s\n' "$filtered" > "$tmpfile"
        fi
    fi

    # Append new key
    printf '%s=%s\n' "$key_name" "$key_value" >> "$tmpfile"

    # Re-encrypt
    _encrypt_file "$tmpfile"
    _secure_delete "$tmpfile"
    trap - EXIT

    _info "Key '$key_name' added to vault."
}

vault_remove() {
    local key_name="${1:-}"

    if [ -z "$key_name" ]; then
        _err "Usage: vault.sh remove <key_name>"
        return 1
    fi

    if ! _vault_exists; then
        _err "No vault found. Run /vault-setup first."
        return 1
    fi

    local tmpfile
    tmpfile="$(_make_temp)"

    _decrypt_to_stdout > "$tmpfile" || {
        _err "Failed to decrypt vault."
        return 1
    }

    # Check key exists
    if ! grep -q "^${key_name}=" "$tmpfile" 2>/dev/null; then
        _secure_delete "$tmpfile"
        trap - EXIT
        _err "Key '$key_name' not found in vault."
        return 1
    fi

    _confirm "Remove key '$key_name' from vault?" || {
        _secure_delete "$tmpfile"
        trap - EXIT
        return 1
    }

    # Filter out the key
    local filtered
    filtered="$(grep -v "^${key_name}=" "$tmpfile")"
    printf '%s\n' "$filtered" > "$tmpfile"

    # Re-encrypt
    _encrypt_file "$tmpfile"
    _secure_delete "$tmpfile"
    trap - EXIT

    _info "Key '$key_name' removed from vault."
}

vault_get() {
    local key_name="${1:-}"

    if [ -z "$key_name" ]; then
        _err "Usage: vault.sh get <key_name>"
        return 1
    fi

    if ! _vault_exists; then
        _err "No vault found. Run /vault-setup first."
        return 1
    fi

    local decrypted
    decrypted="$(_decrypt_to_stdout)" || {
        _err "Failed to decrypt vault. Check your passphrase."
        return 1
    }

    local match
    match="$(grep "^${key_name}=" <<< "$decrypted" | head -n 1)" || true

    if [ -z "$match" ]; then
        _err "Key '$key_name' not found in vault."
        return 1
    fi

    # Output value only (everything after first =)
    printf '%s\n' "${match#*=}"
}

vault_import() {
    local file_path="${1:-}"

    if [ -z "$file_path" ]; then
        _err "Usage: vault.sh import <file_path>"
        return 1
    fi

    if [ ! -f "$file_path" ]; then
        _err "File not found: $file_path"
        return 1
    fi

    vault_init

    local script_dir
    script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    local parser="$script_dir/parser.py"

    if [ ! -f "$parser" ]; then
        _err "Parser not found at $parser"
        return 1
    fi

    local parsed
    parsed="$(python3 "$parser" "$file_path")" || {
        _err "Failed to parse file: $file_path"
        return 1
    }

    if [ -z "$parsed" ]; then
        _err "No keys found in file: $file_path"
        return 1
    fi

    _info "Parsed keys from $file_path:"
    while IFS= read -r line; do
        case "$line" in
            ''|'#'*) continue ;;
        esac
        printf '  %s\n' "${line%%=*}"
    done <<< "$parsed"

    _confirm "Encrypt these keys into your vault?" || return 1

    if _vault_exists; then
        _confirm "A vault already exists. Overwrite it?" || return 1
    fi

    local tmpfile
    tmpfile="$(_make_temp)"
    printf '%s\n' "$parsed" > "$tmpfile"

    _encrypt_file "$tmpfile"
    _secure_delete "$tmpfile"
    trap - EXIT

    _info "Keys imported and encrypted successfully."
}

vault_setup_secure() {
    # Secure setup: parses, encrypts, and deletes in one operation.
    # Only key NAMES are output — values never reach stdout.
    local file_path="${1:-}"
    local delete_original="${2:-no}"

    if [ -z "$file_path" ]; then
        _err "Usage: vault.sh setup-secure <file_path> [delete-original]"
        return 1
    fi

    if [ ! -f "$file_path" ]; then
        _err "File not found: $file_path"
        return 1
    fi

    vault_init

    local script_dir
    script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    local parser="$script_dir/parser.py"
    local fuzzy="$script_dir/fuzzy.py"

    if [ ! -f "$parser" ]; then
        _err "Parser not found at $parser"
        return 1
    fi

    # Parse the file into a temp file (values never printed to stdout)
    local tmpfile
    tmpfile="$(_make_temp)"
    python3 "$parser" "$file_path" > "$tmpfile" 2>/dev/null || {
        _err "Failed to parse file: $file_path"
        _secure_delete "$tmpfile"
        trap - EXIT
        return 1
    }

    local key_count=0
    local key_names=""
    while IFS= read -r line; do
        case "$line" in
            ''|'#'*) continue ;;
        esac
        key_count=$((key_count + 1))
        local name="${line%%=*}"
        local value="${line#*=}"
        # Only output key name + masked value (first 3 chars...last 4 chars)
        local masked
        if [ ${#value} -gt 7 ]; then
            masked="${value:0:3}...${value: -4}"
        else
            masked="****"
        fi
        printf '  %d. %-30s = %s\n' "$key_count" "$name" "$masked"
        key_names="${key_names}${name}\n"
    done < "$tmpfile"

    if [ "$key_count" -eq 0 ]; then
        _err "No keys found in file: $file_path"
        _secure_delete "$tmpfile"
        trap - EXIT
        return 1
    fi

    _info "Found $key_count API key(s):"
    # (key list already printed above)

    if _vault_exists; then
        _confirm "A vault already exists. Overwrite it?" || {
            _secure_delete "$tmpfile"
            trap - EXIT
            return 1
        }
    fi

    # Generate and store passphrase in OS keychain
    local passphrase
    passphrase="$(keystore_generate)"
    keystore_store "$passphrase" || {
        _err "Failed to store passphrase in system keychain."
        _secure_delete "$tmpfile"
        trap - EXIT
        return 1
    }

    # Initial encrypt — no vault exists yet so GPG agent has nothing cached.
    # Use passphrase directly via fd, then seed GPG agent for future calls.
    printf '%s' "$passphrase" | gpg --symmetric --cipher-algo AES256 --batch --yes --passphrase-fd 0 -o "$VAULT_FILE" "$tmpfile"
    # Seed GPG agent so subsequent operations don't need Keychain
    _seed_gpg_agent "$passphrase"
    passphrase=""
    _secure_delete "$tmpfile"
    trap - EXIT

    # Generate aliases if fuzzy.py exists
    if [ -f "$fuzzy" ]; then
        printf '%b' "$key_names" | python3 "$fuzzy" generate >/dev/null 2>&1 || true
    fi

    # Delete original file if requested
    if [ "$delete_original" = "delete-original" ]; then
        _secure_delete "$file_path"
        _info "Original file securely deleted."
    fi

    _info "Vault encrypted successfully. Keys will auto-load in all Claude Code sessions."
}

vault_reset() {
    if ! _vault_exists; then
        _err "No vault found. Nothing to reset."
        return 1
    fi

    _info "WARNING: This will permanently delete your encrypted vault."
    _info "Your API keys inside it will be unrecoverable without the passphrase."
    printf 'Type RESET to confirm: ' >&2
    read -r answer
    if [ "$answer" != "RESET" ]; then
        _info "Reset cancelled."
        return 1
    fi

    _secure_delete "$VAULT_FILE"
    keystore_delete 2>/dev/null || true
    # Also clear the alias map
    local script_dir
    script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    local aliases_file="$script_dir/aliases.json"
    if [ -f "$aliases_file" ]; then
        printf '{}' > "$aliases_file"
    fi

    _info "Vault deleted. Run /vault-setup to create a new vault."
}

vault_export() {
    local output_path="${1:-./.env}"

    if ! _vault_exists; then
        _err "No vault found. Run /vault-setup first."
        return 1
    fi

    if [ -f "$output_path" ]; then
        _confirm "File '$output_path' already exists. Overwrite?" || return 1
    fi

    local decrypted
    decrypted="$(_decrypt_to_stdout)" || {
        _err "Failed to decrypt vault. Check your passphrase."
        return 1
    }

    printf '%s\n' "$decrypted" > "$output_path"
    _info "Vault exported to $output_path"
    _info "WARNING: This file contains plain text secrets. Handle with care."
}

# ─── CLI Dispatcher ─────────────────────────────────────────────────────────

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    command="${1:-}"
    shift 2>/dev/null || true

    case "$command" in
        init)     vault_init "$@" ;;
        encrypt)  vault_encrypt "$@" ;;
        decrypt)  vault_decrypt "$@" ;;
        list)     vault_list "$@" ;;
        add)      vault_add "$@" ;;
        remove)   vault_remove "$@" ;;
        get)      vault_get "$@" ;;
        import)   vault_import "$@" ;;
        setup-secure) vault_setup_secure "$@" ;;
        reset)    vault_reset "$@" ;;
        export)   vault_export "$@" ;;
        *)
            printf 'Usage: vault.sh <command> [args...]\n\n'
            printf 'Commands:\n'
            printf '  init                  Create vault directory\n'
            printf '  encrypt <file>        Encrypt a KEY=VALUE file into the vault\n'
            printf '  decrypt               Decrypt vault to stdout\n'
            printf '  list                  List key names in vault\n'
            printf '  add <name> <value>    Add a key to the vault\n'
            printf '  remove <name>         Remove a key from the vault\n'
            printf '  get <name>            Get a single key value\n'
            printf '  import <file>         Parse and import keys from a file\n'
            printf '  setup-secure <file>   Parse, encrypt, delete in one step (no key exposure)\n'
            printf '  reset                 Delete vault (forgot passphrase / start over)\n'
            printf '  export [path]         Export vault to .env file\n'
            exit 1
            ;;
    esac
fi
