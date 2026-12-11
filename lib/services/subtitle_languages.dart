// Subtitle language catalog: ISO 639-2/B three-letter codes (system, eng, fre,
// ger, ... pob for Brazilian Portuguese, zho for Chinese) with full language names
// for the UI - never raw ISO codes. The UI shows `displayName`, prefs store
// `iso639_2`, and the OpenSubtitles download path maps to the REST API's expected
// code via [openSubsCode].
//
// Chinese variants are kept distinct from generic zh (zh-cn / zh-tw), because one
// generic code cannot express both.

library;

import 'package:flutter/foundation.dart' show PlatformDispatcher;

class SubtitleLanguage {
  const SubtitleLanguage({
    required this.displayName,
    required this.iso639_2,
    required this.iso639_1,
    required this.openSubsCode,
  });

  final String displayName;
  final String iso639_2; // ISO 639-2/B 3-letter value (system, eng, fre, …)
  final String iso639_1; // ISO 639-1 2-letter (for Media3/AVPlayer track matching)
  final String openSubsCode; // REST api.opensubtitles.com `languages` param

  @override
  String toString() => '$displayName ($iso639_2)';
}

/// Full catalog. `system` stays first (the device locale), the rest
/// alphabetical by [displayName].
const List<SubtitleLanguage> subtitleLanguages = [
  SubtitleLanguage(displayName: 'System default', iso639_2: 'system', iso639_1: '', openSubsCode: ''),
  SubtitleLanguage(displayName: 'Arabic', iso639_2: 'ara', iso639_1: 'ar', openSubsCode: 'ar'),
  SubtitleLanguage(displayName: 'Bulgarian', iso639_2: 'bul', iso639_1: 'bg', openSubsCode: 'bg'),
  SubtitleLanguage(displayName: 'Catalan', iso639_2: 'cat', iso639_1: 'ca', openSubsCode: 'ca'),
  SubtitleLanguage(displayName: 'Chinese (Simplified)', iso639_2: 'zho', iso639_1: 'zh', openSubsCode: 'zh-CN'),
  SubtitleLanguage(displayName: 'Chinese (Traditional)', iso639_2: 'zht', iso639_1: 'zh', openSubsCode: 'zh-TW'),
  SubtitleLanguage(displayName: 'Croatian', iso639_2: 'hrv', iso639_1: 'hr', openSubsCode: 'hr'),
  SubtitleLanguage(displayName: 'Czech', iso639_2: 'ces', iso639_1: 'cs', openSubsCode: 'cs'),
  SubtitleLanguage(displayName: 'Danish', iso639_2: 'dan', iso639_1: 'da', openSubsCode: 'da'),
  SubtitleLanguage(displayName: 'Dutch', iso639_2: 'nld', iso639_1: 'nl', openSubsCode: 'nl'),
  SubtitleLanguage(displayName: 'English', iso639_2: 'eng', iso639_1: 'en', openSubsCode: 'en'),
  SubtitleLanguage(displayName: 'Finnish', iso639_2: 'fin', iso639_1: 'fi', openSubsCode: 'fi'),
  SubtitleLanguage(displayName: 'French', iso639_2: 'fre', iso639_1: 'fr', openSubsCode: 'fr'),
  SubtitleLanguage(displayName: 'German', iso639_2: 'ger', iso639_1: 'de', openSubsCode: 'de'),
  SubtitleLanguage(displayName: 'Greek', iso639_2: 'ell', iso639_1: 'el', openSubsCode: 'el'),
  SubtitleLanguage(displayName: 'Hebrew', iso639_2: 'heb', iso639_1: 'he', openSubsCode: 'he'),
  SubtitleLanguage(displayName: 'Hindi', iso639_2: 'hin', iso639_1: 'hi', openSubsCode: 'hi'),
  SubtitleLanguage(displayName: 'Hungarian', iso639_2: 'hun', iso639_1: 'hu', openSubsCode: 'hu'),
  SubtitleLanguage(displayName: 'Indonesian', iso639_2: 'ind', iso639_1: 'id', openSubsCode: 'id'),
  SubtitleLanguage(displayName: 'Italian', iso639_2: 'ita', iso639_1: 'it', openSubsCode: 'it'),
  SubtitleLanguage(displayName: 'Japanese', iso639_2: 'jpn', iso639_1: 'ja', openSubsCode: 'ja'),
  SubtitleLanguage(displayName: 'Korean', iso639_2: 'kor', iso639_1: 'ko', openSubsCode: 'ko'),
  SubtitleLanguage(displayName: 'Norwegian', iso639_2: 'nor', iso639_1: 'no', openSubsCode: 'no'),
  SubtitleLanguage(displayName: 'Polish', iso639_2: 'pol', iso639_1: 'pl', openSubsCode: 'pl'),
  SubtitleLanguage(displayName: 'Portuguese', iso639_2: 'por', iso639_1: 'pt', openSubsCode: 'pt'),
  SubtitleLanguage(displayName: 'Portuguese (Brazil)', iso639_2: 'pob', iso639_1: 'pt', openSubsCode: 'pt-BR'),
  SubtitleLanguage(displayName: 'Romanian', iso639_2: 'ron', iso639_1: 'ro', openSubsCode: 'ro'),
  SubtitleLanguage(displayName: 'Russian', iso639_2: 'rus', iso639_1: 'ru', openSubsCode: 'ru'),
  SubtitleLanguage(displayName: 'Serbian', iso639_2: 'srp', iso639_1: 'sr', openSubsCode: 'sr'),
  SubtitleLanguage(displayName: 'Slovenian', iso639_2: 'slv', iso639_1: 'sl', openSubsCode: 'sl'),
  SubtitleLanguage(displayName: 'Spanish', iso639_2: 'spa', iso639_1: 'es', openSubsCode: 'es'),
  SubtitleLanguage(displayName: 'Swedish', iso639_2: 'swe', iso639_1: 'sv', openSubsCode: 'sv'),
  SubtitleLanguage(displayName: 'Thai', iso639_2: 'tha', iso639_1: 'th', openSubsCode: 'th'),
  SubtitleLanguage(displayName: 'Turkish', iso639_2: 'tur', iso639_1: 'tr', openSubsCode: 'tr'),
  SubtitleLanguage(displayName: 'Ukrainian', iso639_2: 'ukr', iso639_1: 'uk', openSubsCode: 'uk'),
  SubtitleLanguage(displayName: 'Vietnamese', iso639_2: 'vie', iso639_1: 'vi', openSubsCode: 'vi'),
];

