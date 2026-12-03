# WinCare 4.1.0-rc.3 release notes

RC3 makes the Standard profile the default and retains the optional Signed profile. Both profiles pin and verify their matching LSDR 0.2.0-rc.6 package. The signed profile enforces Authenticode and does not fall back to the standard engine. The host Windows PowerShell policy controls whether scripts can run.

The shell and LSDR continue to support read-only investigation. The management catalog is informational. Partial evidence coverage, partial PowerShell 7 AllSigned support in Inspector, unavailable live per-process network byte totals and the existing remediation restrictions remain.
