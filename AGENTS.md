# WinCare engineering instructions

WinCare is the graphical and automation shell. LSDR is separately versioned and loaded from the fixed engine package pinned for each distribution profile. Preserve exact SHA-256 package and file validation, safe local paths, result contracts, and the engine's trusted module registry. Keep the released application read-only and preserve remediation and credential boundaries. The upstream Win11Debloat source is outside the supported WinCare launch and distribution paths.

Standard is the default development and public build profile. It uses unsigned scripts and requires no project certificate. Signed is an explicit build profile for managed environments and enforces hash, Authenticode, and publisher checks. Release artifacts bind the corresponding engine profile independently. Do not fall back from Signed to Standard when verification fails.

Run on Windows PowerShell 5.1 and preserve the host execution policy and downloaded-file markers. Application launchers must not force or bypass policy, install certificates, modify trust stores, or remove downloaded-file markers. Qualify Standard under an existing policy that permits execution and qualify Signed under effective AllSigned with existing trust. Keep the user-facing runtime and reports in English.
