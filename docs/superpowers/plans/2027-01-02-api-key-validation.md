# API Key Validation on Save Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** On Save in the TMDB and TheTVDB key dialogs, verify the credentials in the background — spinner in the field suffix while checking, green check on success then save + close, red error and no save on failure.

**Architecture:** `TmdApi.validateKey` performs one lightweight authenticated TMDB call through the existing `TmdTransport` seam. TheTVDB reuses the existing `TheTvdbClient.login(persist: false)` call (same as its "Test connection" button). A shared `ApiKeyStatusIcon` widget renders the none/loading/verified suffix state in both dialogs. The TheTVDB dialog moves from `settings_screen.dart` into `credential_dialogs.dart` so a widget test can pump it directly (like the TMDB dialog already can).

**Tech Stack:** Flutter/Dart, `flutter test`, ARB localization (`flutter gen-l10n`).

**Spec:** `docs/superpowers/specs/2027-01-02-api-key-validation-design.md`

## Global Constraints

- Localized strings in all five ARB locales (`app_en.arb`, `app_es.arb`, `app_fr.arb`, `app_ru.arb`, `app_zh.arb`) + regenerate with `flutter gen-l10n`; generated `app_localizations*.dart` are committed.
- No new packages.
- TV-safe: dialogs keep using `TvTextField`; buttons are disabled while verification is in flight.
- The existing TheTVDB "Test connection" button keeps working unchanged.
- Dialogs must keep using the dialog's own context (`dialogContext` / `ctx`) for `AppLocalizations` lookups — the caller's context trips `InheritedElement.debugDeactivated` (the red-screen-on-save bug, pinned by `test/tvdb_dialog_save_test.dart`).
- Keep the existing 400 ms controller-dispose delay after each dialog closes.

## Review Focus

- Rapid double-tap on Save while verification is in flight — buttons must be disabled so the dialog never double-validates, double-saves or double-pops.
- Dialog dismissed (barrier/back) while verification is in flight — a late result must not call `Navigator.pop` on an unmounted context (`ctx.mounted` guard).
- Empty or whitespace-only TMDB key on Save — treated as "clear the key": saved/removed and closed without any network call.
- TMDB key with surrounding whitespace — trimmed before the 32-char check, validation and saving.
- Network failure during TMDB verification (transport throws, or non-401 status like 500) — must show the "couldn't verify" message, NOT "invalid key", and save nothing.
- TheTVDB Save with empty key but a changed PIN — saves and closes without a login call.

---

### Task 1: `TmdApi.validateKey`

**Files:**
- Modify: `lib/services/tmdb_client.dart` — add `validateKey` to `TmdApi` right after `effectiveApiKey()` (around line 1830).
- Test: create `test/api_key_validation_test.dart`.

**Interfaces:**
- Produces: `Future<bool> TmdApi.validateKey(String key)` — true on HTTP 200, false on HTTP 401, throws `TmdException` on any other status or transport error.

- [ ] **Step 1: Write the failing tests**

Create `test/api_key_validation_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:dream_player/services/tmdb_client.dart';

void main() {
  group('TmdApi.validateKey', () {
    test('200 returns true and calls /configuration with the key', () async {
      Uri? seen;
      final api = TmdApi(
        apiKey: 'test',
        transport: (uri) async {
          seen = uri;
          return const TmdTransportResponse(statusCode: 200, body: '{}');
        },
      );
      expect(await api.validateKey('mykey'), isTrue);
      expect(seen!.path, '/3/configuration');
      expect(seen!.queryParameters['api_key'], 'mykey');
    });

    test('401 returns false', () async {
      final api = TmdApi(
        apiKey: 'test',
        transport: (uri) async =>
            const TmdTransportResponse(statusCode: 401, body: '{}'),
      );
      expect(await api.validateKey('bad-key'), isFalse);
    });

    test('500 throws TmdException', () async {
      final api = TmdApi(
        apiKey: 'test',
        transport: (uri) async =>
            const TmdTransportResponse(statusCode: 500, body: '{}'),
      );
      await expectLater(api.validateKey('any'), throwsA(isA<TmdException>()));
    });

    test('transport error propagates', () async {
      final api = TmdApi(
        apiKey: 'test',
        transport: (uri) async => throw Exception('offline'),
      );
      await expectLater(api.validateKey('any'), throwsException);
    });
  });
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `flutter test test/api_key_validation_test.dart`
Expected: compile error — `The method 'validateKey' isn't defined for the type 'TmdApi'`.

