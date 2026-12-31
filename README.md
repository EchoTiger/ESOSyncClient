# Fissal Relay (RedfurSync)

Fissal Relay (`RedfurSync.exe`) is the Windows desktop courier and companion for
the **FissalRelay** Elder Scrolls Online AddOn. Built on `.NET 10`, it monitors
ESO SavedVariables and client launch signals, performs incremental delta syncing
of guild sales and kiosk telemetry, pulls live Raffle and War-Room Bid Plan
manifests, hosts the embedded Fissal Assistant harness, and manages
cryptographically verified updates.

This directory (`RedfurBot/relay`) is a nested Git repository
(`EchoTiger/ESOSyncClient`). Relay releases and parent `RedfurBot` releases are
coordinated explicitly via submodule pointer updates.

## Architecture (v2.5.0)

The solution (`ESOSyncClient.sln`) is organized into four projects:

| Project | Target | Runs on Linux? | Responsibilities |
| --- | --- | --- | --- |
| `RedfurSync.Core` | `net10.0` | Yes | WinForms-free domain core: `AppConfig` (DPAPI + atomic save), `VisualFxConfig` (fidelity + OS reduced motion), `FileWatcherService` (snapshot spool, overflow isolation, incremental delta sync), `UploadService` (Zero-Trust `/api/relay/v1/*`, structured outcomes, path-scrubbed telemetry), `LuaStreamingLexer` / `FissalRelayScanner` / `KioskReconScanner`, `AddonInstallerService` (22-file AddOn + fail-closed Ed25519), `UpdateTrustVerifier`, `UpdateInstaller`, `FissalHarnessService`, `ProgressStream` |
| `ESOSyncClient` | `net10.0-windows` | Build only | WinForms tray shell (`TrayApp`), decomposed `RelayMainWindow` (with native inline Compact Mode), `FissalTheme` (pooled `HFONT` cache + palette tokens + DPI scaling), `RelayAssistantForm`, `DisplayNameForm`, `FissalAlert`, `FissalBox`, `GoodbyeForm`, `Program` |
| `RedfurSync.Tests` | `net10.0` | Yes | Cross-platform xUnit test suite covering Core, parsers, crypto trust, harness rollback, and AddOn ASCII/texture/22-file parity gates |
| `tools/SignManifest` | `net10.0` | Yes | Ed25519 release signer emitting `update-manifest.json`, `update-manifest.sig`, and raw 64-byte `.sig` sidecars for AddOn & dependency archives |

**Cross-platform Core invariant**: `RedfurSync.Core` must never reference
`System.Windows.Forms` or `System.Drawing`. CI enforces this with a grep gate so
the full xUnit suite executes on Linux runners.

## Security & Trust Model

- **Zero-Trust Relay Auth**:
  - Paired devices authenticate via per-device Bearer tokens (`rfr_*`) obtained
    through Discord 6-digit pairing (`POST /api/relay/v1/pair`) and stored via
    Windows DPAPI (`ProtectedData`).
  - Anonymous tokens (`rfr_anon_*`) are restricted to upload-only endpoints and
    rejected (`403`) on read/assistant/manifest routes.
  - Legacy `/upload` and shared `UPLOAD_API_KEY` owner impersonation are sunset
    (`410 Gone`). All client uploads target `/api/relay/v1/files`,
    `/api/relay/v1/sales/ingest`, and `/api/relay/v1/kiosks/ingest`.
  - Local `DisplayName` edits (including `<fissal-action>` harness changes)
    propagate to `PATCH /api/relay/v1/devices/:id`.
