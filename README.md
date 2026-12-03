# WinCare 4.1 release candidate

WinCare provides an English Windows PowerShell 5.1 desktop and JSON CLI backed by the pinned, independently executable LSDR 0.2.0-rc.7. WinCare is independently developed from the MIT-licensed Win11Debloat base. The combined distribution preserves the WinCare, Raphire and LSDR notices. See [LICENSE](LICENSE), [NOTICE.md](NOTICE.md) and [release notes](RELEASE-NOTES.md). Choose the Standard ZIP for environments whose policies allow unsigned scripts. Choose the optional Signed ZIP for managed AllSigned environments with an approved, trusted publisher. RemoteSigned may block unsigned files with the Internet Zone marker. See NOTICE.md for both profiles.

Open WinCare with Run.bat. Choose a section and select Collect. Use Health diagnostics for a profile and Diagnostic catalog to select a Custom module or symptom. Diagnostic run history opens stored evidence and can set up a named baseline or comparison. Navigation retains recent observations. Refresh collects new evidence.

Choose a result kind or enter a text filter, then select a row to inspect its evidence and coverage. Where applicable, add the inputs for the current view with Browse. SRUM accepts a local parsed CSV. Use **Export displayed evidence** and choose an existing local folder to save the current response. Inspector reports are HTML/JSON/CSV, diagnostic reports are HTML/JSON/Text, and native lists export JSON. Compare snapshots accepts two comparable Inspector JSON reports up to 16 MiB each. Reports may contain sensitive machine metadata. See the [desktop coverage matrix](Docs/Unified-UI-Coverage.md).

Examples from Windows PowerShell 5.1:

    .\WinCare.ps1 -ListFeatures
    .\WinCare.ps1 -Feature readiness
    .\WinCare.ps1 -Feature workspace -InputValue 'D:\My Project'
    .\WinCare.ps1 -Feature srum -InputValue 'D:\Cases\Usage.csv'

The bundled engine remains usable through Engine\LSDR\lsdr.ps1 and Engine\LSDR\Inspect-Windows.ps1. See its Inspector documentation for supported modes and evidence limits.

The management catalog is informational. This candidate does not apply customizations, remove applications, delete cleanup candidates, or access the credential vault. Windows Update cache remediation and standalone rollback remain restricted. Offline SRUM totals describe only the supplied data. No live per-process network-byte measurement, live SRUM acquisition or third-party collector is included.

Build from a clean revision with Tools\Build-WinCareCandidate.ps1 using the exact LSDR RC7 Standard ZIP and a fresh output directory. Set -LocalCandidate for a local build. Use -Profile Signed with its matching Signed LSDR ZIP and approved existing signer for the optional signed build. Both emit an integrity manifest and a ZIP digest. Use the Tests scripts with the matching profile. Verify Signed under effective AllSigned. The integrated package includes the supported runtime and qualification files.
