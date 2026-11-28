# RetailPulse mobile workspace

For production implementation, read the [current work orders and release instructions](AGENTS.override.md) together with the existing app specification and universal standard.

Read the [Universal Application Agent Standard](docs/handoff/AGENTS.md) and the
[RetailPulse V3 specification](docs/handoff/07_FLUTTER_RETAILPULSE.md) in full, then resume from
[progress and handoff](docs/10-PROGRESS-AND-HANDOFF.md).

This repository holds the Flutter reporting client and its own loopback reporting service. It does not modify the
archived APP-07 `RetailPulse/` web app or any other retail app. Keep development synthetic, services on 127.0.0.1,
and the IT emulator `RetailPulse_RPA_API35` (verify `adb emu avd name` before operating it). Preserve the handoff
file hashes recorded in the progress document.