- [ ] **Step 3: Implement `validateKey` in `lib/services/tmdb_client.dart`**

Add to `TmdApi` (after `effectiveApiKey()`):

```dart
  /// Validates [key] with one lightweight authenticated TMDB request
  /// (`GET /configuration`). Returns true on HTTP 200, false on HTTP 401
  /// (TMDB's invalid-key answer). Anything else (rate limit, server error,
  /// network down) throws - the caller shows a connection error, not
  /// "invalid key".
  Future<bool> validateKey(String key) async {
    try {
      await _get('/configuration?api_key=$key');
      return true;
    } on TmdException catch (e) {
      if (e.message == _friendlyStatus(401)) return false;
      rethrow;
    }
  }
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `flutter test test/api_key_validation_test.dart`
Expected: all 4 PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/services/tmdb_client.dart test/api_key_validation_test.dart
git commit -m "feat(tmdb): add TmdApi.validateKey for key verification"
```

---

### Task 2: Shared `ApiKeyStatusIcon` suffix widget

**Files:**
- Create: `lib/widgets/api_key_status_icon.dart`
- Test: add a group to `test/api_key_validation_test.dart`.

**Interfaces:**
- Produces:
  - `enum ApiKeyStatus { none, loading, verified }`
  - `class ApiKeyStatusIcon extends StatelessWidget` with `const ApiKeyStatusIcon(ApiKeyStatus status, {super.key})` — renders nothing for `none`, a 16×16 `CircularProgressIndicator(strokeWidth: 2)` for `loading`, `Icon(Icons.check_circle, color: Colors.greenAccent, size: 20)` for `verified`.
  - Used as `InputDecoration.suffixIcon`.

- [ ] **Step 1: Write the failing widget test**

Add to `test/api_key_validation_test.dart` (import `package:flutter/material.dart` and `package:dream_player/widgets/api_key_status_icon.dart`; this test runs with `testWidgets`, so `TestWidgetsFlutterBinding` is initialized by flutter_test):

```dart
  group('ApiKeyStatusIcon', () {
    testWidgets('none renders nothing, loading a spinner, verified a green check',
        (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: ApiKeyStatusIcon(ApiKeyStatus.none)),
      ));
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(Icon), findsNothing);

      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: ApiKeyStatusIcon(ApiKeyStatus.loading)),
      ));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: ApiKeyStatusIcon(ApiKeyStatus.verified)),
      ));
      final icon = tester.widget<Icon>(find.byType(Icon));
      expect(icon.icon, Icons.check_circle);
      expect(icon.color, Colors.greenAccent);
    });
  });
```

Use `pump`, never `pumpAndSettle`, while the spinner is on screen (it animates forever).

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/api_key_validation_test.dart --plain-name 'ApiKeyStatusIcon'`
Expected: compile error — `ApiKeyStatusIcon` / `ApiKeyStatus` not defined.

- [ ] **Step 3: Create `lib/widgets/api_key_status_icon.dart`**

```dart
import 'package:flutter/material.dart';

/// Verification state for an API-key field.
enum ApiKeyStatus { none, loading, verified }

/// Suffix indicator for an API-key text field: nothing while idle, a small
/// spinner while the key is being verified, a green check once verified.
/// Used as `InputDecoration.suffixIcon` in the TMDB and TheTVDB dialogs.
class ApiKeyStatusIcon extends StatelessWidget {
  const ApiKeyStatusIcon(this.status, {super.key});

