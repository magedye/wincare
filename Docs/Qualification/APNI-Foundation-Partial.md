# APNI Foundation Qualification — 2026-12-07

## Overall Status
**PARTIAL** — useful deterministic accounting and bounded observation components were implemented and verified, but essential live process-level byte measurement remains unverified.

## Repository State
- Baseline: `f11240cdb9c66b547fa1cd26ac7974270878dc4a`
- Branch: `feat/apni-foundation`
- Current session runtime: Windows PowerShell 5.1 Desktop confirmed.
- Existing unrelated `.gitignore` modification and `my-inbox/` files were preserved.

## Provider Gate
- Kernel-Network ETW provider exists.
- Current session is standard user, not Administrator.
- Live process-byte measurement: **UNAVAILABLE / RESTRICTED**.
- TShark and Dumpcap commands: not found.
- Npcap driver present, but capture executable/Python/Npcap library integration not verified and no tool was installed.
- `Get-NetTCPConnection` / `Get-NetUDPEndpoint`: ownership and discovery only; not byte-measurement providers.

## Executed Evidence
- APNI accounting synthetic fixture: PASS under Windows PowerShell 5.1.
- Feature catalog: valid, 44 features, 7 families, under Windows PowerShell 5.1.
- Bounded observation: executed for 1 second; provider status `Unavailable`, restriction reason `ElevationRequired`, ownership snapshots collected, no fabricated rankings.

## Implemented Components
- `Engine/LSDR/Core/ApniAccounting.psm1`
- `Engine/LSDR/Core/ApniObservation.psm1`
- `Engine/LSDR/Tests/Inspector/Test-ApniAccounting.ps1`
- `Desktop/Features.psd1` APNI feature and route
- LSDR `Apni` Inspector view

## Acceptance Matrix
- M01 actual directional bytes: **NOT VERIFIED**
- M02 process attribution: **PARTIAL** — socket snapshot ownership supported; live byte ownership unverified
- M03 measured rankings: **NOT VERIFIED**
- M04 units/layers: **PASS**
- M05 reconciliation: **PASS** synthetic
- M06 unattributed: **PASS** synthetic
- M07 provider limits: **PASS**
- T01–T05: **PARTIAL** — accounting and bounded orchestration pass; live collector unavailable
- I01 catalog: **PASS**
- I02 family/evidence reuse: **PASS**
- I03–I06: **PARTIAL/NOT VERIFIED** until desktop automation runtime and persistence qualification complete
- S01 read-only: **PASS**
- S02 no unauthorized privilege/dependency: **PASS**
- Q01 actual evidence: **PASS** for verified slices, but not essential live measurement
