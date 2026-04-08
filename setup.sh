#!/usr/bin/env bash
# setup.sh — SecretKeys Plugin Installer for Claude Code
# Installs the encrypted API key vault plugin.

set -euo pipefail

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
BOLD='\033[1m'
NC='\033[0m' # No Color

VAULT_DIR="$HOME/.claude-vault"
CLAUDE_DIR="$HOME/.claude"
COMMANDS_DIR="$CLAUDE_DIR/commands"
SETTINGS_FILE="$CLAUDE_DIR/settings.json"

# Determine the directory where this script lives (repo root)
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

info()    { printf "${BLUE}[info]${NC}  %s\n" "$1"; }
success() { printf "${GREEN}[ok]${NC}    %s\n" "$1"; }
warn()    { printf "${YELLOW}[warn]${NC}  %s\n" "$1"; }
error()   { printf "${RED}[error]${NC} %s\n" "$1"; }

# ---------- Step 1: Check GPG ----------
check_gpg() {
    info "Checking for GPG..."
    if command -v gpg >/dev/null 2>&1; then
        success "GPG is installed ($(gpg --version | head -1))"
    else
        warn "GPG is not installed."
        if command -v brew >/dev/null 2>&1; then
            printf "  Install GPG via Homebrew? (y/n) "
            read -r answer
            if [ "$answer" = "y" ] || [ "$answer" = "Y" ]; then
                info "Installing gnupg via Homebrew..."
                brew install gnupg
                success "GPG installed."
            else
                error "GPG is required. Install it manually: brew install gnupg"
                exit 1
            fi
        else
            error "GPG is required. Install Homebrew first (https://brew.sh) then run: brew install gnupg"
            exit 1
        fi
    fi
}

# ---------- Step 2: Check Python ----------
check_python() {
    info "Checking for Python 3..."
    if command -v python3 >/dev/null 2>&1; then
        PY_VERSION=$(python3 -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")')
        PY_MAJOR=$(echo "$PY_VERSION" | cut -d. -f1)
        PY_MINOR=$(echo "$PY_VERSION" | cut -d. -f2)
        if [ "$PY_MAJOR" -ge 3 ] && [ "$PY_MINOR" -ge 11 ]; then
            success "Python $PY_VERSION is installed."
        else
            warn "Python $PY_VERSION found, but 3.11+ is recommended."
            printf "  Continue anyway? (y/n) "
            read -r answer
            if [ "$answer" != "y" ] && [ "$answer" != "Y" ]; then
                error "Install Python 3.11+ and try again."
                exit 1
            fi
        fi
    else
        error "Python 3 is required. Install it from https://python.org or via Homebrew: brew install python@3.11"
        exit 1
    fi
}

# ---------- Step 2.5: Check OS keychain availability ----------
check_keychain() {
    info "Checking OS keychain availability..."
    if source "$SCRIPT_DIR/src/keystore.sh" && keystore_available; then
        success "OS keychain is available ($KEYSTORE_OS). Passphrases will be stored securely."
    else
        warn "OS keychain not available. You may need to enter passphrases manually."
    fi

    # Configure GPG agent cache timeout (10 minutes)
    info "Configuring GPG agent cache..."
    local gpg_agent_conf="$HOME/.gnupg/gpg-agent.conf"
    mkdir -p "$HOME/.gnupg"
    chmod 700 "$HOME/.gnupg"
    if ! grep -q "default-cache-ttl" "$gpg_agent_conf" 2>/dev/null; then
        printf 'default-cache-ttl 600\n' >> "$gpg_agent_conf"
        printf 'max-cache-ttl 7200\n' >> "$gpg_agent_conf"
    fi
    # Allow loopback pinentry for non-interactive passphrase seeding
    if ! grep -q "allow-loopback-pinentry" "$gpg_agent_conf" 2>/dev/null; then
        printf 'allow-loopback-pinentry\n' >> "$gpg_agent_conf"
    fi
    gpgconf --kill gpg-agent 2>/dev/null || true
    success "GPG agent configured (10 min cache, loopback pinentry)."
}

# ---------- Step 3: Install thefuzz ----------
install_thefuzz() {
    info "Checking for thefuzz Python package..."
    if python3 -c "import thefuzz" >/dev/null 2>&1; then
        success "thefuzz is already installed."
    else
        printf "  Install thefuzz (fuzzy matching library) via pip? (y/n) "
        read -r answer
        if [ "$answer" = "y" ] || [ "$answer" = "Y" ]; then
            info "Installing thefuzz..."
            pip3 install thefuzz --quiet
            success "thefuzz installed."
        else
            warn "Skipping thefuzz. Fuzzy alias matching will not work without it."
        fi
    fi
}

# ---------- Step 4: Create vault directory ----------
create_vault_dir() {
    info "Creating vault directory at $VAULT_DIR..."
    mkdir -p "$VAULT_DIR"
    mkdir -p "$VAULT_DIR/src"
    mkdir -p "$VAULT_DIR/hooks"
    success "Vault directory created."
}

# ---------- Step 5: Copy source files ----------
copy_src() {
    info "Copying source files to $VAULT_DIR/src/..."
    if [ -d "$SCRIPT_DIR/src" ]; then
        cp "$SCRIPT_DIR/src/vault.sh"    "$VAULT_DIR/src/vault.sh"
        cp "$SCRIPT_DIR/src/parser.py"   "$VAULT_DIR/src/parser.py"
        cp "$SCRIPT_DIR/src/fuzzy.py"    "$VAULT_DIR/src/fuzzy.py"
        cp "$SCRIPT_DIR/src/scrubber.sh" "$VAULT_DIR/src/scrubber.sh"
        cp "$SCRIPT_DIR/src/keystore.sh" "$VAULT_DIR/src/keystore.sh"
        cp "$SCRIPT_DIR/src/aliases.json" "$VAULT_DIR/src/aliases.json"
        success "Source files copied."
    else
        error "src/ directory not found in $SCRIPT_DIR. Are you running this from the repo root?"
        exit 1
    fi
}

# ---------- Step 6: Copy hook scripts ----------
copy_hooks() {
    info "Copying hook scripts to $VAULT_DIR/hooks/..."
    if [ -d "$SCRIPT_DIR/hooks" ]; then
        cp "$SCRIPT_DIR/hooks/pre-tool-hook.sh"  "$VAULT_DIR/hooks/pre-tool-hook.sh"
        cp "$SCRIPT_DIR/hooks/post-tool-hook.sh" "$VAULT_DIR/hooks/post-tool-hook.sh"
        chmod +x "$VAULT_DIR/hooks/pre-tool-hook.sh"
        chmod +x "$VAULT_DIR/hooks/post-tool-hook.sh"
        chmod +x "$VAULT_DIR/src/vault.sh"
        chmod +x "$VAULT_DIR/src/scrubber.sh"
        success "Hook scripts copied and made executable."
    else
        error "hooks/ directory not found in $SCRIPT_DIR. Are you running this from the repo root?"
        exit 1
    fi
}

# ---------- Step 7: Copy slash commands ----------
copy_commands() {
    info "Copying slash commands to $COMMANDS_DIR/..."
    mkdir -p "$COMMANDS_DIR"
    if [ -d "$SCRIPT_DIR/commands" ]; then
        cp "$SCRIPT_DIR/commands/vault-setup.md" "$COMMANDS_DIR/vault-setup.md"
        cp "$SCRIPT_DIR/commands/vault.md"       "$COMMANDS_DIR/vault.md"
        cp "$SCRIPT_DIR/commands/vault-add.md"   "$COMMANDS_DIR/vault-add.md"
        success "Slash commands copied."
    else
        error "commands/ directory not found in $SCRIPT_DIR. Are you running this from the repo root?"
        exit 1
    fi
}

# ---------- Step 8: Configure hooks in Claude Code settings ----------
configure_hooks() {
    info "Configuring hooks in Claude Code settings..."
    mkdir -p "$CLAUDE_DIR"

    # The hook config we want to ensure is present
    HOOK_CONFIG='{
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "Bash",
        "hooks": [
          {
            "type": "command",
            "command": "bash ~/.claude-vault/hooks/pre-tool-hook.sh"
          }
        ]
      }
    ],
    "PostToolUse": [
      {
        "matcher": "Bash",
        "hooks": [
          {
            "type": "command",
            "command": "bash ~/.claude-vault/hooks/post-tool-hook.sh"
          }
        ]
      }
    ]
  }
}'

    if [ -f "$SETTINGS_FILE" ]; then
        # Merge with existing settings using Python (available since we checked for it)
        python3 -c "
