/// Parses the free-text custom-header field used in the server dialogs:
///
/// ```text
/// # everything after # is a comment
/// CF-Access-Client-Id: abc123
/// CF-Access-Client-Secret: 456def
/// ```
///
/// One `Key: Value` per line. Blank lines, `#` comments, lines without a colon
/// and keys with invalid token characters are dropped, so a stray pasted line
/// can never produce a malformed request. Values keep everything after the
/// first colon (a base64 secret contains none, but a value may).
Map<String, String> parseHttpHeaderList(String text) {
  final out = <String, String>{};
  for (final rawLine in text.split('\n')) {
    var line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    line = line.replaceFirst(RegExp(r'\s*#.*$'), '').trim();
    if (line.isEmpty) continue;
    final colon = line.indexOf(':');
    if (colon <= 0) continue;
    final key = line.substring(0, colon).trim();
    final value = line.substring(colon + 1).trim();
    if (key.isEmpty || value.isEmpty) continue;
    if (!_isValidHeaderKey(key)) continue;
    // Last one wins, so fixing a typo does not need deleting the line.
    out[key] = value;
  }
  return out;
}

/// RFC 7230 token: no spaces, separators or non-ASCII in a header name.
bool _isValidHeaderKey(String key) =>
    RegExp(r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$").hasMatch(key);

/// Renders [headers] back into the dialog's text format, one per line.
String formatHttpHeaderList(Map<String, String> headers) {
  if (headers.isEmpty) return '';
  final keys = headers.keys.toList()..sort();
  return keys.map((k) => '$k: ${headers[k]}').join('\n');
}