- **Fail-Closed Ed25519 Updates & AddOn Hotfixes**:
  - Canonical update origin: `https://redfur.ech-o.net`.
  - `RedfurSync.exe` updates use detached 64-byte Ed25519 signatures
    (`update-manifest.sig`), verify-then-parse JSON, monotonic anti-downgrade
    sequence numbers, clock-skew-tolerant expiry, strict host/redirect
    allowlists, key rotation/revocation (`ExtraTrustedKeysB64`, `RevokedKeyIds`),
    and a `HEALTHY` startup sentinel handshake with automatic `.prev`/`.old`
    rollback.
  - Remote AddOn hotfix zips (`FissalRelay-v*.zip`) and bundled dependency
    archives (`LibHistoire`, `LibAddonMenu-2.0`) require valid Ed25519
    signatures and SHA-256 verification before staging/extraction. Dynamic
    manifests (`FissalRelay_RaffleData.lua`, `FissalRelay_BidPlan.lua`) require
    authenticated HTTPS + mandatory SHA-256 verification (plus optional Ed25519).
  - Note: Ed25519 verification authenticates artifacts to the Relay's pinned
    release keys; Windows Authenticode code-signing is not configured in GitHub
    Actions, so do not describe binaries as Windows publisher-signed.
- **Privacy & Failure Hygiene**:
  - `UploadService.ScrubLocalPaths` strips Windows drive paths, UNC paths, Unix
    home paths, and usernames before reporting `sync_failed` telemetry.
  - `AppConfig` retries transient `IOException` locks on load without wiping
    existing `config.json`, treats only `JsonException` as corruption
    (`.corrupted.bak`), and checks every `Save()` return value with rollback on
    failure.

## Bundled ESO AddOn (`AddOn/FissalRelay/`)

All **22** AddOn files (`18` `.lua` modules including `FissalRelay_Util.lua` and
`FissalRelay_AutoWelcome.lua`, `2` manifests `FissalRelay.txt` /
`FissalRelay.addon`, and `2` XML files `FissalRelay_Templates.xml` /
`Bindings.xml`) are embedded directly into `RedfurSync.Core` as
`<EmbeddedResource>` entries. Both CI and `AddonAsciiHygieneTests` enforce:

1. Lua 5.1 syntax (`luac5.1 -p`) across all 18 `.lua` files.
2. Exact 22-file parity across disk, `RedfurSync.Core.csproj`,
   `AddonInstallerService.AddonFiles`, `FissalRelay.txt`, and
   `FissalRelay.addon`.
3. Pure-ASCII Lua UI string literals, zero bare `word|<letter>` pipe tokens,
   verified ESO `.dds` texture paths, and `TEXT_WRAP_MODE_ELLIPSIS` +
   `SetMaxLineCount` pairing.

## Desktop UI Polish

- `UploadProgressForm` has been retired and consolidated into
  `RelayMainWindow.CompactMode.cs` (native focusable inline Compact Mode with
  `Ctrl+M` / `Esc`, theme awareness, and automatic reflow).
- `RelayMainWindow` is decomposed into focused partial files (`RelayMainWindow.cs`,
  `RelayMainWindow.CompactMode.cs`, `RelayMainWindow.SyncTab.cs`,
  `RelayMainWindow.AddonSetupTabs.cs`, `RelayMainWindow.ThemeDiagTabs.cs`).
- `FissalTheme` pools `HFONT` handles centrally across DPI/scale/theme switches,
  applies palette tokens consistently across all forms, honors Windows Reduced
  Motion (`!SystemInformation.UIEffectsEnabled` via `VisualFxConfig`), and
  clamps `AppScale` uniformly to `[0.75, 1.75]`.

## Building & Testing

```pwsh
# Build all 4 projects with warnings treated as errors
dotnet build ESOSyncClient.sln -c Release -warnaserror

# Run the cross-platform xUnit test suite
dotnet test RedfurSync.Tests/RedfurSync.Tests.csproj -c Release --no-build
```

Do not run `dotnet test ESOSyncClient.sln` on Linux; `ESOSyncClient` targets
`net10.0-windows` (buildable cross-platform via `EnableWindowsTargeting`, but
WinForms runtime tests require Windows).
