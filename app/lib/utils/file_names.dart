// Pure helpers for the download filename (v0.5 APK fix). No Flutter
// imports, so they are unit-testable with plain `flutter test`.
//
// The server stores uploads as `<12-hex-uuid>_<original-name>` and
// the message carries the original name as `file_name`. The file
// must be saved under the ORIGINAL name — an APK saved as
// `a1b2c3d4e5f6_MasihMessenger.apk` cannot be installed by name and
// confuses the user; `MasihMessenger.apk` can.

/// Strip anything that could escape the temp dir: path separators
/// and `..` segments. Never trust a server- or user-supplied name
/// for a path — take only the last segment, and fall back to a
/// plain `file` when nothing usable is left.
String sanitizeFileName(String name) {
  final last = name.split(RegExp(r'[/\\]')).last.trim();
  if (last.isEmpty || last == '.' || last == '..') return 'file';
  return last;
}

/// The uuid prefix the server puts on stored names:
/// exactly 12 lowercase hex chars + underscore.
final _uuidPrefix = RegExp(r'^[0-9a-f]{12}_');

/// Drop the server's uuid prefix from a stored basename
/// (`a1b2c3d4e5f6_MasihMessenger.apk` → `MasihMessenger.apk`).
/// Names without the prefix pass through unchanged.
String stripUuidPrefix(String storedName) =>
    storedName.replaceFirst(_uuidPrefix, '');

/// The name a downloaded message file is saved under, in priority
/// order:
/// 1. `fileName` — the server's `file_name` (v0.5, the original
///    name the sender uploaded).
/// 2. For file messages, `content` — file messages carry the
///    filename as content (v0.3), so old (pre-v0.5) messages still
///    keep their real name.
/// 3. The stored basename from `mediaUrl`, uuid prefix stripped.
/// The result is always sanitized (see [sanitizeFileName]).
String deriveDownloadName({
  String? fileName,
  String? content,
  String? messageType,
  String? mediaUrl,
}) {
  String? raw;
  if (fileName != null && fileName.trim().isNotEmpty) {
    raw = fileName;
  } else if (messageType == 'file' &&
      content != null &&
      content.trim().isNotEmpty) {
    raw = content;
  } else if (mediaUrl != null && mediaUrl.isNotEmpty) {
    raw = stripUuidPrefix(mediaUrl.split('/').last);
  }
  if (raw == null || raw.trim().isEmpty) return 'file';
  return sanitizeFileName(raw);
}

/// True when the (already sanitized) name is an Android package.
bool isApkName(String name) => name.toLowerCase().endsWith('.apk');
