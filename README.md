# WinCare 4.2.0-rc.4

WinCare provides an English Windows PowerShell 5.1 desktop and JSON CLI backed by the pinned, independently executable LSDR 0.2.0-rc.7. WinCare is independently developed from the MIT-licensed Win11Debloat base. The combined distribution preserves the WinCare, Raphire and LSDR notices. See [LICENSE](LICENSE), [NOTICE.md](NOTICE.md) and [release notes](RELEASE-NOTES.md). Choose the Standard ZIP for environments whose policies allow unsigned scripts. Choose the optional Signed ZIP for managed AllSigned environments with an approved, trusted publisher. RemoteSigned may block unsigned files with the Internet Zone marker. See NOTICE.md for both profiles.

Download the Standard ZIP and `SHA256SUMS.txt` from the [4.2.0-rc.4 release](https://github.com/magedye/wincare/releases/tag/v4.2.0-rc.4). Compare `Get-FileHash -LiteralPath .\WinCare-4.2.0-rc.4-Standard.zip -Algorithm SHA256` with the listed hash. Extract the whole ZIP to a local folder and double-click `Run.bat` as a standard user. Managed hosts requiring AllSigned need the matching Signed ZIP and an already trusted publisher. The launcher follows the effective Windows PowerShell policy.

In WinCare, choose a section and select Collect. Use Health diagnostics for a profile and Diagnostic catalog to select a Custom module or symptom. Diagnostic run history opens stored evidence and can set up a named baseline or comparison. Navigation retains recent observations. Refresh collects new evidence.

Choose a result kind or enter a text filter, then select a row to inspect its evidence and coverage. Where applicable, add the inputs for the current view with Browse. SRUM accepts a local parsed CSV. Use **Export displayed evidence** and choose an existing local folder to save the current response. Inspector reports are HTML/JSON/CSV, diagnostic reports are HTML/JSON/Text, and native lists export JSON. Compare snapshots accepts two comparable Inspector JSON reports up to 16 MiB each. Reports may contain sensitive machine metadata. See the [desktop coverage matrix](Docs/Unified-UI-Coverage.md).

Examples from Windows PowerShell 5.1:

    .\WinCare.ps1 -ListFeatures
    .\WinCare.ps1 -Feature readiness
    .\WinCare.ps1 -Feature workspace -InputValue 'D:\My Project'
    .\WinCare.ps1 -Feature srum -InputValue 'D:\Cases\Usage.csv'

The bundled engine remains usable through Engine\LSDR\lsdr.ps1 and Engine\LSDR\Inspect-Windows.ps1. See its Inspector documentation for supported modes and evidence limits.

Use **Processes and startup** to close an eligible current-user graphical application or approve its forced termination. **Startup entries** and **Scheduled tasks** support eligible current-user changes and recovery. **Installed applications** can remove eligible unmanaged current-user MSI products and standalone AppX registrations. Reinstall from the original trusted source outside WinCare. AppX application-data recovery is outside the qualified scope. **Windows customization** supports reversible file extension visibility, hidden file visibility and taskbar alignment.

Use **Cleanup review** for validated pytest, CPython and TypeScript cache files. Quarantine retains the exact file for recovery. **Temporary files** supports removal of one eligible aged current-user `.tmp` file through LSDR. **Maintenance** supports an explicitly approved host DNS cache flush. To start, stop, restart or change startup mode for an eligible standalone Local Service registration, right-click `Run.bat` and choose **Run as administrator**. **Action history and recovery** shows results and the available recovery actions. Qualification covers the tested Windows 11 host and documented target classes. See the [management coverage and recovery guide](Docs/Management-Coverage.md) and [qualification record](Docs/Qualification/WinCare-4.2.0-rc.4.md).

Build from a clean revision with Tools\Build-WinCareCandidate.ps1 using the exact LSDR RC7 Standard ZIP and a fresh output directory. Set -LocalCandidate for a local build. Standard payload order and package timestamps are normalized to the source commit for reproducibility on the same toolchain. The external receipt records the actual packaging time. Use -Profile Signed with its matching Signed LSDR ZIP and approved existing signer for the optional signed build. The signatures depend on the signer and signing run. Both emit an integrity manifest and a ZIP digest. Verify Signed under effective AllSigned. Run Tests\Test-WinCareManagementDesktop.ps1 in STA with an empty, dedicated fixture folder. Pass a disposable compiled CPython `test_fixture.py` fixture with `-BytecodeFixture` to exercise permanent custody removal on fixed NTFS, and use `-IncludeProcessFixture` to exercise closure of the test's own GUI application.
