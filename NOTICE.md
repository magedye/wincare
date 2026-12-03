# WinCare distribution notices

WinCare is independently developed in magedye/wincare from the MIT-licensed Raphire/Win11Debloat base. LICENSE preserves the upstream copyright and permission notices and covers owner-controlled WinCare contributions. The pinned LSDR engine is independently distributed by magedye/system-diag-lsdr. See Engine/LSDR/LICENSE and Engine/LSDR/NOTICE.md. The release uses native Windows PowerShell and WPF and excludes private working files, credential data, reference archives and unsupported upstream launchers.

- **Standard ZIP:** unsigned scripts verified by SHA-256 and the package manifests. No project signing certificate is required. RemoteSigned permits local unsigned scripts but may block scripts with an Internet Zone marker.
- **Signed ZIP:** Authenticode is enforced for the bundled engine. On hosts requiring AllSigned, use an already trusted chain and publisher. The optional project signature uses the self-issued certificate with thumbprint 64151D531E7D16326C56788BA665C7B413563AC4. Verify publisher identity independently and consult your administrator if the signer is not trusted.

Verify the downloaded archive SHA-256 before extraction. Launchers do not set policy, install certificates or remove downloaded-file markers. See [Windows PowerShell execution policies](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_execution_policies?view=powershell-5.1).