import json, sys

with open('$SETTINGS_FILE', 'r') as f:
    try:
        settings = json.load(f)
    except json.JSONDecodeError:
        settings = {}

new_hooks = json.loads('''$HOOK_CONFIG''')['hooks']

if 'hooks' not in settings:
    settings['hooks'] = {}

for hook_type in ['PreToolUse', 'PostToolUse']:
    if hook_type not in settings['hooks']:
        settings['hooks'][hook_type] = []
    # Check if our hook is already present
    existing_commands = []
    for entry in settings['hooks'][hook_type]:
        for h in entry.get('hooks', []):
            existing_commands.append(h.get('command', ''))
    new_entry = new_hooks[hook_type][0]
    new_cmd = new_entry['hooks'][0]['command']
    if new_cmd not in existing_commands:
        settings['hooks'][hook_type].append(new_entry)

with open('$SETTINGS_FILE', 'w') as f:
    json.dump(settings, f, indent=2)
    f.write('\n')
"
        success "Hooks merged into existing settings."
    else
        echo "$HOOK_CONFIG" | python3 -c "
import json, sys
config = json.load(sys.stdin)
with open('$SETTINGS_FILE', 'w') as f:
    json.dump(config, f, indent=2)
    f.write('\n')
"
        success "Settings file created with hook configuration."
    fi
}

# ---------- Main ----------
main() {
    printf "\n${BOLD}SecretKeys Plugin Installer${NC}\n"
    printf "Encrypted API key vault for Claude Code\n\n"

    check_gpg
    check_keychain
    check_python
    install_thefuzz
    create_vault_dir
    copy_src
    copy_hooks
    copy_commands
    configure_hooks

    printf "\n${GREEN}${BOLD}Installation complete!${NC}\n\n"
    printf "Next steps:\n"
    printf "  1. Open Claude Code\n"
    printf "  2. Type ${BOLD}/vault-setup${NC} to set up your encrypted vault\n"
    printf "  3. Follow the prompts to add your API keys\n\n"
    printf "Your keys will auto-load in all future Claude Code sessions.\n"
    printf "Use ${BOLD}/vault${NC} to manage keys anytime.\n\n"
}

main "$@"
