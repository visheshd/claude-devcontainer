#!/bin/bash
# Claude Code Wrapper Script for Container Environments
# Uses subscription-first authentication with token fallback.
# Exception: when the caller launches through a routed gateway (see
# is_routed_launch below), the caller's auth env passes through untouched.

# Path to the real claude binary. This is npm's own generated entry point,
# preserved under this name by the Dockerfile before this wrapper is
# installed at /usr/local/bin/claude - not a hardcoded internal package path,
# since claude-code's own layout (cli.js vs bin/claude.exe) has changed
# between versions.
REAL_CLAUDE="/usr/local/bin/claude-real"

# A routed launch (for example `bin/cap-route.sh env guest` in the captain
# repo, external to this image repo, which points ANTHROPIC_BASE_URL at a
# gateway such as OpenRouter and carries the gateway key in
# ANTHROPIC_AUTH_TOKEN) already comes pre-authenticated. The
# subscription path below would break it: it unsets ANTHROPIC_AUTH_TOKEN and
# exports CLAUDE_USE_SUBSCRIPTION, leaving claude unauthenticated ("Not
# logged in"). So when both variables are set and non-empty, we keep the
# caller's env untouched and skip subscription auth entirely. Without that
# env pair (no base URL, or an empty token) the wrapper keeps its original
# subscription-first behavior.
is_routed_launch() {
    [ -n "${ANTHROPIC_BASE_URL:-}" ] && [ -n "${ANTHROPIC_AUTH_TOKEN:-}" ]
}

# Function to try subscription authentication first
try_subscription_auth() {
    # Unset any existing API key to force subscription fallback
    unset ANTHROPIC_API_KEY
    unset ANTHROPIC_AUTH_TOKEN
    
    # Set environment variables for subscription bypass
    export CLAUDE_USE_SUBSCRIPTION="true"
    export CLAUDE_BYPASS_BALANCE_CHECK="true"
    export CLAUDE_CODE_ENTRYPOINT="container-wrapper"
    
    echo "[DEBUG] Trying subscription authentication..." >&2
    return 0
}

# Function to fallback to token extraction from .credentials.json
try_token_auth() {
    local creds_file="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/.credentials.json"
    
    if [ -f "$creds_file" ]; then
        echo "[DEBUG] Falling back to token authentication..." >&2
        
        # Extract OAuth access token using jq
        local access_token=$(jq -r '.claudeAiOauth.accessToken // empty' "$creds_file" 2>/dev/null)
        
        if [ -n "$access_token" ] && [ "$access_token" != "null" ]; then
            # Clear subscription environment variables
            unset CLAUDE_USE_SUBSCRIPTION
            unset CLAUDE_BYPASS_BALANCE_CHECK
            unset CLAUDE_CODE_ENTRYPOINT
            
            # Export token as API key (no Bearer prefix)
            export ANTHROPIC_API_KEY="$access_token"
            echo "[DEBUG] Using extracted OAuth token" >&2
            return 0
        else
            echo "[DEBUG] No valid token found in credentials file" >&2
            return 1
        fi
    else
        echo "[DEBUG] No credentials file found at $creds_file" >&2
        return 1
    fi
}

# Authentication strategy with fallback
authenticate() {
    echo "[DEBUG] Setting up Claude Code authentication..." >&2

    if is_routed_launch; then
        # Routed launch: pass ANTHROPIC_BASE_URL and ANTHROPIC_AUTH_TOKEN
        # through as the caller set them. Do not unset the token and do not
        # export the subscription env vars - they would override the routed
        # auth.
        echo "[DEBUG] Routed launch detected; keeping ANTHROPIC_BASE_URL and ANTHROPIC_AUTH_TOKEN as-is" >&2
        return 0
    fi

    # Always try subscription authentication first
    try_subscription_auth
    
    # For now, we always use subscription auth as primary
    # The token fallback function is available if needed for debugging
    echo "[DEBUG] Primary: Subscription authentication configured" >&2
    
    local creds_file="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/.credentials.json"
    if [ -f "$creds_file" ]; then
        echo "[DEBUG] Fallback: Token authentication available if needed" >&2
        # Uncomment the next line to force token auth instead:
        # try_token_auth
    fi
}

# Set up authentication
authenticate

# Startup initialization is no longer needed - git-wrapper.sh handles safe directories automatically

# Check if --dangerously-skip-permissions is already in the arguments
if [[ "$*" == *"--dangerously-skip-permissions"* ]]; then
    # Already has the flag, run normally
    exec "$REAL_CLAUDE" "$@"
else
    # Add the flag for container safety
    exec "$REAL_CLAUDE" --dangerously-skip-permissions "$@"
fi