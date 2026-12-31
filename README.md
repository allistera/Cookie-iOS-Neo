# Cookie for iPhone (`Cookie-iOS-Neo`)

Native SwiftUI iPhone app for Cookie, targeting **iOS 27.0** with system-drawn Liquid Glass navigation, bars, controls, and sheets.

## Completed Phases

### Phase 1 — Viewing Email
- **Tabs shown**: `Mail` and `Search` (`Tab(role: .search)`) only — later tabs (`Today`, `Plan`, `Automations`) arrive in Phases 3–5.
- **Sign-in & token storage**: Auth0 Universal Login (`auth.infinitywave.online`, audience `https://cookie-web/api`) stored in the iOS Keychain via `Auth0.swift` `CredentialsManager`, with single-retry 401 token renewal and generation-safe invalidation.
- **Mail (`Needs you`, `Feed`, `Paper trail`)**: Native segmented `Picker`, `List` with pull-to-refresh, swipe-to-archive, swipe-to-snooze (medium-detent sheet), mark read/unread, sleeping-cookie empty inbox state, and live WebSocket sync (`InboxHub`).
- **Message detail & full email**: Native back swipe + glass toolbar (Archive, More `Menu`), **Key points** card, and `"Read the full email"` pushing a locked-down `WKWebView` (JS disabled, tracking pixels removed, remote images blocked by default until explicit tap, non-persistent data store, external-only links).
- **Search & protected offline reading**: Native `.searchable` querying `GET /search?scope=mail` with automatic fallback to `FileProtectionType.complete` cached mail when offline (wiped on sign-out).

### Phase 2 — Replying
- **Reply & Compose sheet**: Native `.sheet` (`.large` detent, grabber, circular close and forest send toolbar buttons), `To` / `Subject` rows, `"Cookie wrote this. Check it before you send."` notice for AI drafts, optional `"Draft with Cookie"` (`POST /compose`), editable body with server draft autosave (`POST/PATCH /drafts`), and explicit keep/discard prompt on close.
- **Send only on tap**: `POST /send` executes strictly on explicit user tap with a stable `requestId` idempotency key per payload, and deletes the server draft once sent.
- **Reply ready indicators**: Joins `GET /drafts` with `Mail` rows (`"Reply ready."`) and shows the bottom glass `"Reply ready"` + `"Review"` bar on `MessageDetailView`.
- **Archive with Undo**: Archiving from swipe or detail presents a bottom glass Undo banner that restores the email in place and unarchives on the server (`PATCH /messages { is_archived: false }`).

### Phase 3 — Today, Inbox Pause & Catch Up
- **Today tab** (`Today`, `Mail`, and `Search` tabs now visible): Live availability & attention headings (`GET /tasks?date=...`, `GET /calendar-events`), dark forest next-event Hero Card with countdown, live OTP code cards with 1-tap copy, attention checklist synced with desktop/web (`POST /tasks`), and pull-to-refresh + `InboxHub` WebSocket sync.
- **Inbox Pause**: Top-right pause/resume toolbar button syncing with `GET/PUT /emails/inbox-pause` (with resilient local fallback until the Worker route is deployed).
- **Catch up (`While you were away`)**: Range switcher `Menu` (`While I was away`, `Last 7 days`, `Last 14 days`), automatic calendar leave window detection, Sage action card, `"Decisions made"`, and `"Meetings changed"` sections.
- **Notifications on first need**: Permission is requested strictly when the user taps `"Enable notifications"` in Today's menu — never on launch.
- **Message detail link**: Shows `"Added to Today"` card beneath Key points when a message is linked to a Today item.

### Phase 4 — Plan (Week & Projects)
- **Plan tab** (`Today`, `Mail`, `Plan`, and `Search` tabs now visible): Native segmented `Picker` (`Week` | `Projects`) and top-right `+` `Menu` for creating tasks (`POST /task-items`) and projects (`POST /projects`).
- **Week**: 7-day strip, day-grouped events (`Forest` bar), scheduled tasks (`SwitchOn` bar), and deadlines (`Urgent` bar), plus `"Without a time"` tasks with one-tap `"Find a time"` working-hours scheduling (`PATCH /task-items`).
- **Projects**: Collapsible project cards grouped under top-level spaces (`Work`, `Home`, `Side projects`), progress counts, indented subtasks, and completion synced with Cookie Desktop & Web.

### Phase 5 — Automations & Documents
- **Full 5-tab `TabView`**: `Today`, `Mail`, `Plan`, `Automations`, plus detached `Search` (`Tab(role: .search)`).
- **Automations**: Running count, native `SwitchOn`-tinted `Toggle` switches (`PATCH /automations`), and `"Add another in your own words"` natural-language creation card (`POST /automations`).
- **Documents**: Unified files & documents list (`GET /files`, `GET /documents`), plus medium-detent `"Add a document"` sheet with **`Scan with camera`** (VisionKit `VNDocumentCameraViewController` → PDFKit merge → multipart `POST /files`, requesting camera access only on first tap), **`Choose a file`** (`.fileImporter`), **`Paste a link`** (scheme-validated `POST /documents`), and **`Keep in`** folder `Menu`.
- **Search**: Full **Create** (`Email`, `Task`, `Document`, `Automation`) and **Go to** (`Catch up`, `Projects`, `Documents`, `Needs you`, `Feed`, `Paper trail`) shortcuts alongside live & offline mail search.

## Running Tests

- **Local core unit tests**:
  ```bash
  swift test
  ```
- **GitHub Actions CI (`.github/workflows/ci.yml`)**:
  - Builds & runs `CookieCore` unit tests, then runs `CookieTests` + `CookieUITests` on both the **smallest** and **largest** available iOS 27 iPhone simulators.
