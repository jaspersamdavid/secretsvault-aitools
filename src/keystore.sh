#!/usr/bin/env bash
#
# keystore.sh — Cross-platform credential store for SecretKeys vault
# Stores/retrieves the vault passphrase using the OS-native secure store
# (Keychain on macOS, PasswordVault on Windows, secret-tool on Linux)
#

# Only apply strict mode when run directly, not when sourced
# (sourcing this into hooks would make hooks exit on any error)
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    set -euo pipefail
fi

KEYSTORE_SERVICE="claude-vault"
KEYSTORE_ACCOUNT="claude-vault"
KEYSTORE_OS=""

# ─── Helpers ────────────────────────────────────────────────────────────────

_err() {
    printf 'Error: %s\n' "$1" >&2
    return 1
}

# ─── OS Detection ───────────────────────────────────────────────────────────

_detect_os() {
    local uname_out
    uname_out="$(uname -s)"

    case "$uname_out" in
        Darwin)
            KEYSTORE_OS="macos"
            ;;
        Linux)
            # WSL exposes Microsoft in /proc/version
            if [ -f /proc/version ] && grep -qi 'microsoft' /proc/version 2>/dev/null; then
                KEYSTORE_OS="windows"
            else
                KEYSTORE_OS="linux"
            fi
            ;;
        MINGW*|MSYS*|CYGWIN*)
            KEYSTORE_OS="windows"
            ;;
        *)
            _err "Unsupported operating system: $uname_out"
            ;;
    esac
}

# ─── Availability Check ────────────────────────────────────────────────────

keystore_available() {
    _detect_os

    case "$KEYSTORE_OS" in
        macos)
            command -v security >/dev/null 2>&1
            ;;
        windows)
            command -v powershell.exe >/dev/null 2>&1
            ;;
        linux)
            command -v secret-tool >/dev/null 2>&1
            ;;
        *)
            return 1
            ;;
    esac
}

# ─── Generate Passphrase ───────────────────────────────────────────────────

keystore_generate() {
    local passphrase
    passphrase="$(head -c 48 /dev/urandom | base64 | tr -d '/+=' | head -c 64)"

    if [ ${#passphrase} -lt 32 ]; then
        _err "Failed to generate a sufficiently long passphrase"
    fi

    printf '%s' "$passphrase"
}

# ─── Store Passphrase ──────────────────────────────────────────────────────

keystore_store() {
    local passphrase="${1:-}"

    if [ -z "$passphrase" ]; then
        _err "Usage: keystore_store <passphrase>"
    fi

    _detect_os

    case "$KEYSTORE_OS" in
        macos)
            # Delete existing entry first (if any) to allow re-creation
            security delete-generic-password \
                -a "$KEYSTORE_ACCOUNT" \
                -s "$KEYSTORE_SERVICE" 2>/dev/null || true
            # Store without -T "" so macOS caches authorization after first
            # Touch ID / password prompt (no re-prompt for a few minutes).
            # The keychain item is still protected — first access always
            # requires Touch ID or system password.
            security add-generic-password \
                -a "$KEYSTORE_ACCOUNT" \
                -s "$KEYSTORE_SERVICE" \
                -w "$passphrase" 2>/dev/null \
                || _err "Failed to store passphrase in macOS Keychain"
            ;;
        windows)
            # Use Windows PasswordVault API via PowerShell
            # Protected by Windows Hello / system credentials
            local ps_cmd
            ps_cmd="$(cat <<'PWSH'
[void][Windows.Security.Credentials.PasswordVault,Windows.Security.Credentials,ContentType=WindowsRuntime]
$vault = New-Object Windows.Security.Credentials.PasswordVault
# Remove existing entry if present
try {
    $old = $vault.Retrieve('claude-vault','claude-vault')
    $vault.Remove($old)
} catch {}
$cred = New-Object Windows.Security.Credentials.PasswordCredential('claude-vault','claude-vault',$env:_CV_PASS)
$vault.Add($cred)
PWSH
)"
            _CV_PASS="$passphrase" powershell.exe -NoProfile -Command "$ps_cmd" 2>/dev/null \
                || _err "Failed to store passphrase in Windows Credential Manager"
            ;;
        linux)
            printf '%s' "$passphrase" \
                | secret-tool store \
                    --label="$KEYSTORE_SERVICE" \
                    service "$KEYSTORE_SERVICE" \
                    account "$KEYSTORE_ACCOUNT" 2>/dev/null \
                || _err "Failed to store passphrase in secret-tool"
            ;;
        *)
            _err "Unsupported OS for keystore_store"
            ;;
    esac
}

# ─── GPG Agent Cache ──────────────────────────────────────────────────────
#
# We use GPG agent to cache the passphrase in memory (not on disk).
# On first access: Touch ID / system password → Keychain → seed GPG agent.
# On subsequent access: GPG agent provides it from memory → no prompt.
# GPG agent cache expires after default-cache-ttl (configured in setup.sh).
# Claude cannot read GPG agent's memory — only GPG itself can retrieve it.

VAULT_FILE_FOR_CACHE="$HOME/.claude-vault/keys.gpg"

