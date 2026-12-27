# Security Policy

## Supported Versions

Only the latest release candidate / release and the `main` branch of `magedye/wincare` are supported. Please verify that the issue reproduces on the latest release before reporting it.

## Security Model

- WinCare defaults to read-only local investigation on Windows PowerShell 5.1.
- Every state-changing management action requires an explicit preview, target validation, bounded expiry, and user confirmation or approval phrase.
- Launchers inherit the host Windows PowerShell execution policy and never bypass execution policy, install certificates, modify trust stores, or remove downloaded-file markers automatically.
- Mandatory secret redaction in reports, persistence, and error outputs cannot be disabled through user settings.

### Package Integrity vs Publisher Authenticity

- SHA-256 manifests and fail-closed hash verification establish **content integrity**: the extracted files match the pinned package manifest. They do not, by themselves, establish publisher authenticity, because an actor able to replace both the package and its manifest can produce a self-consistent replacement.
- Publisher authenticity requires the optional **Signed** distribution profile, which enforces Authenticode signatures and requires an existing trusted code-signing certificate and host trust configuration. The Standard profile is unsigned.
- Do not treat a verified Standard-package digest as proof of who built or authorized the package.

## Reporting a Vulnerability

If you discover a security vulnerability, please report it privately through GitHub. **Do not open a public issue.**

1. Go to the repository's [Security tab](https://github.com/magedye/wincare/security).
2. Select **Report a vulnerability**.
3. Describe the affected WinCare and pinned LSDR versions, reproduction steps, and security impact.

## What Is Not a Vulnerability

- **Antivirus false positives** on unsigned Standard scripts: report as regular issues.
- **Host execution policy enforcement** blocking unsigned scripts under `AllSigned` or `RemoteSigned` with Mark-of-the-Web: expected security behavior. Use the Signed distribution profile with an approved trusted publisher where `AllSigned` is enforced.