  final ApiKeyStatus status;

  @override
  Widget build(BuildContext context) {
    return switch (status) {
      ApiKeyStatus.none => const SizedBox.shrink(),
      ApiKeyStatus.loading => const SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      ApiKeyStatus.verified =>
        const Icon(Icons.check_circle, color: Colors.greenAccent, size: 20),
    };
  }
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/api_key_validation_test.dart --plain-name 'ApiKeyStatusIcon'`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/widgets/api_key_status_icon.dart test/api_key_validation_test.dart
git commit -m "feat(ui): shared ApiKeyStatusIcon suffix (idle / spinner / green check)"
```

---

### Task 3: TMDB dialog validation + localized strings

**Files:**
- Modify: `lib/l10n/app_en.arb` (`"tmdbKeyInvalid"` is at line ~2507), `app_es.arb`, `app_fr.arb`, `app_ru.arb`, `app_zh.arb`; run `flutter gen-l10n` (regenerates `lib/l10n/app_localizations*.dart`).
- Modify: `lib/screens/credential_dialogs.dart` — `showTmdbApiKeyDialog`.
- Test: add a group to `test/api_key_validation_test.dart`.

**Interfaces:**
- Consumes: `TmdApi.validateKey` (Task 1), `ApiKeyStatusIcon` / `ApiKeyStatus` (Task 2).
- Produces: `Future<bool?> showTmdbApiKeyDialog(BuildContext context, String currentKey, {TmdApi? api})` — the new optional `api` parameter is the test seam (default `TmdApi()`).

- [ ] **Step 1: Add the two strings to all 5 ARB files**

Add next to `"tmdbKeyInvalid"` in each file:

| File | `apiKeyInvalid` | `apiKeyVerifyFailed` |
|------|-----------------|----------------------|
| `app_en.arb` | `Invalid API key` | `Couldn't verify - check your connection` |
| `app_es.arb` | `Clave API no válida` | `No se pudo verificar - comprueba tu conexión` |
| `app_fr.arb` | `Clé API invalide` | `Vérification impossible - vérifiez votre connexion` |
| `app_ru.arb` | `Неверный ключ API` | `Не удалось проверить - проверьте подключение` |
| `app_zh.arb` | `API 密钥无效` | `无法验证 - 请检查网络连接` |

Then run `flutter gen-l10n` and commit the regenerated `lib/l10n/app_localizations*.dart` files with this task.

- [ ] **Step 2: Write the failing widget tests**

Add to `test/api_key_validation_test.dart` (imports: `dart:async`, `package:flutter/material.dart`, `package:shared_preferences/shared_preferences.dart`, `package:dream_player/l10n/app_localizations.dart`, `package:dream_player/screens/credential_dialogs.dart`):

```dart
  group('TMDB key dialog validation', () {
    Future<void> openDialog(WidgetTester tester,
        {required TmdApi api, String currentKey = ''}) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (ctx) => Scaffold(
            body: TextButton(
              onPressed: () => showTmdbApiKeyDialog(ctx, currentKey, api: api),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('valid key: spinner, green check, saved, dialog closes',
        (tester) async {
      final gate = Completer<void>();
      final api = TmdApi(
        apiKey: 'x',
        transport: (uri) async {
          await gate.future;
          return const TmdTransportResponse(statusCode: 200, body: '{}');
        },
      );
      await openDialog(tester, api: api);
      await tester.enterText(find.byType(TextField), 'a' * 32);
      await tester.tap(find.text('Save'));
      await tester.pump();

      // In flight: suffix spinner shown, Save disabled (no double-submit).
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      final saveButton = tester.widget<TextButton>(find.ancestor(
          of: find.text('Save'), matching: find.byType(TextButton)));
      expect(saveButton.onPressed, isNull);

      gate.complete();
      await tester.pump();
      await tester.pump();
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(TmdApi.prefsKey), 'a' * 32);

      await tester.pump(const Duration(milliseconds: 800));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('401 key: error shown, dialog stays, key not saved',
        (tester) async {
      final api = TmdApi(
        apiKey: 'x',
        transport: (uri) async =>
            const TmdTransportResponse(statusCode: 401, body: '{}'),
      );
      await openDialog(tester, api: api);
      await tester.enterText(find.byType(TextField), 'b' * 32);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(find.text('Invalid API key'), findsOneWidget);
      expect(find.byType(AlertDialog), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(TmdApi.prefsKey), isNull);
    });

    testWidgets('network error shows the connection message, not invalid key',
        (tester) async {
      final api = TmdApi(
        apiKey: 'x',
        transport: (uri) async => throw Exception('offline'),
      );
      await openDialog(tester, api: api);
      await tester.enterText(find.byType(TextField), 'e' * 32);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(find.text("Couldn't verify - check your connection"),
          findsOneWidget);
      expect(find.text('Invalid API key'), findsNothing);
      expect(find.byType(AlertDialog), findsOneWidget);
    });

    testWidgets('empty/whitespace key clears and closes without calling TMDB',
        (tester) async {
      var calls = 0;
      final api = TmdApi(
        apiKey: 'x',
        transport: (uri) async {
          calls++;
          return const TmdTransportResponse(statusCode: 200, body: '{}');
        },
      );
      await openDialog(tester, api: api, currentKey: 'a' * 32);
      await tester.enterText(find.byType(TextField), '   ');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(calls, 0);
      expect(find.byType(AlertDialog), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(TmdApi.prefsKey), isNull);
    });

    testWidgets('key is trimmed before validation and saving', (tester) async {
      String? sentKey;
      final api = TmdApi(
        apiKey: 'x',
        transport: (uri) async {
          sentKey = uri.queryParameters['api_key'];
          return const TmdTransportResponse(statusCode: 200, body: '{}');
        },
      );
      await openDialog(tester, api: api);
      await tester.enterText(find.byType(TextField), '  ${'c' * 32}  ');
      await tester.tap(find.text('Save'));
      await tester.pump();
      await tester.pump();
      expect(sentKey, 'c' * 32);
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pumpAndSettle();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(TmdApi.prefsKey), 'c' * 32);
    });

    testWidgets('dismissing the dialog mid-verification causes no error',
        (tester) async {
      final gate = Completer<void>();
      final api = TmdApi(
        apiKey: 'x',
        transport: (uri) async {
          await gate.future;
          return const TmdTransportResponse(statusCode: 200, body: '{}');
        },
      );
      await openDialog(tester, api: api);
      await tester.enterText(find.byType(TextField), 'd' * 32);
      await tester.tap(find.text('Save'));
      await tester.pump();
      // Tap the barrier while the check is in flight.
      await tester.tapAt(const Offset(5, 5));
      await tester.pump();
      gate.complete();
      await tester.pump();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
```

- [ ] **Step 3: Run tests to verify they fail**

Run: `flutter test test/api_key_validation_test.dart --plain-name 'TMDB key dialog validation'`
Expected: compile error — `api` named parameter is not defined on `showTmdbApiKeyDialog`.

- [ ] **Step 4: Implement the validation flow in `showTmdbApiKeyDialog` (`lib/screens/credential_dialogs.dart`)**

- Change signature to `Future<bool?> showTmdbApiKeyDialog(BuildContext context, String currentKey, {TmdApi? api}) async`.
- Add `var status = ApiKeyStatus.none;` beside `String? err;` (state persists across `setDlg` rebuilds).
- Add `final busy = status == ApiKeyStatus.loading || status == ApiKeyStatus.verified;`
- In the key `TvTextField` decoration add `suffixIcon: ApiKeyStatusIcon(status),`.
- Cancel and Remove `TextButton`s: `onPressed: busy ? null : <existing handler>`.
- Save `TextButton` `onPressed: busy ? null : () async { ... }`:

```dart
final entered = ctrl.text.trim();
if (entered.isNotEmpty && entered.length != 32) {
  setDlg(() => err = AppLocalizations.of(ctx).tmdbKeyInvalid);
  return;
}
if (entered.isEmpty) {
  final prefs = await SharedPreferences.getInstance();
  await prefs.remove(TmdApi.prefsKey);
  if (ctx.mounted) Navigator.pop(ctx, true);
  return;
}
setDlg(() {
  err = null;
  status = ApiKeyStatus.loading;
});
bool valid;
try {
  valid = await (api ?? TmdApi()).validateKey(entered);
} catch (_) {
  if (ctx.mounted) {
    setDlg(() {
      status = ApiKeyStatus.none;
      err = AppLocalizations.of(ctx).apiKeyVerifyFailed;
    });
  }
  return;
}
if (!ctx.mounted) return;
if (!valid) {
  setDlg(() {
    status = ApiKeyStatus.none;
    err = AppLocalizations.of(ctx).apiKeyInvalid;
  });
  return;
}
setDlg(() => status = ApiKeyStatus.verified);
final prefs = await SharedPreferences.getInstance();
await prefs.setString(TmdApi.prefsKey, entered);
await Future<void>.delayed(const Duration(milliseconds: 700));
if (ctx.mounted) Navigator.pop(ctx, true);
```

Do not change the 400 ms controller-dispose delay at the end of the function. Keep every `AppLocalizations.of(...)` inside the dialog on `ctx` (or the caller's `context` for the title, as today).

- [ ] **Step 5: Run tests to verify they pass**

Run: `flutter test test/api_key_validation_test.dart` and `flutter test test/tvdb_dialog_save_test.dart`
Expected: all PASS.

- [ ] **Step 6: Commit**

```bash
git add lib/l10n lib/screens/credential_dialogs.dart test/api_key_validation_test.dart
git commit -m "feat(settings): validate the TMDB API key on save (spinner -> green check)"
```

---

### Task 4: TheTVDB dialog — extract to `credential_dialogs.dart` + validation

**Files:**
- Modify: `lib/screens/credential_dialogs.dart` — add `showTheTvdbCredentialsDialog` (moved from `settings_screen.dart:955-1092`, plus validation).
- Modify: `lib/screens/settings_screen.dart` — `_editTheTvdbCredentials` delegates to the new function (remove the inline dialog code).
- Test: create `test/thetvdb_dialog_validation_test.dart` (mocks the `dreamplayer/the_tvdb_credentials` MethodChannel like `test/tvdb_dialog_save_test.dart`).

**Interfaces:**
- Consumes: `ApiKeyStatusIcon` / `ApiKeyStatus` (Task 2), `TheTvdbClient(transport: ...)` seam, `TheTvdbClient.defaultCredentialStore.save(apiKey:, pin:)`, `TmdService.instance.refreshTheTvdbCredentials()`.
- Produces: `Future<bool?> showTheTvdbCredentialsDialog(BuildContext context, {required String currentKey, required String currentPin, TheTvdbClient Function()? clientFactory})` — returns true when credentials were saved/changed.

- [ ] **Step 1: Write the failing widget tests**

Create `test/thetvdb_dialog_validation_test.dart`:

```dart
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dream_player/l10n/app_localizations.dart';
import 'package:dream_player/screens/credential_dialogs.dart';
import 'package:dream_player/services/the_tvdb_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('dreamplayer/the_tvdb_credentials');
  final writes = <Map<dynamic, dynamic>>[];
  var clears = 0;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    writes.clear();
    clears = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'read':
          return <String, dynamic>{'apiKey': null, 'pin': null};
        case 'write':
          writes.add((call.arguments as Map).cast<dynamic, dynamic>());
          return null;
        case 'clear':
          // TheTVDB credential store saves an EMPTY key by calling clear().
          clears++;
          return null;
        default:
          return null;
      }
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Future<void> openDialog(
    WidgetTester tester, {
    required TheTvdbClient Function() clientFactory,
  }) async {
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (ctx) => Scaffold(
          body: TextButton(
            onPressed: () => showTheTvdbCredentialsDialog(
              ctx,
              currentKey: '',
              currentPin: '',
              clientFactory: clientFactory,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('valid key: spinner, green check, saved, dialog closes',
      (tester) async {
    var logins = 0;
    TheTvdbClient clientFactory() => TheTvdbClient(
          transport: (request) async {
            logins++;
            expect(request.uri.path, endsWith('/login'));
            final body = jsonDecode(request.body ?? '{}') as Map<String, dynamic>;
            expect(body['apikey'], 'my-key');
            expect(body['pin'], '1234');
            return const TheTvdbResponse(
              statusCode: 200,
              body: '{"data":{"token":"tok"}}',
            );
          },
        );
    await openDialog(tester, clientFactory: clientFactory);

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'my-key');
    await tester.enterText(fields.at(1), '1234');
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
    expect(logins, 1);
    expect(writes, isNotEmpty);
    expect(writes.last['apiKey'], 'my-key');
    expect(writes.last['pin'], '1234');

    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('invalid key: dialog stays open and nothing is saved',
      (tester) async {
    TheTvdbClient clientFactory() => TheTvdbClient(
          transport: (request) async => const TheTvdbResponse(
            statusCode: 401,
            body: '{"status":"failure"}',
          ),
        );
    await openDialog(tester, clientFactory: clientFactory);

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'bad-key');
    await tester.enterText(fields.at(1), '1234');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(writes, isEmpty);
  });

  testWidgets('empty key saves and closes without a login call',
      (tester) async {
    var logins = 0;
    TheTvdbClient clientFactory() => TheTvdbClient(
          transport: (request) async {
            logins++;
            return const TheTvdbResponse(statusCode: 200, body: '{}');
          },
        );
    await openDialog(tester, clientFactory: clientFactory);

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(1), '9999');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(logins, 0);
    expect(find.byType(AlertDialog), findsNothing);
    // An empty key saves via clear() (TheTvdbCredentialStore.save short-circuits
    // to clear when the key is empty), so no write happens.
    expect(writes, isEmpty);
    expect(clears, 1);
  });
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `flutter test test/thetvdb_dialog_validation_test.dart`
Expected: compile error — `showTheTvdbCredentialsDialog` not defined.

- [ ] **Step 3: Move the dialog + add validation in `lib/screens/credential_dialogs.dart`**

Move the dialog UI from `settings_screen.dart` `_editTheTvdbCredentials` (lines 955-1092) into `credential_dialogs.dart` as:

```dart
Future<bool?> showTheTvdbCredentialsDialog(
  BuildContext context, {
  required String currentKey,
  required String currentPin,
  TheTvdbClient Function()? clientFactory,
}) async {
  final keyController = TextEditingController(text: currentKey);
  final pinController = TextEditingController(text: currentPin);
  var testing = false;
  String? testError;
  var status = ApiKeyStatus.none;
  ...
}
```

Keep unchanged from the moved code:
- the `showDialog<bool>` + `StatefulBuilder` + `AlertDialog(title: const Text('TheTVDB'))` structure,
- the SingleChildScrollView + Column with desc text (`settingsTvdbDialogDesc`), key `TvTextField` (`apiKeyLabel`), pin `TvTextField` (`obscureText: true`, `settingsTvdbPinLabel`),
- the linear progress (`if (testing && status != ApiKeyStatus.verified)`) and the red `testError` text,
- the "Test connection" action exactly as today (sets `testing`, calls `client.login(apiKey:, pin:, persist: false)`, success → snackbar `settingsTvdbConnected`, failure → `testError = error.toString()`, `finally client.dispose()`),
- every `AppLocalizations.of(...)` on the dialog's own `dialogContext`/`ctx` (never the caller's context — red-screen bug),
- the 400 ms controller-dispose delay after `showDialog` returns, then return `changed`.

Changes:
- Add `suffixIcon: ApiKeyStatusIcon(status)` to the key `TvTextField` decoration.
- Add `final busy = testing || status == ApiKeyStatus.verified;` and disable all actions while busy: Test connection `onPressed: busy ? null : <existing>`, Save `onPressed: busy ? null : <new handler>`.
- Replace the Save handler with:

```dart
final key = keyController.text.trim();
final pin = pinController.text.trim();
if (key.isEmpty) {
  try {
    await TheTvdbClient.defaultCredentialStore.save(apiKey: key, pin: pin);
    TmdService.instance.refreshTheTvdbCredentials();
    if (ctx.mounted) Navigator.pop(ctx, true);
  } catch (_) {
    if (ctx.mounted) {
      setDialog(() => testError = AppLocalizations.of(ctx).settingsTvdbSaveError);
    }
  }
  return;
}
setDialog(() {
  testing = true;
  testError = null;
  status = ApiKeyStatus.loading;
});
final client = (clientFactory ?? () => TheTvdbClient())();
try {
  await client.login(apiKey: key, pin: pin, persist: false);
  if (!ctx.mounted) return;
  setDialog(() => status = ApiKeyStatus.verified);
  await TheTvdbClient.defaultCredentialStore.save(apiKey: key, pin: pin);
  TmdService.instance.refreshTheTvdbCredentials();
  await Future<void>.delayed(const Duration(milliseconds: 700));
  if (ctx.mounted) Navigator.pop(ctx, true);
} catch (error) {
  if (ctx.mounted) {
    setDialog(() {
      testing = false;
      status = ApiKeyStatus.none;
      testError = error.toString();
    });
  }
} finally {
  client.dispose();
}
```

- Add imports to `credential_dialogs.dart`: `../services/the_tvdb_client.dart`, `../services/tmdb_client.dart` (already imported for `TmdApi`), `../widgets/api_key_status_icon.dart`.

- [ ] **Step 4: Update `settings_screen.dart`**

Replace the body of `_editTheTvdbCredentials` (the whole `showDialog` block + dispose + reload, lines ~955-1092) with:

```dart
Future<void> _editTheTvdbCredentials() async {
  final changed = await showTheTvdbCredentialsDialog(
    context,
    currentKey: _theTvdbKey,
    currentPin: _theTvdbPin,
  );
  if (changed == true) await _loadTheTvdb();
}
```

Add `credential_dialogs.dart` to the imports if not already imported (it is — `showTmdbApiKeyDialog` etc. come from there).

- [ ] **Step 5: Run tests to verify they pass**

Run: `flutter test test/thetvdb_dialog_validation_test.dart test/tvdb_dialog_save_test.dart test/api_key_validation_test.dart`
Expected: all PASS.

- [ ] **Step 6: Commit**

```bash
git add lib/screens/credential_dialogs.dart lib/screens/settings_screen.dart test/thetvdb_dialog_validation_test.dart
git commit -m "feat(settings): validate TheTVDB key+PIN on save; extract the dialog for tests"
```

---

### Task 5: Full-suite verification

- [ ] **Step 1: Run analyze + the full test suite**

Run: `flutter analyze lib test && flutter test`
Expected: no analyzer issues; all tests pass (previously 2072; new count = 2072 + 4 validateKey + 1 icon + 6 TMDB dialog + 3 TheTVDB dialog = 2086).

- [ ] **Step 2: Manual spot-check on TV (Google TV / BRAVIA, adb)**

Build + install the debug APK, open Settings → Metadata → TMDB API key, enter a 32-char key: spinner, then red "Invalid API key" (or green check with a real key). The keyboard validation path itself (issue #81) is the separately-shipped IME proxy fix.
