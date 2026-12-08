# File Browser Rename / Move / Create Folder Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Rename, move and create folders/storage files from inside the file browser, local + SAF tree only, without ever overwriting an existing file.

**Architecture:** New native methods on `dreamplayer/files` (`renameFile`, `createFolder`, `moveSelection`) on both platforms (Kotlin `File.renameTo`/`mkdirs` + `DocumentsContract` for tree URIs; Swift FileManager) behind a pure Dart helper for name validation and the move-ancestor guard; UI follows the existing selection ⋮ menu plus a destination banner in the browser.

**Tech Stack:** Flutter/Dart, Kotlin (File API + DocumentsContract), Swift (FileManager + security-scoped bookmarks).

**Spec:** `docs/superpowers/specs/2026-12-08-quick-wins-7-16-20-design.md` (section "Approaches and picks - #20")

## Global Constraints

- Single branch `main`; commit and push after every task.
- TDD: every task starts with a failing test (Dart source-reading pins for native wiring, per repo convention).
- Never overwrite: rename/move refuse when the destination exists; create-folder refuses on collision.
- Same safety guard as delete (`isDeletableTarget`, All Files Access) for file-path operations; keep existing network-source rejection (`smb:`/`ftp:`/`http`... refuse with the existing `unsupported` message shape).
- iOS native changes pass `python3 tool/ios_native_check.py`.
- `flutter analyze` clean and full `flutter test` green at the end of every task.
- No em-dashes in prose; new strings in all five ARB files.

## Review Focus

- Moving a folder into its own descendant must be refused (would orphan the tree). Pinned by Task 1 (`isAncestorPath`) + the native collateral test in Task 2.
- Rename to an existing name refuses instead of clobbering. Pinned by Task 1 (`uniqueName`) + Task 2 native pins.
- Invalid names (empty, `/`, `.`-only) are rejected with a message, not a crash. Pinned by Task 1.
- SAF/`tree:` desktop paths use DocumentsContract, never raw File. Pinned by Task 2/3 source pins.
- Selection state and the listing refresh correctly after every mutation (no stale rows). Pinned by Task 4 widget/source test.
- Scope rulings (from the design builder check): rename/move are FILES only - folders refuse with an honest message, because renaming a folder invalidates the browser's current path and any library bookmark. Same-volume move only - cross-volume destinations fail honestly. Both rulings are pinned by Task 2 native pins and the Task 4 UI disable conditions.
- A rename/move must carry the user's path-keyed state with the file (watched mark, resume playhead, Continue Watching entry) rather than silently dropping it. Pinned by Task 5.

---

### Task 1: Pure name/anchor helpers

**Files:**
- Create: `lib/utils/file_name_rules.dart`
- Test: `test/file_name_rules_test.dart`

**Interfaces:**
- Consumes: nothing.
- Produces: `String? fileNameError(String name)` (null when valid; the exact message key suffix for empty, `/` present, `.`-only names); `bool isAncestorPath(String ancestor, String path)` (canonical-prefix aware, both `/storage/...` and `tree:<id>/...` shapes); `String uniqueName(String candidate, bool Function(String) exists)`.

- [ ] **Step 1: Write the failing test** - empty/whitespace, names containing `/`, names that are only dots or spaces all return a message; ordinary names return null; `isAncestorPath('/a/b', '/a/b/c')` true, `('/a/b', '/a/bc')` false, `('/a/b', '/a/b')` false (a folder is not its own ancestor), tree shapes `tree:x/y` vs `tree:x/y/z` true; `uniqueName('a.mkv', {'a.mkv'})` returns `a (2).mkv`.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/file_name_rules_test.dart`
Expected: FAIL (file missing).

- [ ] **Step 3: Implement `lib/utils/file_name_rules.dart`**

Pure functions; prefix comparison uses `p == ancestor || p.startsWith('$ancestor/')` on the raw strings (both path shapes share the `/` separator).

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/file_name_rules_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/utils/file_name_rules.dart test/file_name_rules_test.dart
git commit -m "feat: file name rules helper - validation, ancestor guard, unique suggestions (quick win #20)"
```

### Task 2: Android native methods + service wrappers

**Files:**
- Modify: `android/app/src/main/kotlin/com/dreamplayer/app/FileBrowser.kt`
- Modify: `lib/services/file_browser.dart`
- Test: `test/file_browser_ops_test.dart` (Kotlin source-reading pins + Dart wrapper presence)

