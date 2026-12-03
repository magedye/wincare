# WinCare 4.2.0-rc.4 qualification record

The owner accepted the candidate within its host-specific operational boundaries. The qualified package source is `4c9b78cea5e3d379f50625ca4a1b2ac9b2d6b0ae`. The repository release tag also includes the documentation closeout. The release retains the exact verified ZIPs and their original `LocalCandidate` build metadata. Both contain the independently executable LSDR `0.2.0-rc.7` from `adfa5c0f7b7440511748f79eca62dc98f19c9765`.

| Package | ZIP SHA-256 | Embedded WinCare manifest SHA-256 |
| --- | --- | --- |
| Standard | `CD89BB232773EE1BC06049E936D16CBC0FBACD05B5F0755A9518781CD311E112` | `57DF25864353506F048DC42BC2344B2E788668213C03FBD3FAA207AE78B17FCB` |
| Signed | `69CA36D7223F6F3B3958987C73F24C48989725FA42697B908A7327F9B0F00173` | `0AB3211FDFAAB44212DB97284D4D839950C0E32F4AAB8278C08E8AE4D67A4151` |

## Operational evidence

Qualification used Windows 11 Professional 25H2 build `26200.9711` and Windows PowerShell `5.1.26100.9711`. Standard ran under the host's effective RemoteSigned policy. The extracted Signed package ran with effective AllSigned scoped to the qualification process and existing publisher trust. These results apply to the tested environment. Earlier investigation and management results remain applicable within the documented scope. See the [investigation coverage matrix](../Unified-UI-Coverage.md) and [management coverage and recovery guide](../Management-Coverage.md).

- **Services.** Nineteen desktop checks with disposable Local Service fixtures covered start, stop, restart, all three supported startup modes, startup-mode recovery, protected and dependent target rejection, and fixture cleanup. A standard-user desktop returned `Elevation required` without granting a plan. Elevated execution used a separately opened WinCare session.
- **AppX.** The actual desktop removed a current-user disposable development registration. The original manifest was used outside WinCare to re-register it, then WinCare rediscovered it. The fixture was removed after testing. Store and enterprise scenarios and application-data recovery were outside this qualification.
- **Generated cache.** The same source and Signed runs each recorded 16 desktop checks across AppX and TypeScript. The desktop quarantined and restored a compiler-generated artifact and verified permanent removal from custody. A compiler regenerated it and source and configuration hashes matched. The 12,288 bytes recorded are the file's NTFS allocation before removal. Quarantine retains the file.
- **Customization and DNS.** Fifteen Standard package desktop checks included the individually authorized hidden-file and taskbar changes and recovery, with exact prior values verified. The pinned LSDR action completed one owner-approved workstation DNS cache flush. The DNS Client was running afterward and the audit chain verified.

## Retained evidence fingerprints

The detailed test records, prior qualification receipts and recovery logs are kept with the original qualification evidence. The following SHA-256 fingerprints identify the release evidence without including local paths, raw system records or user identifiers in the public release.

| Record | SHA-256 |
| --- | --- |
| RC4 qualification record | `475FB99B1A854DDFB21207F21E5E0EC5718E243E2A3C185BD77C7BF41526BE7A` |
| RC4 package integrity record | `35C9395F12F90B9C36D27600FE08D6BDBB4051376E83ABCD5CDE359AC41DAD1C` |
| RC4 elevated service desktop checks | `6C1831BA51639986BB0CC500E872CCBA7F4388A3D317CA7BEACB72F7C5A83809` |
| RC4 service fixture result and cleanup | `38C0CF2E8894291245D07AED5959C96011F4C73FF40C737BBB400F81DAAD5EC5` |
| RC4 standard-user service gate | `6983EF4435DB436BA9949914AAE0D3CF61F6AE11EC65E490AF1F4E90D171EDF7` |
| RC4 AppX and TypeScript source checks | `7A06A027A41128363351A949F7FE9E436A2A9C80407A047FF0059C3D0A78620A` |
| RC4 AppX and TypeScript Signed desktop checks | `9CA67573DAE59E112C84D3DB09255D6B2512B3403C5938A07ABB54CEFED0C6F5` |
| RC4 individually approved Standard desktop checks | `1E35FC05CEB37811664651733B14BB69B936331E7DC08772BE82A8368A8B1403` |
| RC3 qualification record | `D2352BBAA1503794D4D36C8AA91784912CA4F6E3E532C0BBFAD07380A573885C` |
