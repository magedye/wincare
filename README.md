# WinCare 4.1 release candidate

WinCare provides an English Windows PowerShell 5.1 desktop and JSON CLI backed by the pinned, independently executable LSDR 0.2.0-rc.5. WinCare is independently developed from the MIT-licensed Win11Debloat base. The combined distribution preserves the WinCare, Raphire and LSDR notices. See [LICENSE](LICENSE), [NOTICE.md](NOTICE.md) and [release notes](RELEASE-NOTES.md). The signed release ZIP requires the existing trust prerequisites described in NOTICE.md.

Open WinCare with Run.bat. Choose a section and select Collect. Navigation uses the last observation when available without starting a scan. Refresh collects new evidence. Review coverage and observation time before drawing conclusions. Select a row to inspect its evidence. Projects and workspace inventory take local folder paths. SRUM accepts a local parsed CSV. Report exports require an explicit local output folder. Snapshot comparison requires two existing JSON reports, no larger than 16 MiB each, with comparable host and scope. Large reports may take several minutes. Reports may contain sensitive machine metadata.

Examples from Windows PowerShell 5.1:

    .\WinCare.ps1 -ListFeatures
    .\WinCare.ps1 -Feature readiness
    .\WinCare.ps1 -Feature workspace -InputValue 'D:\My Project'
    .\WinCare.ps1 -Feature srum -InputValue 'D:\Cases\Usage.csv'

The bundled engine remains usable through Engine\LSDR\lsdr.ps1 and Engine\LSDR\Inspect-Windows.ps1. See its Inspector documentation for supported modes and evidence limits.

The management catalog is informational. This candidate does not apply customizations, remove applications, delete cleanup candidates, or access the credential vault. Windows Update cache remediation and standalone rollback remain restricted. Offline SRUM totals describe only the supplied data. No live per-process network-byte measurement, live SRUM acquisition or third-party collector is included.

Build from the clean candidate commit with Tools\Build-WinCareCandidate.ps1 using the exact signed RC5 ZIP and a fresh local output directory. The build verifies the engine, signs the WinCare scripts with the existing reviewed signer, and emits a file manifest and ZIP digest. Verify the extracted package under effective AllSigned using the two scripts in Tests. Earlier local customizations and separate legacy workflows remain in their original source custody. The integrated package includes only the allowed runtime and qualification files.
