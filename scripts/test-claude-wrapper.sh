#!/bin/bash
# Test script for the claude wrapper's authentication behavior
# Verifies that a routed launch (ANTHROPIC_BASE_URL + ANTHROPIC_AUTH_TOKEN)
# keeps its auth env, and that without that env the wrapper keeps its
# subscription-first behavior.

# No `set -e`: the tests themselves check exit statuses.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WRAPPER="$SCRIPT_DIR/claude-wrapper.sh"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

FAILURES=0

echo "=== Claude Wrapper Auth Test ==="

# The wrapper hardcodes REAL_CLAUDE=/usr/local/bin/claude-real, which only
# exists inside the container. Point a copy of the wrapper at a fake binary
# that reports the auth-related env it was launched with.
FAKE_CLAUDE="$WORK/claude-real-fake"
cat > "$FAKE_CLAUDE" <<'EOF'
#!/bin/bash
# Print the auth-relevant environment as seen by the exec'd real binary.
# An unset variable prints as VAR=<unset>, so a variable that is exported
# with an empty value stays distinguishable from one that is absent.
for v in ANTHROPIC_BASE_URL ANTHROPIC_AUTH_TOKEN ANTHROPIC_API_KEY \
         CLAUDE_USE_SUBSCRIPTION CLAUDE_BYPASS_BALANCE_CHECK \
         CLAUDE_CODE_ENTRYPOINT CLAUDE_CODE_OAUTH_TOKEN; do
    if [ -z "${!v+x}" ]; then
        printf '%s=<unset>\n' "$v"
    else
        printf '%s=%s\n' "$v" "${!v}"
    fi
done
EOF
chmod +x "$FAKE_CLAUDE"

sed "s|REAL_CLAUDE=\"/usr/local/bin/claude-real\"|REAL_CLAUDE=\"$FAKE_CLAUDE\"|" \
    "$WRAPPER" > "$WORK/claude-wrapper-under-test.sh"
chmod +x "$WORK/claude-wrapper-under-test.sh"

# Fail loudly if the sed above stopped matching the wrapper's source text.
if ! grep -qF "REAL_CLAUDE=\"$FAKE_CLAUDE\"" "$WORK/claude-wrapper-under-test.sh"; then
    echo "✗ Could not rewrite REAL_CLAUDE in the wrapper copy; test setup is broken"
    exit 1
fi

run_wrapper() {
    # Run the wrapper in a clean env with a throwaway HOME so the container
    # (or host) state cannot leak into the result. Any VAR=VAL arguments
    # are exported into that env.
    env -i PATH="$PATH" HOME="$WORK/home" "$@" \
        bash "$WORK/claude-wrapper-under-test.sh" claude 2>/dev/null
}

# Helper: run the wrapper with a var set/unset and grep its fake output.
# -F: expectations are fixed strings (URLs contain '.'); -x: whole line.
assert_env() {
    local label="$1" expect="$2" output="$3"
    if echo "$output" | grep -qxF "$expect"; then
        echo "✓ $label: $expect"
    else
        echo "✗ $label: expected '$expect' in:" >&2
        echo "$output" | sed 's/^/    /' >&2
        FAILURES=$((FAILURES + 1))
    fi
}

if [ ! -f "$WRAPPER" ]; then
    echo "✗ Wrapper not found at $WRAPPER"
    exit 1
fi
echo "✓ Wrapper found: $WRAPPER"

# Test 1: Routed launch keeps ANTHROPIC_BASE_URL and ANTHROPIC_AUTH_TOKEN
# and does not export the subscription env vars.
echo -e "\nTest 1: Routed launch keeps the caller's auth env..."
ROUTED_OUTPUT=$(run_wrapper \
    ANTHROPIC_BASE_URL="https://openrouter.ai/api" \
    ANTHROPIC_AUTH_TOKEN="sk-or-test-token" \
    ANTHROPIC_API_KEY=)
