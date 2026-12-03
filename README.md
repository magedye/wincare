# WinCare 4.1 release candidate

WinCare provides an English Windows PowerShell 5.1 desktop and JSON CLI backed by the pinned, independently executable LSDR 0.2.0-rc.6. WinCare is independently developed from the MIT-licensed Win11Debloat base. The combined distribution preserves the WinCare, Raphire and LSDR notices. See [LICENSE](LICENSE), [NOTICE.md](NOTICE.md) and [release notes](RELEASE-NOTES.md). Choose the Standard ZIP for environments whose policies allow unsigned scripts. Choose the optional Signed ZIP for managed AllSigned environments with an approved, trusted publisher. RemoteSigned may block unsigned files with the Internet Zone marker. See NOTICE.md for both profiles.

Open WinCare with Run.bat. Choose a section and select Collect. Navigation uses the last observation when available without starting a scan. Refresh collects new evidence. Review coverage and observation time before drawing conclusions. Select a row to inspect its evidence. Projects and workspace inventory take local folder paths. SRUM accepts a local parsed CSV. Report exports require an explicit local output folder. Snapshot comparison requires two existing JSON reports, no larger than 16 MiB each, with comparable host and scope. Large reports may take several minutes. Reports may contain sensitive machine metadata.

Examples from Windows PowerShell 5.1:

    .\WinCare.ps1 -ListFeatures
    .\WinCare.ps1 -Feature readiness
    .\WinCare.ps1 -Feature workspace -InputValue 'D:\My Project'
    .\WinCare.ps1 -Feature srum -InputValue 'D:\Cases\Usage.csv'

The bundled engine remains usable through Engine\LSDR\lsdr.ps1 and Engine\LSDR\Inspect-Windows.ps1. See its Inspector documentation for supported modes and evidence limits.

The management catalog is informational. This candidate does not apply customizations, remove applications, delete cleanup candidates, or access the credential vault. Windows Update cache remediation and standalone rollback remain restricted. Offline SRUM totals describe only the supplied data. No live per-process network-byte measurement, live SRUM acquisition or third-party collector is included.

Build from a clean revision with Tools\Build-WinCareCandidate.ps1 using the exact LSDR RC6 Standard ZIP and a fresh output directory. Use -Profile Signed with its matching Signed LSDR ZIP and approved existing signer for the optional signed build. Both emit an integrity manifest and a ZIP digest. Use the Tests scripts with the matching profile. Verify Signed under effective AllSigned. Earlier local customizations and separate legacy workflows remain in their original source custody. The integrated package includes only the allowed runtime and qualification files.
