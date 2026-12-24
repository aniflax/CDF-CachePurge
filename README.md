# CDF-CachePurge

> Purge the Cloudflare edge cache for **any** Cloudflare-managed site from a tiny, dependency-free shell script.

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](./LICENSE)
[![CI](https://github.com/aniflax/CDF-CachePurge/actions/workflows/ci.yml/badge.svg)](https://github.com/aniflax/CDF-CachePurge/actions/workflows/ci.yml)
[![Shell: Bash](https://img.shields.io/badge/shell-bash-4EAA25?logo=gnubash&logoColor=white)](#requirements)
[![Platform: macOS | Linux](https://img.shields.io/badge/platform-macOS%20%7C%20Linux-lightgrey)](#requirements)

Built by [aniflax](https://github.com/aniflax). Licensed under the [MIT License](./LICENSE).

Drop `purge-cache.sh` into any project, add two lines of config, and run it after a deploy whenever Cloudflare is serving stale content. It uses only standard tools already on macOS and Linux (`bash`, `curl`, `grep`, `sed`, `awk`) — no `jq`, no npm, no runtime installs.

## Quick Start

```bash
printf 'CF_API_TOKEN=your_token\nCF_ZONE_ID=your_zone_id\n' > .deploy.env
./purge-cache.sh
```

Default behavior is unchanged: with no flags, the script purges everything in the zone.

Success prints Cloudflare's JSON response and exits `0`:

```json
{"errors":[],"messages":[],"result":{"id":"...","ttl":0},"success":true}
```

## Setup

### 1. Create a least-privilege API token

1. Open [dash.cloudflare.com](https://dash.cloudflare.com) → profile icon → **My Profile** → **API Tokens**.
2. Click **Create Custom Token**.
3. Set permissions to **Zone → Cache Purge → Purge** only.
4. Set **Zone Resources** to **Include → Specific zone → your domain** (avoid "All zones" unless you need it).
5. Create the token and copy it immediately — Cloudflare only shows it once.

> **Least privilege:** `Zone → Cache Purge → Purge` is all you need when using `CF_ZONE_ID`.
> If you use `CF_ZONE` instead (automatic zone lookup), the token also needs **Zone → Zone → Read** for the lookup call. Prefer `CF_ZONE_ID` to keep the token as narrow as possible.

### 2. Configure `.deploy.env`

Place `.deploy.env` **next to `purge-cache.sh`**. It is listed in `.gitignore`, so secrets are never committed.

```bash
CF_API_TOKEN=your_token_here      # required — Zone → Cache Purge → Purge
CF_ZONE_ID=your_zone_id_here      # preferred — fast path, no lookup call
# CF_ZONE=example.com             # alternative — script looks up the zone ID
```

Find your Zone ID in [dash.cloudflare.com](https://dash.cloudflare.com) → your domain → **Overview** → right sidebar → **Zone ID**.

You can also export `CF_API_TOKEN`, `CF_ZONE_ID`, and `CF_ZONE` in the environment instead of using `.deploy.env` — useful for CI and containers. If `.deploy.env` exists, it is loaded first.

## Usage

```text
./purge-cache.sh [options]
```

| Flag | Description |
| --- | --- |
| `--all` | Purge everything in the zone (default when no flags are given) |
| `--url <url>` | Purge a specific URL; repeatable |
| `--prefix <prefix>` | Purge URLs matching a cache prefix; repeatable |
| `--tag <tag>` | Purge by cache tag; repeatable |
| `--dry-run` | Print the exact endpoint and JSON payload without calling Cloudflare |
| `-h`, `--help` | Show help and exit `0` |
| `-v`, `--version` | Show version and exit `0` |

Only **one purge type** may be used per run (`--all`, `--url`, `--prefix`, or `--tag`). `--all` cannot be combined with the others. Multiple values of the same type are allowed.

### Examples

```bash
# Purge everything (same as the original no-flag behavior)
./purge-cache.sh
./purge-cache.sh --all

# Preview the exact request without calling Cloudflare
./purge-cache.sh --dry-run
./purge-cache.sh --url https://example.com/ --dry-run

# Selective purges
./purge-cache.sh --url https://example.com/ --url https://example.com/about
./purge-cache.sh --prefix https://example.com/assets/
./purge-cache.sh --tag homepage
```

`--dry-run` validates config and prints the endpoint and payload. It never calls Cloudflare and never prints `CF_API_TOKEN`.

### Exit codes

| Code | Meaning |
| --- | --- |
| `0` | Success |
| `1` | API, network, or runtime error |
| `2` | Usage or configuration error (missing token/zone, bad flags) |

## Integrations

### GitHub Actions

Add these secrets in your repository settings: `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ZONE_ID`.

```yaml
name: Deploy

on:
  push:
    branches: [main]

jobs:
  deploy:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4

      - name: Deploy site
        run: ./deploy.sh

      - name: Purge Cloudflare cache
        env:
          CF_API_TOKEN: ${{ secrets.CLOUDFLARE_API_TOKEN }}
          CF_ZONE_ID: ${{ secrets.CLOUDFLARE_ZONE_ID }}
        run: ./purge-cache.sh --all
```

For selective purges after HTML-only deploys, use `run: ./purge-cache.sh --url https://example.com/ --url https://example.com/about` in that last step.

### Docker / self-hosted deploy hooks

Copy the script into your image and export the two variables to the container:

```dockerfile
COPY purge-cache.sh /usr/local/bin/purge-cache.sh
RUN chmod +x /usr/local/bin/purge-cache.sh
```

```yaml
# docker-compose.yml
services:
  web:
    environment:
      CF_API_TOKEN: ${CF_API_TOKEN}
      CF_ZONE_ID: ${CF_ZONE_ID}
```

Call it from your deploy hook or CI runner:

```bash
# Docker Compose deploy hook (env is already inside the container)
docker compose exec -T web /usr/local/bin/purge-cache.sh --all

# Self-hosted deploy hook (.deploy.env next to script, or export vars)
/opt/scripts/purge-cache.sh --url https://example.com/
```

## Configuration reference

| Variable | Required | Description |
| --- | --- | --- |
| `CF_API_TOKEN` | Yes | Cloudflare API token with **Zone → Cache Purge → Purge** |
| `CF_ZONE_ID` | No* | Your zone ID — fast path, no lookup request |
| `CF_ZONE` | No* | Domain name (for example `example.com`) used to look up the zone ID when `CF_ZONE_ID` is unset |

\* Set **either** `CF_ZONE_ID` or `CF_ZONE`. `CF_API_TOKEN` is always required.

## How it works

1. Loads `.deploy.env` next to the script (if present), then reads `CF_API_TOKEN` and zone config from the environment.
2. Uses `CF_ZONE_ID` if set; otherwise looks up the zone ID for `CF_ZONE` via the Cloudflare API.
3. Builds one JSON payload (`purge_everything`, `files`, `prefixes`, or `tags`) with safe string escaping.
4. With `--dry-run`, prints the endpoint and payload and exits — no network call, no token output.
5. Calls `POST /client/v4/zones/{zone_id}/purge_cache` and verifies both HTTP 2xx and `"success": true` in the JSON response.
6. Prints the response on success, or a clear error with the HTTP status and response body on failure.

## Requirements & testing

- **Shell:** Bash 3.2+ (works with macOS's default Bash and Linux Bash)
- **Tools:** `curl`, `grep`, `sed`, `awk` (all standard on macOS and Linux). No `jq` required.
- **Tests:** mocked `curl`, no Cloudflare credentials or network access required.

```bash
bash -n purge-cache.sh tests/run-tests.sh
shellcheck purge-cache.sh tests/run-tests.sh   # optional locally; required in CI
bash tests/run-tests.sh
```

CI runs ShellCheck, `bash -n`, and the mock suite on both `ubuntu-latest` and `macos-latest`. See [CONTRIBUTING.md](./CONTRIBUTING.md).

## Troubleshooting

| Message / error | Cause and fix |
| --- | --- |
| `CF_API_TOKEN is required` | Token missing — add it to `.deploy.env` or export it |
| `CF_ZONE_ID or CF_ZONE is required` | Neither zone setting is configured — set `CF_ZONE_ID` (preferred) or `CF_ZONE` |
| `Cloudflare API cache purge failed (HTTP 403)` | Token is invalid, inactive, or missing **Zone → Cache Purge → Purge** |
| `Cloudflare API zone lookup failed` / `could not find a Cloudflare zone ID` | `CF_ZONE` is wrong, token lacks zone read permission, or the zone isn't in your account — set `CF_ZONE_ID` instead |
| `could not reach the Cloudflare API` | Network/DNS problem or `curl` failed to connect |

## Security

- `.deploy.env` contains secrets — it is gitignored; **never commit it**. Keep `.deploy.env` in your `.gitignore` if you copy the script elsewhere.
- The script never prints `CF_API_TOKEN` in normal output, errors, or `--dry-run`.
- The token only needs **Zone → Cache Purge → Purge**; the script cannot modify your site, DNS, or other Cloudflare settings.
- If a token is ever exposed (for example, pasted into a chat or log), revoke and regenerate it in the Cloudflare dashboard.

## Contributing

PRs and issues are welcome — see [CONTRIBUTING.md](./CONTRIBUTING.md) for local checks and guidelines. Release notes live in [CHANGELOG.md](./CHANGELOG.md).

## License

[MIT](./LICENSE)
