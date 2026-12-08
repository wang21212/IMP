# IMP repository

- IMP 为完整协议版（2026-12-08 双机收敛决策：两台机器向完整协议方向对齐，不做 A/B 实验）：`core/` 含 `global-rules.md`（Step 0-4 入口协议）+ 8 个 imp-* skill + `imp-experience.md` 软经验闭环。2026-12-03 曾短暂精简为 v2（退役编排 skill），其执行契约/证据条款已吸收进 Step 2，精简实验结束，勿再单独退役 skill。
- Improve the cross-project protocol from observed execution evidence; do not encode a single project's business policy in IMP core.
- `core/` owns protocol text. `agents/` contains thin deployment adapters. There is no build script or generated artifact tree; `install.ps1` is the installer entrypoint. Adapters loop `Get-CoreSkills` (8 skills + experience); deployments contain the global-rules entry plus all skills.
- Preserve non-IMP global configuration. Existing generic `Upsert-IMPContent` replaces content after its marker; do not use it on mixed-content files without confirming the exact replacement boundary. Global synchronization requires an explicitly approved scope, ownership checks, backups and content verification.
- Keep runtime state under `.imp/`; existing Git rules exclude it. Installation backups go under `.devin/backups/`, also excluded.
- 编辑 PowerShell 脚本注意：`?
` 等正则转义必须保持为转义序列形态，禁止写入字面换行/吞反斜杠（v2 曾因此损坏 Parse-CoreFile 与 Expand-Path）。改动后必须跑测试套件验证。
- Run local PowerShell 7 checks without new dependencies or network/LLM calls:

```powershell
pwsh -NoProfile -File scripts/test-protocol.ps1 -Phase All
pwsh -NoProfile -File scripts/test-adapters.ps1
pwsh -NoProfile -File scripts/test-sync-installed.ps1
```

- Protocol tests check text contracts only. Adapter and synchronization tests use isolated temporary directories. None proves that an agent in a future session will follow the protocol.
- Track each approved improvement through source verification, installed content verification and later real-execution observations in the existing intent/milestone state. No observations means effectiveness remains unknown, not successful.
