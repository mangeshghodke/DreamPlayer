import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/app_localizations.dart';
import '../services/introdb_client.dart';
import '../services/opensubtitles_client.dart';
import '../services/the_tvdb_client.dart';
import '../services/tmdb_client.dart';
import '../widgets/api_key_status_icon.dart';
import '../widgets/tv_text_field.dart';

/// Credential dialogs used by [SettingsScreen].
///
/// Extracted from `settings_screen.dart` so they can be pumped directly in
/// widget tests (the OpenSubtitles one is unreachable in a test build - the
/// tile is disabled without a compile-time `OPENSUBTITLES_API_KEY`).
///
/// Every dialog here wraps its `content` in a [SingleChildScrollView]. A
/// bare `Column(mainAxisSize: MainAxisSize.min)` in `AlertDialog.content`
/// overflows the bottom of the dialog on short viewports (landscape phone)
/// and at large text scales, because the dialog caps its own content height
/// below the child's natural height.

/// OpenSubtitles sign-in box.
///
/// Returns `true` when the user signed in successfully, `false` on cancel.
Future<bool?> showOpensubtitlesSignInDialog(BuildContext context) async {
  final uCtrl = TextEditingController();
  final pCtrl = TextEditingController();
  String? err;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(builder: (ctx, setDlg) => AlertDialog(
      title: Text(AppLocalizations.of(context).settingsOpenSubtitlesSignIn),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          // TvTextField (issue #78): a bare TextField auto-opens the Leanback
          // IME on TV and traps the D-pad, so the fields cannot be used.
          TvTextField(
            controller: uCtrl,
            decoration: InputDecoration(
              labelText: AppLocalizations.of(ctx).settingsUsername,
            ),
          ),
          TvTextField(
            controller: pCtrl,
            obscureText: true,
            decoration: InputDecoration(
              labelText: AppLocalizations.of(ctx).settingsPassword,
            ),
          ),
          if (err != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(err!,
                  style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
            ),
          const SizedBox(height: 8),
          Text(
            AppLocalizations.of(context).settingsOpensubAccountHint,
            style: const TextStyle(color: Colors.white54, fontSize: 11),
          ),
        ]),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(AppLocalizations.of(context).commonCancel)),
        TextButton(
          onPressed: () async {
            try {
              await OpensubtitlesClient.instance.login(
                  username: uCtrl.text.trim(), password: pCtrl.text);
              if (ctx.mounted) Navigator.pop(ctx, true);
            } catch (e) {
              setDlg(() => err = e.toString());
            }
          },
          child: Text(AppLocalizations.of(context).settingsSignIn),
        ),
      ],
    )),
  );
  // `showDialog`'s future completes when the route is POPPED - the START of the
  // exit animation, not the end. The dialog's TextField keeps rebuilding for a
  // few more frames, so disposing immediately made that rebuild hit "A
  // TextEditingController was used after being disposed", which corrupts the
  // element tree and makes the subsequent teardown assert
  // `_dependents.isEmpty` in InheritedElement.debugDeactivated - the red screen
  // on saving a TMDB key. Same fix as the TheTVDB dialog in settings_screen.
  // Regression test: test/tvdb_dialog_save_test.dart (and its TMDB sibling).
  await Future<void>.delayed(const Duration(milliseconds: 400));
  uCtrl.dispose();
  pCtrl.dispose();
  return ok;
}

