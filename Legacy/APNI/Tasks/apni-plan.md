# APNI Foundation — Active Implementation Plan

## Dependency Graph
1. Measurement provider feasibility and truthful capability contract
2. Deterministic accounting module and synthetic tests
3. Observation/ownership snapshot contract
4. Catalog route and automation integration
5. Desktop/workflow integration
6. Qualification, evidence, and package verification

## Architecture Decisions
- Reuse LSDR as the execution authority; no independent APNI engine.
- Reuse `InvestigationExplorer` and existing network/evidence contracts.
- Keep the existing untracked `ApniAccounting.psm1` as an implementation candidate until reviewed and imported.
- Do not enable live rankings unless a provider demonstrates process-level bytes.
- Preserve offline SRUM capability as separate historical evidence.

## Tasks
- [ ] Task 1: Add provider-feasibility and live observation module.
- [ ] Task 2: Add synthetic APNI accounting tests and correct defects.
- [ ] Task 3: Register APNI route/feature and automation response.
- [ ] Task 4: Add desktop data projection and appropriate WPF evidence rendering.
- [ ] Task 5: Add qualification record and package evidence.

## Checkpoints
- Foundation: capability contract and accounting tests pass.
- Core: automation returns truthful unavailable/partial live evidence.
- UI: the real desktop surfaces provider state and no fabricated rankings.
- Complete: only when process-byte measurement is demonstrated or explicitly PARTIAL/BLOCKED.

## Risks
- ETW provider permissions or capture loss.
- Native API stack mutation or unsupported P/Invoke constraints.
- PID/port reuse ambiguity.
- Interface/adapter double counting.
