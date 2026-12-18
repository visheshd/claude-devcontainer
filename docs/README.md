# Documentation index

## Architecture

- [ADR-0001: claude-base image freshness](architecture/adr/ADR-0001-claude-base-image-freshness.md) -
  pinning `claude-code`, the Node 22 base image bump, and why the auth
  wrapper (`scripts/claude-wrapper.sh`) was fixed rather than removed.

## Features

- [Wrapper routed-auth passthrough](features/wrapper-routed-auth/implementation.md) -
  how `scripts/claude-wrapper.sh` detects a routed gateway launch
  (`ANTHROPIC_BASE_URL` + `ANTHROPIC_AUTH_TOKEN`) and passes that auth env
  through instead of forcing subscription auth.

## Other docs

- [Security](SECURITY.md) - authentication model, credential handling, and
  container isolation.
- [Migration guide](migration-guide.md)
- [Custom images](custom-images/README.md)
- [Mounting examples](examples/README.md)
