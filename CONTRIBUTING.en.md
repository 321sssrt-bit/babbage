# Contributing

[简体中文](CONTRIBUTING.md) · English

Issues, workflow suggestions, and Pull Requests are welcome. Please review these quick guidelines before
submitting:

## Conventions

- **Domain & architecture sources of truth**: follow [GLOSSARY.md](GLOSSARY.md) for domain terminology, and
  [AGENTS.md](AGENTS.md) plus [docs/adr/](docs/adr/) for maintenance and ADR criteria.
- **Keep entry docs slim**: define shared rules once in their single source of truth; place low-frequency
  details and templates in on-demand reference docs instead of duplicating prose.
- **Language layering**: keep runtime skill docs, role specs, and scripts in English; user-facing docs may ship
  in Chinese and English.

## Pre-Commit Checks

Run the repository's unified check script (the same entry point used by CI):

```bash
./scripts/check.sh
```

If you maintain a local `~/.config/babbage/routing.md`, make sure commits, PR bodies, and comments never expose
local machine paths, secrets, private instance IDs, or private gateway prefixes:

```bash
python3 babbage/scripts/check-outbound.py --diff origin/main HEAD
```

## Issues & Pull Requests

- Keep each PR focused on one clear fix or independently verifiable improvement.
- Feel free to open an Issue for workflow friction, doc gaps, or script edge cases.
