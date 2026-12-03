# IMP repository

- IMP 自 2026-11 起为精简版：`core/` 保留 `global-rules.md`（断点恢复 + 执行契约 + 证据门槛 + 结构性变更禁令）和可选的 `imp-experience.md` 软经验闭环。原 7 个 imp-* 编排 skill、imp-trace-spec、集中式 trace/reflect 机器已退役，归档在 `.imp/archive/protocol-v1/`，git 历史中可查。
- Improve the cross-project protocol from observed execution evidence; do not encode a single project's business policy in IMP core.
- `core/` owns protocol text. `agents/` contains thin deployment adapters. There is no build script or generated artifact tree; `install.ps1` is the existing installer entrypoint. Adapters loop `Get-CoreSkills`, which currently returns only `imp-experience`; deployments contain the global-rules entry plus that optional skill.
- Preserve non-IMP global configuration. Existing generic `Upsert-IMPContent` replaces content after its marker; do not use it on mixed-content files without confirming the exact replacement boundary. Global synchronization requires an explicitly approved scope, ownership checks, backups and content verification.
- Keep runtime state under `.imp/`; existing Git rules exclude it. Installation backups go under `.devin/backups/`, also excluded.
- Run local PowerShell 7 checks without new dependencies or network/LLM calls:

```powershell
pwsh -NoProfile -File scripts/test-protocol.ps1 -Phase All
pwsh -NoProfile -File scripts/test-adapters.ps1
pwsh -NoProfile -File scripts/test-sync-installed.ps1
```

- Protocol tests check text contracts only. Adapter and synchronization tests use isolated temporary directories. None proves that an agent in a future session will follow the protocol.
- Track each approved improvement through source verification, installed content verification and later real-execution observations in the existing intent/milestone state. No observations means effectiveness remains unknown, not successful.
