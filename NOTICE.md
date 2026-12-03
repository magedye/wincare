# WinCare distribution notices

WinCare is independently developed in magedye/wincare from an MIT-licensed Raphire/Win11Debloat base (upstream commit 74648cbe269039fa098b31d6b1388f8c321be689). The project preserves the original copyright and MIT permission notice in LICENSE and applies MIT to owner-controlled WinCare contributions.

The independently versioned LSDR engine is supplied as a pinned distribution from magedye/system-diag-lsdr. See Engine/LSDR/LICENSE and Engine/LSDR/NOTICE.md for its MIT license, package scope and provenance. The supported desktop uses built-in Windows PowerShell and WPF. The release archive excludes private working files, credential vault data, unresolved reference archives and legacy state-changing launchers.

The WinCare and LSDR PowerShell files use a self-issued code-signing certificate with thumbprint 64151D531E7D16326C56788BA665C7B413563AC4. Verify the published SHA-256 checksum and the publisher identity independently. Authenticode verification and unattended AllSigned execution require a Windows environment where the signing certificate chain and publisher are already trusted under local policy. If the signature is not trusted, consult the administrator responsible for the policy before running the package.
