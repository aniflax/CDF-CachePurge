# Changelog

All notable changes to this project are documented here.

## [1.1.0] - 2026-12-24

### Added

- Selective purge flags: `--all`, repeatable `--url <url>`, repeatable `--prefix <prefix>`, and repeatable `--tag <tag>`.
- `--dry-run` to print the exact API endpoint and JSON payload without calling Cloudflare.
- `--help` / `-h` and `--version` / `-v` flags.
- Mocked test suite at `tests/run-tests.sh` (no real credentials or network required).
- GitHub Actions CI workflow running syntax checks, ShellCheck, and the test suite on `ubuntu-latest` and `macos-latest`.
- `CONTRIBUTING.md`, `.editorconfig`, and deployment integration snippets in the README.

### Changed

- Enforced strict shell error handling (`set -euo pipefail`).
- Added clear, non-zero-exit validation for missing `CF_API_TOKEN` and zone configuration.
- Added clean Cloudflare API error handling: checks HTTP status and `"success": true` without requiring `jq`.
- Added safe JSON escaping for URLs, prefixes, and tags.
- Ensured `CF_API_TOKEN` is never printed in normal, error, or `--dry-run` output.
- Improved zone auto-lookup error handling when `CF_ZONE` is used.
- Default invocation remains backward compatible: `./purge-cache.sh` still purges everything.

### Documentation

- Rewrote `README.md` with a quick start, full CLI flag reference, examples, copy-paste CI/Docker hooks, and least-privilege token guidance.