/// TMDB API-key editor.
///
/// On Save the key is verified against TMDB in the background: a spinner
/// shows in the field suffix while checking, a green check on success (key
/// saved, dialog closes shortly after); an invalid key or a failed check
/// shows a red error line and keeps the dialog open without saving.
///
/// Returns `true` when the stored key changed, `false` on cancel.
Future<bool?> showTmdbApiKeyDialog(
  BuildContext context,
  String currentKey, {
  TmdApi? api,
}) async {
  final ctrl = TextEditingController(text: currentKey);
  String? err;
  var status = ApiKeyStatus.none;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(builder: (ctx, setDlg) {
      final busy =
          status == ApiKeyStatus.loading || status == ApiKeyStatus.verified;
      return AlertDialog(
        title: Text(AppLocalizations.of(context).settingsTmdbKey),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(
              AppLocalizations.of(ctx).tmdbKeyHelp,
              style: const TextStyle(color: Colors.white54, fontSize: 12),
            ),
            const SizedBox(height: 12),
            // TvTextField (issue #78): on TV the Leanback IME opens on focus
            // for a bare TextField and the remote cannot enter or confirm the
            // key - this was "impossible to enter the TMDB API key".
            TvTextField(
              controller: ctrl,
              decoration: InputDecoration(
                labelText: AppLocalizations.of(ctx).settingsApiKeyHint,
                hintText: AppLocalizations.of(ctx).tmdbKeyHint,
                suffixIcon: ApiKeyStatusIcon(status),
              ),
            ),
            if (err != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(err!,
                    style:
                        const TextStyle(color: Colors.redAccent, fontSize: 12)),
              ),
          ]),
        ),
        actions: [
          TextButton(
              onPressed:
                  busy ? null : () => Navigator.pop(ctx, false),
              child: Text(AppLocalizations.of(context).commonCancel)),
          if (currentKey.isNotEmpty)
            TextButton(
              onPressed: busy
                  ? null
                  : () async {
                      final prefs = await SharedPreferences.getInstance();
                      await prefs.remove(TmdApi.prefsKey);
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    },
              child: Text(AppLocalizations.of(context).settingsRemove),
            ),
          TextButton(
            onPressed: busy
                ? null
                : () async {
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
                  },
            child: Text(AppLocalizations.of(context).commonSave),
          ),
        ],
      );
    }),
  );
  // `showDialog`'s future completes when the route is POPPED - the START of the
  // exit animation, not the end. The dialog's TextField keeps rebuilding for a
  // few more frames, so disposing immediately made that rebuild hit "A
  // TextEditingController was used after being disposed", which corrupts the
  // element tree and makes the subsequent teardown assert
  // `_dependents.isEmpty` in InheritedElement.debugDeactivated - the red screen
  // on saving a TMDB key. Same fix as the TheTVDB dialog in settings_screen.
  // Regression test: test/tvdb_dialog_save_test.dart (and its TMDB sibling).
  await Future<void>.delayed(const Duration(milliseconds: 400));
  ctrl.dispose();
  return ok;
}

/// TheIntroDB API-key editor (optional - the v4 API works keyless).
///
/// Returns `true` when the stored key changed, `false` on cancel.
Future<bool?> showIntroDbApiKeyDialog(BuildContext context, String currentKey) async {
  final ctrl = TextEditingController(text: currentKey);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(builder: (ctx, setDlg) => AlertDialog(
      title: Text(AppLocalizations.of(ctx).introDbKeyTitle),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(
            AppLocalizations.of(ctx).introDbKeyDesc,
            style: const TextStyle(color: Colors.white54, fontSize: 12),
          ),
          const SizedBox(height: 12),
          TvTextField(
            controller: ctrl,
            decoration: InputDecoration(
              labelText: AppLocalizations.of(ctx).apiKeyLabel,
              hintText: AppLocalizations.of(ctx).introDbKeyHint,
            ),
          ),
        ]),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(AppLocalizations.of(context).commonCancel)),
        if (currentKey.isNotEmpty)
          TextButton(
            onPressed: () async {
              await IntroDbKeyStore.save('');
              if (ctx.mounted) Navigator.pop(ctx, true);
            },
            child: Text(AppLocalizations.of(context).settingsRemove),
          ),
        TextButton(
          onPressed: () async {
            await IntroDbKeyStore.save(ctrl.text.trim());
            if (ctx.mounted) Navigator.pop(ctx, true);
          },
          child: Text(AppLocalizations.of(context).commonSave),
        ),
      ],
    )),
  );
  // Same deferred-dispose fix as the TMDB dialog above (the TextField keeps
  // rebuilding during the exit animation).
  await Future<void>.delayed(const Duration(milliseconds: 400));
  ctrl.dispose();
  return ok;
}

