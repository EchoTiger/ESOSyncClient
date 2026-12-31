# Relay Manager To-Do (v2.5.0)

Operational checklist and invariant tracker for `RedfurBot/relay`
(`EchoTiger/ESOSyncClient`). Run Git commands inside `RedfurBot/relay` and keep
parent `RedfurBot` commits coordinated explicitly.

## Project Layout

| Project | Target | Runs on Linux? | Contains |
| --- | --- | --- | --- |
| `RedfurSync.Core` | `net10.0` | Yes | `AppConfig`, `VisualFxConfig`, `FileWatcherService`, `UploadService`, `UploadJob`, `ProgressStream`, `LuaStreamingLexer`, `FissalRelayScanner`, `KioskReconScanner`, `MasterMerchantSaleScanner`, `AddonInstallerService`, `UpdateTrustVerifier`, `UpdateInstaller`, `FissalHarnessService`, `RelayVersion`, `FidelityMode` |
| `ESOSyncClient` | `net10.0-windows` | Build only | WinForms UI (`RelayMainWindow*.cs`, `FissalTheme.cs`, `TrayApp.cs`, `RelayAssistantForm.cs`, `DisplayNameForm.cs`, `FissalAlert.cs`, `FissalBox.cs`, `GoodbyeForm.cs`, `Program.cs`) |
| `RedfurSync.Tests` | `net10.0` | Yes | xUnit tests referencing `RedfurSync.Core` only |
| `tools/SignManifest` | `net10.0` | Yes | Ed25519 manifest + AddOn/dependency zip signer |

**Core Invariant**: `RedfurSync.Core` must never reference
`System.Windows.Forms` or `System.Drawing`. Both `Directory.Build.props`
(`<TreatWarningsAsErrors>true</TreatWarningsAsErrors>`) and
`.github/workflows/release.yml` enforce zero-warning builds and the WinForms-free
Core grep gate.

## Completed Stabilization & v2.5.0 Gates

- [x] **Priority 1 - Test Protection & Core Seams**
  - Fake HTTP handlers, temp filesystem fixtures, snapshot-during-upload
    re-queue, queued cancellation without unobserved exceptions, update size/hash
    validation, `StartAsync` idempotency, and `UpdateInstaller` backup/rollback/
    post-`HEALTHY` crash cleanup are all covered in `RedfurSync.Tests`.
- [x] **Priority 2 - Async Shutdown & Lifecycle**
  - `FileWatcherService` implements `IAsyncDisposable` with tracked background
    tasks, `_lifetimeCts`, clean `UploadJob.Cts` disposal on terminal/remove/
    prune/shutdown, and awaited shutdown in `TrayApp` + safe `SafeInvokeOnUi`
    marshaling and `_wakeRegistration.Unregister(waitDone)`.
- [x] **Priority 3 - Job Collection Ownership**
  - Public mutable `ObservableCollection<UploadJob> Jobs` removed; service owns
    private `_jobs` and exposes immutable `GetJobsSnapshot()` snapshots.
  - `RemoveCompletedJobs()` raises `JobsChanged` outside `_jobLock` (deadlock
    regression tested) and marshals notifications via captured
    `SynchronizationContext`.
  - `MarkUpdateApplyFailed(job, error)` bumps `CurrentJobVersion`.
- [x] **Priority 4 - Cryptographic Updater & Fail-Closed Ed25519**
  - `UpdateTrustVerifier` enforces detached 64-byte Ed25519 signatures,
    verify-then-parse, monotonic sequence, expiry, host/redirect allowlists, and
    key rotation/revocation (`ExtraTrustedKeysB64`, `RevokedKeyIds`).
  - `AddonInstallerService` enforces fail-closed Ed25519 + SHA-256 on remote
    AddOn hotfix zips and bundled dependency zips (`LibHistoire`, `LAM2`), temp
    staging, async HTTP (no sync-over-async), and 5s TTL `FindEsoLiveDirectory`
    caching.
  - `SignManifest` emits `.sig` sidecars + `files[]` metadata for `--addon-zip`,
    `--dep-lam2`, and `--dep-libhistoire`; `release.yml` targets
    `https://redfur.ech-o.net/api/relay/v1/update-download` with `--rotate-add`
    and `--addon-zip`.