**Interfaces:**
- Consumes: `fileNameError`/`isAncestorPath` are used on the Dart side only; the native side does its own name/ancestor checks (duplicate the guard so a wrong caller cannot bypass it).
- Produces: Kotlin channel cases `renameFile` {path|uri, newName} answering the NEW path/uri (null on refusal), `createFolder` {parentPath|parentUri, name} answering the created path/uri, `moveSelection` {paths, uris, destPath|destUri} answering `{moved, failures, newPaths}` where `newPaths[i]` is the destination path for `paths[i]` (null entry = refused); Dart `Future<String?> renameFile({String? path, String? uri, required String newName})`, `Future<String?> createFolder({String? parentPath, String? parentUri, required String name})`, `Future<FileOpResult> moveFiles({required List<String> paths, required List<String?>? uris, required String destPath, String? destUri})` with `FileOpResult({int moved, List<String> failures, List<String?> newPaths})`.

- [ ] **Step 1: Write the failing test** - Kotlin pins: `renameFile` uses `File.renameTo` for plain paths and `DocumentsContract.renameDocument` for content URIs; both check the existing `isDeletableTarget` guard and refuse when the destination already exists (explicit `exists()`/collision check); `createFolder` uses `mkdirs` or `DocumentsContract.createDocument` with the `DIRECTORY` mime; `moveSelection` refuses a folder whose canonical path has the destination as a prefix (ancestor cycle) and returns a per-item failures list; the `smb:`/`http`/`tree:`-non-existent guard message style matches the existing `unsupported` errors; Dart pins: the three wrapper methods exist and forward the arguments unchanged.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/file_browser_ops_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement Kotlin + Dart**

Kotlin: follow `copyLocalToDownloads`/delete's guard structure exactly (`hasAllFilesAccess`, network-prefix rejection, `bad_args` for missing names); validate the new name with the same rules as the Dart helper (empty, `/`, dots); collisions refuse with code `already_exists`; refuse directories on `renameFile`/`moveSelection` (files only this batch) with code `unsupported`; refuse cross-destination-volume moves (the destination directory's canonical prefix differs from the source's) with code `cross_volume`. Dart: three thin wrappers on the `dreamplayer/files` channel plus the `FileOpResult` typedef.

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/file_browser_ops_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add android/app/src/main/kotlin/com/dreamplayer/app/FileBrowser.kt lib/services/file_browser.dart test/file_browser_ops_test.dart
git commit -m "feat: Android rename/createFolder/move native ops (quick win #20)"
```

### Task 3: iOS native methods

**Files:**
- Modify: `ios/Runner/FileBrowser.swift`
- Test: `test/file_browser_ops_test.dart` (extend pins + the pre-flight script)

**Interfaces:**
- Consumes: Task 2's channel contract (same method names, same arguments).
- Produces: Swift `renameFile` / `createFolder` / `moveSelection` on `dreamplayer/files` using FileManager with the same bookmark/security-scope resolution the playback paths already use; refuses network sources with `unsupported`; collisions refuse.

- [ ] **Step 1: Write the failing test** - pins on `FileBrowser.swift`: the three cases exist in the channel handler; the rename/move paths resolve the security-scoped bookmark (the same helper the imported-videos path uses) before touching the file; `smb:`/`http` prefixed inputs are rejected before any filesystem call.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/file_browser_ops_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement Swift** - `FileManager.default.fileExistsAtPath` collision checks, `moveItem`/`createDirectory`; answer through the main thread (FlutterResult off-main deadlocks - the rule already documented in this file).

- [ ] **Step 4: Run tests to verify it passes**

Run: `flutter test test/file_browser_ops_test.dart && python3 tool/ios_native_check.py`
Expected: PASS / PASS.

- [ ] **Step 5: Commit**

```bash
git add ios/Runner/FileBrowser.swift test/file_browser_ops_test.dart
git commit -m "feat: iOS rename/createFolder/move native ops (quick win #20)"
```

### Task 4: File browser UI

**Files:**
- Create: `lib/widgets/move_dest_banner.dart`
- Modify: `lib/screens/file_browser_screen.dart` (selection menu around line 645, app bar around line 623)
- Modify: `lib/l10n/app_en.arb` + es/zh/ru/fr
- Test: `test/file_browser_move_ui_test.dart` (pump the banner widget; source pins for the screen wiring)

**Interfaces:**
- Consumes: Task 2/3 wrappers and Task 1 helpers.
- Produces: `MoveDestBanner` widget (`count`, `onMove`, `onCancel`); screen members `_pendingMove` (`{List<String> paths, List<String?> uris}?`), `_renameSelection()`, `_moveSelection()`, `_createFolderHere()`, `_confirmPendingMove()`.

- [ ] **Step 1: Write the failing test** - pump `MoveDestBanner`: shows "Move N items here" (N from count), Move and Cancel buttons, callbacks fire; source pins: the selection ⋮ menu gains `Rename` (only when `_selected.length == 1`) and `Move to folder`; selecting move arms `_pendingMove` and does not navigate; when `_pendingMove != null` the body shows `MoveDestBanner` above the list and the app bar hides the library-add button; `Move` calls `moveFiles` then clears selection, clears `_pendingMove` and re-lists the folder; the app bar has a `New folder` IconButton shown only when `!_atRoot && !_selectionActive && _pendingMove == null`; rename opens a dialog whose submit validates with `fileNameError` before calling `renameFile`; network roots (`smb:` etc.) never offer rename/move/create (pin the source-reading condition).

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/file_browser_move_ui_test.dart`
Expected: FAIL.