# Check if GPG agent already has the passphrase cached by attempting a decrypt
# Uses --pinentry-mode error so GPG fails silently instead of showing a popup
_gpg_agent_has_cache() {
    [ -f "$VAULT_FILE_FOR_CACHE" ] || return 1
    gpg -d --quiet --batch --pinentry-mode error "$VAULT_FILE_FOR_CACHE" >/dev/null 2>&1
}

# Seed the GPG agent cache by decrypting once with the keychain passphrase
_seed_gpg_agent() {
    local passphrase="$1"
    [ -f "$VAULT_FILE_FOR_CACHE" ] || return 0
    # Decrypt once using the passphrase — GPG agent will cache it
    # Use --pinentry-mode loopback to avoid any GUI popup during seeding
    printf '%s' "$passphrase" | gpg -d --quiet --batch --pinentry-mode loopback \
        --passphrase-fd 0 "$VAULT_FILE_FOR_CACHE" >/dev/null 2>&1 || true
}

# ─── Retrieve Passphrase ───────────────────────────────────────────────────

# Retrieves the passphrase from the OS keychain.
# If GPG agent already has it cached, this is only needed for non-GPG operations.
# For GPG operations, callers should use keystore_ensure_gpg_cache instead.
_keystore_retrieve_from_os() {
    _detect_os

    local passphrase=""

    case "$KEYSTORE_OS" in
        macos)
            passphrase="$(security find-generic-password \
                -a "$KEYSTORE_ACCOUNT" \
                -s "$KEYSTORE_SERVICE" \
                -w 2>/dev/null)" \
                || _err "Failed to retrieve passphrase from macOS Keychain"
            ;;
        windows)
            local ps_cmd
            ps_cmd="$(cat <<'PWSH'
[void][Windows.Security.Credentials.PasswordVault,Windows.Security.Credentials,ContentType=WindowsRuntime]
$vault = New-Object Windows.Security.Credentials.PasswordVault
$cred = $vault.Retrieve('claude-vault','claude-vault')
$cred.RetrievePassword()
Write-Output $cred.Password
PWSH
)"
            passphrase="$(powershell.exe -NoProfile -Command "$ps_cmd" 2>/dev/null)" \
                || _err "Failed to retrieve passphrase from Windows Credential Manager"
            ;;
        linux)
            passphrase="$(secret-tool lookup \
                service "$KEYSTORE_SERVICE" \
                account "$KEYSTORE_ACCOUNT" 2>/dev/null)" \
                || _err "Failed to retrieve passphrase from secret-tool"
            ;;
        *)
            _err "Unsupported OS for keystore_retrieve"
            ;;
    esac

    if [ -z "$passphrase" ]; then
        _err "No passphrase found in credential store"
    fi

    printf '%s' "$passphrase"
}

# Ensure GPG agent has the passphrase cached.
# First call: Touch ID prompt → Keychain → seed GPG agent.
# Subsequent calls: GPG agent already has it → no prompt.
keystore_ensure_gpg_cache() {
    if _gpg_agent_has_cache; then
        return 0
    fi

    # GPG agent doesn't have it — retrieve from OS keychain (triggers Touch ID)
    local passphrase
    passphrase="$(_keystore_retrieve_from_os)" || return 1

    # Seed GPG agent with the passphrase
    _seed_gpg_agent "$passphrase"
    passphrase=""
}

# Retrieve passphrase from OS keychain (always prompts on macOS with -T "")
# Use keystore_ensure_gpg_cache for GPG operations instead.
keystore_retrieve() {
    _keystore_retrieve_from_os
}

# ─── Delete Passphrase ─────────────────────────────────────────────────────

keystore_delete() {
    _detect_os

    case "$KEYSTORE_OS" in
        macos)
            security delete-generic-password \
                -a "$KEYSTORE_ACCOUNT" \
                -s "$KEYSTORE_SERVICE" 2>/dev/null \
                || _err "Failed to delete passphrase from macOS Keychain (may not exist)"
            ;;
        windows)
            local ps_cmd
            ps_cmd="$(cat <<'PWSH'
[void][Windows.Security.Credentials.PasswordVault,Windows.Security.Credentials,ContentType=WindowsRuntime]
$vault = New-Object Windows.Security.Credentials.PasswordVault
$cred = $vault.Retrieve('claude-vault','claude-vault')
$vault.Remove($cred)
PWSH
)"
            powershell.exe -NoProfile -Command "$ps_cmd" 2>/dev/null \
                || _err "Failed to delete passphrase from Windows Credential Manager"
            ;;
        linux)
            secret-tool clear \
                service "$KEYSTORE_SERVICE" \
                account "$KEYSTORE_ACCOUNT" 2>/dev/null \
                || _err "Failed to delete passphrase from secret-tool"
            ;;
        *)
            _err "Unsupported OS for keystore_delete"
            ;;
    esac
}

# ─── CLI Dispatcher ─────────────────────────────────────────────────────────

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    command="${1:-}"
    shift 2>/dev/null || true

    case "$command" in
        available) keystore_available ;;
        generate)  keystore_generate ;;
        store)     keystore_store "$@" ;;
        retrieve)  keystore_retrieve ;;
        delete)    keystore_delete ;;
        *)
            printf 'Usage: keystore.sh <available|generate|store|retrieve|delete>\n' >&2
            exit 1
            ;;
    esac
fi