assert_env "routed base url kept"   "ANTHROPIC_BASE_URL=https://openrouter.ai/api" "$ROUTED_OUTPUT"
assert_env "routed token kept"      "ANTHROPIC_AUTH_TOKEN=sk-or-test-token"        "$ROUTED_OUTPUT"
assert_env "routed: no subscription flag" "CLAUDE_USE_SUBSCRIPTION=<unset>"      "$ROUTED_OUTPUT"
assert_env "routed: no balance bypass"    "CLAUDE_BYPASS_BALANCE_CHECK=<unset>" "$ROUTED_OUTPUT"
assert_env "routed: no entrypoint"        "CLAUDE_CODE_ENTRYPOINT=<unset>"      "$ROUTED_OUTPUT"
# The routed env prefix clears ANTHROPIC_API_KEY to empty; the wrapper must
# keep it empty (set-but-empty), not unset it or fill it.
assert_env "routed: api key kept empty"   "ANTHROPIC_API_KEY="                  "$ROUTED_OUTPUT"

# Test 2: Without the routed env, the wrapper behaves as before:
# subscription auth exports, and both token vars are cleared.
echo -e "\nTest 2: Non-routed launch keeps subscription behavior..."
PLAIN_OUTPUT=$(run_wrapper CLAUDE_CODE_OAUTH_TOKEN="mission-oauth-token")
assert_env "subscription flag exported" "CLAUDE_USE_SUBSCRIPTION=true"        "$PLAIN_OUTPUT"
assert_env "balance bypass exported"    "CLAUDE_BYPASS_BALANCE_CHECK=true"    "$PLAIN_OUTPUT"
assert_env "entrypoint exported"        "CLAUDE_CODE_ENTRYPOINT=container-wrapper" "$PLAIN_OUTPUT"
assert_env "auth token unset"           "ANTHROPIC_AUTH_TOKEN=<unset>"        "$PLAIN_OUTPUT"
assert_env "api key unset"              "ANTHROPIC_API_KEY=<unset>"           "$PLAIN_OUTPUT"

# Test 3: A base URL alone (empty token) is NOT a routed launch.
echo -e "\nTest 3: Base URL with empty token falls back to subscription auth..."
EMPTY_TOKEN_OUTPUT=$(run_wrapper \
    ANTHROPIC_BASE_URL="https://openrouter.ai/api" \
    ANTHROPIC_AUTH_TOKEN=)
assert_env "empty token: subscription flag" "CLAUDE_USE_SUBSCRIPTION=true" "$EMPTY_TOKEN_OUTPUT"
assert_env "empty token: token unset"       "ANTHROPIC_AUTH_TOKEN=<unset>" "$EMPTY_TOKEN_OUTPUT"

# Test 3b: The reverse pair (token set, base URL unset) is also NOT a
# routed launch; the wrapper takes the subscription path.
echo -e "\nTest 3b: Token without base URL falls back to subscription auth..."
REVERSE_PAIR_OUTPUT=$(run_wrapper ANTHROPIC_AUTH_TOKEN="sk-or-test-token")
assert_env "reverse pair: subscription flag" "CLAUDE_USE_SUBSCRIPTION=true"      "$REVERSE_PAIR_OUTPUT"
assert_env "reverse pair: token unset"       "ANTHROPIC_AUTH_TOKEN=<unset>"      "$REVERSE_PAIR_OUTPUT"
assert_env "reverse pair: api key unset"     "ANTHROPIC_API_KEY=<unset>"         "$REVERSE_PAIR_OUTPUT"
assert_env "reverse pair: no entrypoint"     "CLAUDE_CODE_ENTRYPOINT=container-wrapper" "$REVERSE_PAIR_OUTPUT"

# Test 4: The CLAUDE_CODE_OAUTH_TOKEN mission-token env passes through
# untouched in the non-routed case.
echo -e "\nTest 4: CLAUDE_CODE_OAUTH_TOKEN passes through..."
assert_env "oauth token passthrough" "CLAUDE_CODE_OAUTH_TOKEN=mission-oauth-token" "$PLAIN_OUTPUT"

# Test 5: Syntax check.
echo -e "\nTest 5: Syntax check..."
if bash -n "$WRAPPER"; then
    echo "✓ Wrapper syntax is clean"
else
    echo "✗ Wrapper has a syntax error"
    FAILURES=$((FAILURES + 1))
fi

echo -e "\n=== Test Complete ==="
if [ "$FAILURES" -eq 0 ]; then
    echo "All checks passed."
    exit 0
else
    echo "$FAILURES check(s) failed."
    exit 1
fi
