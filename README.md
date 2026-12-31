# Cookie for iPhone (`Cookie-iOS-Neo`)

Native SwiftUI iPhone app for Cookie, targeting **iOS 27.0** with system-drawn Liquid Glass navigation, bars, controls, and sheets.

## Phase 1 Scope (Viewing Email)

- **Tabs shown**: `Mail` and `Search` (`Tab(role: .search)`) only — later tabs (`Today`, `Plan`, `Automations`) arrive in Phases 3–5.
- **Sign-in & token storage**: Auth0 Universal Login (`auth.infinitywave.online`, audience `https://cookie-web/api`) stored in the iOS Keychain via `Auth0.swift` `CredentialsManager`, with single-retry 401 token renewal and generation-safe invalidation.
- **Mail (`Needs you`, `Feed`, `Paper trail`)**: Native segmented `Picker`, `List` with pull-to-refresh, swipe-to-archive, swipe-to-snooze (medium-detent sheet), mark read/unread, sleeping-cookie empty inbox state, and live WebSocket sync (`InboxHub`) so read state and inbox stay in step with desktop/web.
- **Message detail & full email**: Native back swipe + glass toolbar (Archive, More `Menu`), **Key points** card, and `"Read the full email"` pushing a locked-down `WKWebView` with JavaScript disabled, tracking pixels removed, remote images blocked by default (explicit opt-in only), non-persistent data store, and external-only link opening.
- **Search**: Native `.searchable` inside the Search tab querying `GET /search?scope=mail`, with automatic fallback to cached mail when offline.
- **Protected offline reading**: Cached email lists and opened message bodies are stored in Application Support with `FileProtectionType.complete` and `isExcludedFromBackup = true`, and wiped on sign-out.
- **Accessibility & states**: System font with Dynamic Type (including AX5 stacking), SF Symbols, light & dark Asset Catalog colours, VoiceOver labels, ≥44pt hit targets, Reduce Motion & Reduce Transparency support, plus loading, empty, offline, and error states on every screen.

## Running Tests

- **Local core unit tests**:
  ```bash
  swift test
  ```
- **GitHub Actions CI (`.github/workflows/ci.yml`)**:
  - Runs `swift test`, builds the iOS 27 app via XcodeGen + `xcodebuild`, and runs `CookieTests` + `CookieUITests` on both the **smallest** and **largest** available iOS 27 iPhone simulators.
