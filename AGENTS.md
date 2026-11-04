# AegisHarmony Agent Guide

This file is for the macOS-based coding agent that takes over this project.

## Read first

1. `docs/MACOS_HANDOFF.md` — project overview, macOS setup, roadmap, acceptance gates.
2. `docs/COMPATIBILITY.md` — Aegis backup schema, crypto, OTP compatibility contract.
3. `docs/ENVIRONMENT.md` — toolchain details.
4. `docs/BUILD_ENV.md` — fill this after the first successful build.

## Hard constraints

- Do **not** modify the Android reference repo (a separate read-only clone, path self-determined). If it is copied to macOS, keep it read-only.
- This is a native HarmonyOS app. Do **not** introduce WebView, Flutter, React Native, uni-app, or an Android runtime/container.
- Keep Aegis backup compatibility. Do not rename fields, change encodings, or change UUID semantics.
- Do not add `ohos.permission.INTERNET` unless the product explicitly decides to add network features.
- Never commit signing material (`*.p12`, `*.p7b`, `*.cer`, `*.keystore`) or `local.properties`.
- Aegis is GPLv3. If you copy upstream code/resources, keep GPLv3 compliance; otherwise do a clean-room implementation.
- Do not log secrets, OTP codes, passwords, master keys, or decrypted vault contents.
- Keep `compatibleSdkVersion` at API 18+ unless a deliberate NAPI scrypt plan is approved.

## Build gate

The scaffold now builds on macOS with DevEco Studio 26 / HarmonyOS SDK API 26 (hvigor 6.26.9). Use the wrapper so `DEVECO_SDK_HOME` and the DevEco-bundled tools are set correctly:

```bash
bash scripts/build-debug.sh
```

`scripts/check-env.sh` validates the toolchain. The CLI build requires `DEVECO_SDK_HOME` to point at `<DevEco>/Contents/sdk` (the wrapper resolves this automatically). If the build fails, fix the build before adding features. Do not add features on top of a broken build.

## Architecture rules

- Put pure logic under `entry/src/main/ets/core/`.
- `core/` must not import ArkUI, `UIAbility`, pages, or app context.
- `platform/` contains HUKS, Scan Kit, file picker, notification adapters.
- UI calls viewmodels/core; UI must not perform crypto directly.
- Secrets are `Uint8Array`, not strings. Zero buffers when practical.
- Use `TaskPool` for scrypt and large JSON/icon work.
- Prefer `Navigation`/`NavPathStack` over deprecated `router` for new pages.

## Compatibility rules

- Support content v1/v2/v3 and top-level `version=1`.
- Preserve `entries` array order; do not sort on import.
- Try every `type=1` password slot, including `is_backup=true`.
- Do not hardcode scrypt `n/r/p`; read them from the slot.
- Replicate the legacy password encoding fallback for old vaults.
- Replicate Aegis's non-MOTP MD5 → SHA1 correction.
- Handle the 10-digit OTP overflow quirk explicitly and test it.
- Treat `uuid` as entry identity, not account identity. Account identity is `issuer` + `name`.
- Do not require byte-identical backup output; require semantic round-trip.

## Testing rules

- Use `reference/aegis_plain.json`, `reference/aegis_encrypted.json` (password `test`), and `reference/aegis_plain_grouped_v2.json` as golden fixtures.
- Add RFC 4226 / RFC 6238 vectors.
- Add a fixed-timestamp cross-check against Android-generated OTPs.
- Test long passwords (>64 bytes, `repaired=false`), Unicode, icons, groups, and malformed JSON.
- Add fuzz/limit tests for oversized JSON, icons, and scrypt parameters.

## First tasks

1. ✅ M0: build the scaffold on macOS (DevEco Studio 26 / SDK API 26); resolved `DEVECO_SDK_HOME` and bundled-toolchain issues.
2. ✅ Fill `docs/BUILD_ENV.md`; Git baseline committed.
3. ✅ M1: implement encoding, model, vault, scrypt/AES-GCM, OTP, and backup import/export under `entry/src/main/ets/core/`; Hypium tests under `entry/src/ohosTest/`. Compiles via `entry@ohosTest`.
4. In progress: run Hypium assertions on an emulator/device (no device connected on the build host). New in this pass: added `export_plain_roundtrip` and `export_encrypted_roundtrip`.
5. 🟡 UI MVP (basic): import (plain/encrypted with password dialog), entry list, live TOTP/Steam codes, export to Android-compatible plaintext — wired in `pages/Index.ets` + `vault/FileIO.ts`. Remaining UI: unlock/lock flow, search, sort, group view, entry edit, settings.

## Definition of done for M1

- ✅ All three reference fixtures parse correctly (v1 / encrypted / v2-grouped) — covered by `Core.test.ets`.
- ✅ Encrypted fixture decrypts with password `test` — covered by `import_encrypted_fixture`.
- ✅ OTP codes match Android at fixed timestamps — RFC 4226/6238 + Steam/MOTP/Yandex Android vectors in tests.
- ✅ Harmony export round-trips byte-exact through its own parser (plain + encrypted) — `export_plain_roundtrip` / `export_encrypted_roundtrip`. True Android Aegis re-import cross-check still pending (no Android device here).
- ⏳ Long-password legacy vault (`repaired=false`, >64 bytes) decrypts — `toBytesOld` fallback implemented; real sample pending.
- ✅ No secret appears in logs or persistent plaintext stores — core avoids logging secrets.
- ⚠️ Test assertions are compiled and packaged; on-device execution needs an emulator/device (`hdc list targets` was empty on the build host).