- [x] **Priority 5 - Watcher Overflow Isolation, Spool Hygiene & Single-Pass Scan**
  - Split `_svWatcherRecoveryPending` and `_logWatcherRecoveryPending` so
    concurrent SavedVariables and `Logs\client.log` overflows cannot drop each
    other.
  - Startup spool sweep applies a conservative >24h age policy.
  - `FissalRelayScanner.ScanSyncMetadata` combines kiosks, known guilds,
    post-flip vacancies, sale IDs, and non-sales digest into 1 streaming pass;
    0-sale + unchanged-staff + `kioskStepOk` short-circuits `/v1/files`.
  - `LuaStreamingLexer` fixed for 1-token lookahead on bare identifier arrays
    (`{ true, false, nil }`), `[=[...]=]` long strings, non-`0x` decimal numbers,
    invariant integer parsing, and `CancellationToken` threading.
  - `KioskObservation` and `PostFlipVacancyRecord` use explicit camelCase
    `[JsonPropertyName]` attributes; `postFlipVacancies` chunk in batches of 1000.
- [x] **Priority 6 - Configuration, Persistence & Privacy**
  - `AppConfig.LoadFromPathLocked` retries transient `IOException` 3x and never
    overwrites `config.json` on lock/permission errors (only `JsonException`
    triggers `.corrupted.bak` reset).
  - Unified `AppScale` clamping to `[0.75, 1.75]` across `AppConfig` and
    `FissalHarnessService`.
  - Every `AppConfig.Save()` call site checks the boolean return value with
    rollback/error reporting on failure.
  - `FissalHarnessService` moved into `RedfurSync.Core` with injected startup and
    `DisplayName` server-propagation delegates.
  - `UploadService` returns structured `UploadOutcome` (no retries on HTTP 4xx),
    validates JSON in `PingAsync`, sunsets legacy `/upload`, and redacts local
    paths/usernames via `ScrubLocalPaths` before sending `sync_failed` telemetry.
- [x] **Priority 7 - WinForms Consolidation & Polish (Code Complete; Windows Smoke-Test Pending)**
  - Retired `UploadProgressForm` (2,998L) and 4 unused font binaries; replaced
    with inline Compact Mode in decomposed `RelayMainWindow*.cs`.
  - Centralized `HFONT` pooling in `FissalTheme`, palette tokens across all
    dialogs/tabs, `"semantic"` label tags, `CreateHandle()` before `GetScale`,
    `WM_DPICHANGED` handling, focusable keyboard-operable controls with
    `AccessibleName`, `FissalAlert` vertical reflow, `VisualFxConfig` OS Reduced
    Motion support, and off-UI-thread addon status checks.
  - Removed `<AllowUnsafeBlocks>true</AllowUnsafeBlocks>`; added 22-file AddOn
    parity and Lua 5.1 syntax gates to `AddonAsciiHygieneTests` and `release.yml`.

## Remaining Release Gates (Wave 3 & Wave 4)

- [ ] **Windows Runtime Smoke-Test (Wave 3 - Requires Echo on Windows/ESO)**:
  - Launch staged `RedfurSync.exe` (`v2.5.0`), toggle Compact Mode from tray &
    main window (`Ctrl+M` / `Esc`), switch themes + drag `AppScale` (`75%` to
    `175%`), check GDI handle stability in Task Manager, run `"Sync Now"` and
    `"Ask Fissal"`, and verify clean tray Exit.
  - Verify live ESO `/reloadui` with mirrored 22-file `FissalRelay` AddOn.
- [ ] **Signed Production Deploy & Tag (Wave 4 - After Go-Ahead)**:
  - Sign `update-manifest.json`, `.sig`, `FissalRelay-v2.5.0.zip.sig`, and dep
    `.sig` artifacts via `/home/echo/.fissal/relay-signing.env`, deploy atomically
    to `RedfurBot/updates/`, commit/push/tag `v2.5.0`, reload `RedfurBot`, and
    verify live endpoints + GitHub Actions release run.
- [ ] **Windows Authenticode Code-Signing (Optional Future Track)**:
  - Not currently configured in GitHub Actions. Ed25519 protects in-app update
    and archive authenticity; Windows SmartScreen reputation still requires an
    Authenticode certificate if desired later.

## Verification Commands

```pwsh
dotnet build ESOSyncClient.sln -c Release -warnaserror --nologo
dotnet test RedfurSync.Tests/RedfurSync.Tests.csproj -c Release --no-build --nologo
git diff --check
```
