# Wrapper routed-auth passthrough

## Overview

`scripts/claude-wrapper.sh` (installed as `/usr/local/bin/claude` in the
container images) wraps `/usr/local/bin/claude-real` and sets up
subscription-first authentication. That behavior broke routed launches: a
launch whose environment points `ANTHROPIC_BASE_URL` at a gateway (for
example OpenRouter, via `bin/cap-route.sh env guest` in the captain repo,
external to this image repo) and carries the gateway key in
`ANTHROPIC_AUTH_TOKEN` lost its token, because the wrapper unset
`ANTHROPIC_AUTH_TOKEN` and exported `CLAUDE_USE_SUBSCRIPTION`. Claude then
started unauthenticated ("Not logged in").

This change does what ADR-0001 (`docs/architecture/adr/`) recorded as out
of scope for that mission: it alters the wrapper's
subscription-vs-API-key auth preference, but only when a routed gateway
env is present.

## Changes

The wrapper now branches in `authenticate()`:

- **Routed launch** (`ANTHROPIC_BASE_URL` set and `ANTHROPIC_AUTH_TOKEN`
  non-empty): the caller's env passes through untouched. The wrapper does
  not unset the token and does not export `CLAUDE_USE_SUBSCRIPTION`,
  `CLAUDE_BYPASS_BALANCE_CHECK` or `CLAUDE_CODE_ENTRYPOINT`.
- **No routed env** (no base URL, or an empty token): the original
  subscription-first behavior, unchanged. The `CLAUDE_CODE_OAUTH_TOKEN`
  mission-token env also passes through, as before.

## Performance Impact

None. The branch adds two shell parameter tests at the top of
`authenticate()`, before the existing subscription logic.

## Testing

`scripts/test-claude-wrapper.sh` runs the wrapper against a fake
`claude-real` that reports its inherited auth env (with unset variables
distinguished from empty ones), and asserts both branches: routed
passthrough, subscription fallback, empty-token fallback,
`CLAUDE_CODE_OAUTH_TOKEN` passthrough, and `bash -n`. The routed
assertions fail against the pre-fix wrapper and pass against this one.

## Next Steps

- Rebuild `claude-base` and the derived images after merge (the captain
  owns this; out of scope here).
- Re-run a routed lan-spawn mission to confirm the preflight no longer
  reports an AUTHENTICATION failure.