- [ ] **Step 3: Implement**

Screen wiring follows the existing `_confirmDeleteSelection` async pattern (per-item failures already handled there for delete); the banner sits above `_body(context)`; five new ARB keys (rename, move-to-folder, new folder, move banner, rename dialog label + error reuse).

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/file_browser_move_ui_test.dart && flutter test`
Expected: all green.

- [ ] **Step 5: Commit**

```bash
git add lib/widgets/move_dest_banner.dart lib/screens/file_browser_screen.dart lib/l10n/ test/file_browser_move_ui_test.dart
git commit -m "feat: rename/move/create-folder UI in the file browser (quick win #20)"
```

### Task 5: Re-key path-keyed stores after rename/move

**Files:**
- Create: `lib/services/path_rekey.dart`
- Modify: `lib/screens/file_browser_screen.dart` (call the re-key after a successful rename/move)
- Test: `test/path_rekey_test.dart` (real stores on mock SharedPreferences)

**Interfaces:**
- Consumes: Task 2/3 results (old path/uri -> new path/uri pairs), the existing stores.
- Produces: `Future<PathRekeyResult> rekeyPaths(Map<String, String> oldToNew)`; moves `ResumeStore` (all engines' keys), `WatchedStore`, and `ContinueWatchingStore` entries whose key/uri/path matches a source path; untouched stores stay untouched; `PathRekeyResult({int resume, int watched, int continueWatching})`.

- [ ] **Step 1: Write the failing test** - seed the three stores (mock prefs) with a watched key `resumeKey('x/old.mkv')`, a resume position, and a continue-watching entry; call `rekeyPaths({'x/old.mkv': 'x/new.mkv'})`; expect the counts (1/1/1) and that the stores now answer under the new key and no longer under the old one; a second call with an unrelated mapping changes nothing.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/path_rekey_test.dart`
Expected: FAIL (service missing).

- [ ] **Step 3: Implement `lib/services/path_rekey.dart`**

One-store-at-a-time migration using each store's existing public API; the ContinueWatching entry matches on `path`/`uri` and keeps its `id`/position.

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/path_rekey_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/services/path_rekey.dart test/path_rekey_test.dart
git commit -m "feat: carry watched/resume/continue-watching state across a rename or move (quick win #20)"
```

### Task 6: Docs pass and full verification

**Files:**
- Modify: `CHANGELOG.md` (`## 0.6.0` Added), `AGENTS.md` (tick #20 in the gap tables + note the network scope), `docs/features.md`

**Interfaces:**
- Consumes: Tasks 1-4.

- [ ] **Step 1: CHANGELOG + AGENTS + docs** - one bullet under `## 0.6.0` -> `### Added` (selection menu rename/move, new folder action, local + SAF tree only, never overwrites); tick #20; record the "network sources refuse, same as delete" rule in AGENTS.md.

- [ ] **Step 2: Full verification**

Run: `flutter analyze && flutter test && python3 tool/ios_native_check.py`
Expected: clean, suite green, iOS check PASS.

- [ ] **Step 3: Commit and push**

```bash
git add CHANGELOG.md AGENTS.md docs/features.md
git commit -m "docs: CHANGELOG/AGENTS/website for browser rename/move/create (quick win #20)"
git push origin main
```