/// TheTVDB credentials (API key + PIN) editor.
///
/// On Save the credentials are verified with TheTVDB in the background (the
/// same `login(persist: false)` call the "Test connection" button makes,
/// which checks key AND PIN): a spinner shows in the key field suffix while
/// checking, a green check on success (credentials saved, dialog closes
/// shortly after); an invalid key/PIN shows a red error line and keeps the
/// dialog open without saving. An empty key clears the stored credentials
/// and closes without a login call.
///
/// Returns `true` when the stored credentials changed, `false` on cancel.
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
  final changed = await showDialog<bool>(
    context: context,
    // `dialogContext` is the dialog's own context. It must be used for
    // anything looked up from inside the dialog - calling
    // `AppLocalizations.of(context)` with the SCREEN's context here builds a
    // widget in the dialog subtree that depends on an InheritedElement
    // outside it, which trips `assert(_dependents.isEmpty)` in
    // `InheritedElement.debugDeactivated` when the dialog is dismissed
    // (red screen on saving a TheTVDB key).
    builder: (dialogContext) => StatefulBuilder(
      builder: (ctx, setDialog) {
        final busy = testing || status == ApiKeyStatus.verified;
        return AlertDialog(
          title: const Text('TheTVDB'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  AppLocalizations.of(dialogContext).settingsTvdbDialogDesc,
                ),
                const SizedBox(height: 12),
                TvTextField(
                  controller: keyController,
                  decoration: InputDecoration(
                    labelText: AppLocalizations.of(dialogContext).apiKeyLabel,
                    suffixIcon: ApiKeyStatusIcon(status),
                  ),
                ),
                const SizedBox(height: 8),
                TvTextField(
                  controller: pinController,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText:
                        AppLocalizations.of(dialogContext).settingsTvdbPinLabel,
                  ),
                ),
                if (testing && status != ApiKeyStatus.verified)
                  const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: LinearProgressIndicator(minHeight: 2),
                  ),
                if (testError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      testError!,
                      style:
                          const TextStyle(color: Colors.redAccent, fontSize: 12),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: busy
                  ? null
                  : () async {
                      setDialog(() {
                        testing = true;
                        testError = null;
                      });
                      final client = TheTvdbClient();
                      try {
                        await client.login(
                          apiKey: keyController.text.trim(),
                          pin: pinController.text.trim(),
                          persist: false,
                        );
                        if (ctx.mounted) {
                          setDialog(() {
                            testing = false;
                            testError = null;
                          });
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            SnackBar(
                              content: Text(
                                AppLocalizations.of(dialogContext)
                                    .settingsTvdbConnected,
                              ),
                            ),
                          );
                        }
                      } catch (error) {
                        if (ctx.mounted) {
                          setDialog(() {
                            testing = false;
                            testError = error.toString();
                          });
                        }
                      } finally {
                        client.dispose();
                      }
                    },
              child: Text(
                AppLocalizations.of(dialogContext).settingsTvdbTestConnection,
              ),
            ),
            TextButton(
              onPressed: busy
                  ? null
                  : () async {
                      final key = keyController.text.trim();
                      final pin = pinController.text.trim();
                      if (key.isEmpty) {
                        try {
                          await TheTvdbClient.defaultCredentialStore
                              .save(apiKey: key, pin: pin);
                          TmdService.instance.refreshTheTvdbCredentials();
                          if (ctx.mounted) Navigator.pop(ctx, true);
                        } catch (_) {
                          if (ctx.mounted) {
                            setDialog(() => testError =
                                AppLocalizations.of(ctx).settingsTvdbSaveError);
                          }
                        }
                        return;
                      }
                      setDialog(() {
                        testing = true;
                        testError = null;
                        status = ApiKeyStatus.loading;
                      });
                      final client =
                          (clientFactory ?? () => TheTvdbClient())();
                      try {
                        await client.login(
                          apiKey: key,
                          pin: pin,
                          persist: false,
                        );
                        if (!ctx.mounted) return;
                        setDialog(() => status = ApiKeyStatus.verified);
                        await TheTvdbClient.defaultCredentialStore
                            .save(apiKey: key, pin: pin);
                        TmdService.instance.refreshTheTvdbCredentials();
                        await Future<void>.delayed(
                            const Duration(milliseconds: 700));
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
                    },
              child: Text(AppLocalizations.of(dialogContext).commonSave),
            ),
          ],
        );
      },
    ),
  );
  // `showDialog`'s future completes when the route is POPPED - i.e. at the
  // START of the exit animation, not when it has finished. The dialog's
  // subtree (and its EditableText) therefore keeps rebuilding for a few more
  // frames. Disposing the controllers immediately made that rebuild hit
  // "A TextEditingController was used after being disposed", which corrupts
  // the element tree and makes the subsequent teardown assert
  // `_dependency.isEmpty` in InheritedElement.debugDeactivated - the red
  // screen this dialog used to show on saving a key.
  // Regression test: test/tvdb_dialog_save_test.dart
  await Future<void>.delayed(const Duration(milliseconds: 400));
  keyController.dispose();
  pinController.dispose();
  return changed;
}
