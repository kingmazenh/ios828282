# GGSpoof — Telegram iOS local profile mapping prototype

Builds an arm64 iOS dynamic library (`GGSpoof.dylib`) for manual injection.

## Current features

- Three-finger long-press menu.
- Enter a target username and a source/public username separately.
- Fetches public `t.me/<source-username>` metadata (`og:title`, `og:description`, `og:image`) with HTML fallbacks.
- Decodes common HTML entities and waits for avatar download before preview.
- Saves each target-to-source mapping in `Application Support/GGSpoof/Profiles/<target>__<source>/`:
  - `profile.json` (target username, source username, name, bio, avatar filename, save date)
  - `avatar.jpg` (when available)
- Keeps a local `gg_target_map` dictionary so each target username points to its selected saved profile across app relaunches.
- Lists and reactivates saved mappings.
- Restore removes the currently selected target's mapping without deleting saved profile files.

## Important limitations — read before injection

This is a **mapping and local-cache prototype**, not a completed visible-profile spoof. It currently does not identify the Telegram profile screen's live `PeerId`, nor does it hook Telegram's internal profile UI/data model to replace the displayed name, bio, or avatar. The target is currently entered as a username, so it is not resilient to that username changing. The durable implementation should key mappings by Telegram's numeric peer identity (`PeerId` / `EnginePeer.Id`) once a version-matched runtime hook can read the currently displayed peer.

Telegram's public source shows the profile controller API receives an `EnginePeer` in `makePeerInfoController` / `pushPeerInfoController`; this is a useful source-level lead, but it does not establish compatible Objective-C runtime selectors for a separately built dylib. The target app's exact binary/build and symbols must be inspected before implementing the UI hook. Do not assume current `master` source exactly matches Telegram iOS 13.5.

The local cache is stored in the app sandbox and is not uploaded to Telegram. The build artifact is ad-hoc signed; sign the injected IPA with your normal signing workflow. A successful dylib build does not prove runtime compatibility or visible spoof functionality.

## Build

1. Push this repository to GitHub.
2. Open **Actions**.
3. Run **Build GGSpoof dylib** (or push to `main` / `master`).
4. Download artifact `GGSpoof-arm64-dylib`.
