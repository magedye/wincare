# APNI Foundation — Task Checklist

- [ ] 1. Provider feasibility and bounded observation contract
  - Acceptance: Native and optional providers are explicitly classified; live byte availability remains unavailable unless demonstrated.
  - Verify: Windows PowerShell 5.1 probe and executed module tests.
- [ ] 2. Deterministic accounting and synthetic fixtures
  - Acceptance: Direction, ranking, PID reuse, port reuse, unattributed, scope, and TCP invariants pass.
  - Verify: `Test-ApniAccounting.ps1`.
- [ ] 3. Catalog and automation integration
  - Acceptance: APNI is a read-only registered feature through the existing route/dispatcher.
  - Verify: catalog validation and automation invocation.
- [ ] 4. Desktop presentation
  - Acceptance: Existing family renders provider state, observation gaps, and no false zero/complete rankings.
  - Verify: real WPF test under PS 5.1 STA.
- [ ] 5. Qualification and preservation
  - Acceptance: Tests, screenshots, provider evidence, commit/package provenance, and existing-feature preservation are documented.
  - Verify: targeted suite and local candidate build.
