# WinCare v2 Changelog

## [2.0.0-rc.2] — Unification Release Candidate

Consolidates WinCare 4.x and LSDR 0.x into a single authoritative repository (WinCare v2).

### Migration summary
- WinCare desktop, configuration, tests, tools, and docs preserved under `Desktop/`, `Configuration/`, `Tests/`, `Tools/`, and `Docs/`
- LSDR engine integrated as internal module under `Engine/LSDR/`
- Win11Debloat upstream reference preserved under `Legacy/Win11Debloat/`
- Single product version: `2.0.0`
- Single root `AGENTS.md` and `README.md`
- Unified build, test, and CI pipeline

### Version history preserved
- WinCare 4.2.0-rc.4 (previous published)
- WinCare 4.3.0-rc.1 (latest local candidate)
- LSDR 0.2.0-rc.7 (previous published)
- LSDR 0.3.0-rc.2 (latest local engine candidate)

All previous version identifiers remain in original Git history, tags, and release artifacts.