final Map<String, SubtitleLanguage> _byIso639_2 = {
  for (final l in subtitleLanguages) l.iso639_2: l,
};

SubtitleLanguage languageForIso6392(String code) {
  final key = code.trim().toLowerCase();
  return _byIso639_2[key] ?? _byIso639_2['eng']!;
}

String displayNameForIso6392(String code) => languageForIso6392(code).displayName;

/// Map a stored [iso639_2] to the OpenSubtitles `languages` query value.
/// `system` resolves to the device locale's ISO 639-1, falling back to `en`.
String openSubsCodeForIso6392(String iso639_2) {
  final key = iso639_2.trim().toLowerCase();
  if (key == 'system' || key.isEmpty) {
    try {
      final loc = PlatformDispatcher.instance.locale;
      final lc = loc.languageCode.trim().toLowerCase();
      if (lc.isNotEmpty) {
        // Direct match for region-aware codes (pt-BR).
        for (final l in subtitleLanguages) {
          if (l.iso639_1 == lc) return l.openSubsCode.isEmpty ? 'en' : l.openSubsCode;
        }
        return lc;
      }
    } catch (_) {}
    return 'en';
  }
  final entry = _byIso639_2[key];
  if (entry == null) return 'en';
  return entry.openSubsCode.isEmpty ? 'en' : entry.openSubsCode;
}

/// Track languages are ISO 639-2 (eng, fre, …) while some containers
/// use ISO 639-1 (en, fr). Accept both when matching a reading preference.
bool trackMatchesIso6392(String? trackLang, String iso639_2) {
  if (trackLang == null || trackLang.isEmpty) return false;
  final t = trackLang.trim().toLowerCase();
  final pref = languageForIso6392(iso639_2);
  if (t == pref.iso639_2.toLowerCase()) return true;
  if (pref.iso639_1.isNotEmpty && t == pref.iso639_1.toLowerCase()) return true;
  // Brazilian Portuguese special: track may be por vs pob, or pt-br vs pt.
  if (pref.iso639_2 == 'pob' && (t == 'pob' || t == 'por' || t == 'pt-br' || t == 'pt')) return true;
  if (pref.iso639_2 == 'por' && (t == 'por' || t == 'pt')) return true;
  // Chinese family: zho/zht vs zh / zh-cn / zh-tw.
  if ((pref.iso639_2 == 'zho' || pref.iso639_2 == 'zht') && t.startsWith('zh')) return true;
  return false;
}

/// Legacy migration: old DreamPlayer stored ISO 639-1 `en` under
/// `dreamplayer.prefSubLang`. Map it forward to the ISO 639-2 code.
String migrateLegacyLangCode(String raw) {
  final v = raw.trim().toLowerCase();
  if (v.isEmpty) return 'eng';
  if (_byIso639_2.containsKey(v)) return v; // already a 3-letter code
  // ISO 639-1 → ISO 639-2
  for (final l in subtitleLanguages) {
    if (l.iso639_1 == v) return l.iso639_2;
  }
  // Region-aware: pt-br → pob, zh-cn → zho
  if (v == 'pt-br' || v == 'pb') return 'pob';
  if (v == 'zh-cn') return 'zho';
  if (v == 'zh-tw') return 'zht';
  return 'eng';
}
