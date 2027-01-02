# API key validation on save (TMDB + TheTVDB) — design

Date: 2027-01-02

## Intent

Today both key dialogs save whatever the user typed and close (TMDB checks
only that the key is 32 characters; TheTVDB has a separate "Test connection"
button most users never press). A wrong key is only discovered later, when
metadata/artwork fetching silently fails (issue #81 asked for exactly this:
verify a key once entered and make it do its job).

On Save, verify the key in the background: loading indicator, then a green
check next to the field on success; an error stays in the dialog and nothing
is saved.

## Scope

- TMDB API key dialog (`showTmdbApiKeyDialog`, lib/screens/credential_dialogs.dart)
- TheTVDB credentials dialog (`_editTheTvdbCredentials`, lib/screens/settings_screen.dart)

Non-goals: TheIntroDB key, external metadata provider key, OpenSubtitles
sign-in, SIMKL.

## Flow

### TMDB dialog
- Save tapped:
  - empty key → remove key + close (no validation, unchanged today)
  - non-empty and length != 32 → existing `tmdbKeyInvalid` error (unchanged)
  - otherwise → `verifying` state: buttons disabled, spinner in the key
    field's suffix; call `TmdApi.validateKey(key)` (`GET /configuration?api_key=…`)
  - valid (200) → green ✓ in the field suffix → save key → close after ~700ms
  - invalid (401) → red "Invalid API key" line under the field; dialog stays
    open, key NOT saved
  - network/other error → red "Couldn't verify — check your connection"; not saved

### TheTVDB dialog
- Save tapped:
  - empty key → save + close (no validation, unchanged today)
  - otherwise → existing `testing` state (buttons disabled, progress) with a
    spinner in the key field; validate with `TheTvdbClient.login(apiKey,
    pin, persist: false)` — the same call the existing "Test connection"
    button uses, so both key and PIN are verified in one step
  - valid → green ✓ → save credentials + refresh + close after ~700ms
  - invalid → red error line from the client; dialog stays open, not saved
- The existing "Test connection" button stays as-is.

## Implementation notes

- Shared suffix widget (lib/widgets/api_key_status_icon.dart): renders
  nothing / small spinner / green check (Icons.check_circle, greenAccent),
  used as `suffixIcon` on the relevant `TvTextField`.
- TMDB validation lives on `TmdApi` (`Future<bool> validateKey(String key)`),
  going through the existing `TmdTransport` seam so it is unit-testable
  without network: 200 → true; 401 → false (TmdException); other statuses /
  transport errors propagate as errors so the dialog shows the connection
  message.
- TMDB dialog gains an optional `TmdApi? api` parameter (test seam) —
  widget tests inject a transport-backed instance.
- TheTVDB dialog is inline in settings_screen. Extract it to a public
  `showTheTvdbCredentialsDialog(context, currentKey, currentPin)` in
  credential_dialogs.dart so a widget test can pump it directly (same reason
  the OpenSubtitles/TMDB dialogs were extracted there earlier).
- New localized strings (all 5 ARB locales + `flutter gen-l10n`):
  - `apiKeyInvalid` — "Invalid API key"
  - `apiKeyVerifyFailed` — "Couldn't verify — check your connection"
- Validation is async/non-blocking; D-pad focus stays TV-safe; the dialog
  keeps its existing controller-dispose delay on close.

## Tests

- `TmdApi.validateKey` unit tests through the transport seam: 200 valid,
  401 invalid, 500/network error surfaces an error.
- Widget tests for the TMDB dialog: valid flow (spinner → ✓ → saved → closed),
  invalid flow (error shown, dialog stays, key not saved), empty key removes.
- Widget tests for the TheTVDB dialog: valid (login called with the fields,
  saved, closed), invalid (error, stays open, not saved).
