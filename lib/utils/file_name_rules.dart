// Name and path rules for the file browser's rename / move / create-folder
// actions (quick win #20). Pure functions so the same rules hold on both
// platforms and in the native guards.

/// Why a name is not acceptable, as a small stable code the UI maps to a
/// localized message. Null when the name is usable.
///
/// The codes are the exact strings `'empty'`, `'slash'`, `'dots'`.
String? fileNameError(String name) {
  final trimmed = name.trim();
  if (trimmed.isEmpty) return 'empty';
  if (trimmed.contains('/')) return 'slash';
  if (trimmed.replaceAll(RegExp(r'[\s.]'), '').isEmpty) return 'dots';
  return null;
}

/// True when [ancestor] is a real path prefix of [path] (works for plain
/// storage paths and for the browser's synthetic `tree:<id>/...` shapes,
/// which share the `/` separator). The same path is NOT its own ancestor.
bool isAncestorPath(String ancestor, String path) {
  if (ancestor == path) return false;
  return path.startsWith('$ancestor/');
}

/// First free variation of [candidate], appending ` (2)`, ` (3)`... before
/// the extension while [exists] reports a collision. The candidate itself is
/// returned untouched when it is free, so a caller can tell "no change" from
/// "renamed".
String uniqueName(String candidate, bool Function(String) exists) {
  if (!exists(candidate)) return candidate;
  final dot = candidate.lastIndexOf('.');
  final base = dot <= 0 ? candidate : candidate.substring(0, dot);
  final ext = dot <= 0 ? '' : candidate.substring(dot);
  var index = 2;
  while (index < 1000) {
    final next = '$base ($index)$ext';
    if (!exists(next)) return next;
    index++;
  }
  return candidate;
}