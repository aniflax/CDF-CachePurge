# Contributing

Thanks for helping improve CDF-CachePurge. The goal is to stay small, dependency-free, and safe to drop into any project.

## Local checks

Run these before opening a pull request:

```bash
bash -n purge-cache.sh tests/run-tests.sh
shellcheck purge-cache.sh tests/run-tests.sh   # optional locally; required in CI
bash tests/run-tests.sh
```

The test suite uses a mocked `curl` and needs **no Cloudflare credentials or network access**.

## Guidelines

- Keep runtime dependencies to standard macOS/Linux tools (`bash`, `curl`, `grep`, `sed`, `awk`). Do not require `jq`.
- Stay compatible with macOS's default Bash 3.2 (no associative arrays, `mapfile`, `${var,,}`, or `nameref`).
- Quote all expansions and preserve the existing default behavior: running `./purge-cache.sh` with no flags purges everything.
- Never print or log `CF_API_TOKEN`. `--dry-run` and error output must stay token-free.
- Add or update a mocked test in `tests/run-tests.sh` for behavior changes.
- Update `README.md` and `CHANGELOG.md` when user-facing behavior changes.

## Pull requests

1. Fork the repository and create a branch from `main`.
2. Make your change and run the local checks above.
3. Keep commits focused and use a clear message (for example, `feat: add ...`, `fix: ...`, `docs: ...`).
4. Open a PR describing what changed, why, and the test output.

## Reporting issues

When reporting a bug, include your OS, Bash version (`bash --version`), the command/flags used, and the relevant output with any tokens **redacted**.
