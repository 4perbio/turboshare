import 'dart:convert';

final _pathSeparators = RegExp(r'[/\\]');
// Control characters and characters Windows forbids in file names.
final _forbidden = RegExp(r'[\x00-\x1F\x7F<>:"|?*]');
// Invisible formatting characters that can disguise an extension
// (e.g. a right-to-left override turning "photo<RLO>gpj.exe" into
// what looks like "photoexe.jpg").
bool _isInvisible(int c) =>
    c == 0x00AD ||
    c == 0x061C ||
    c == 0x180E ||
    c == 0xFEFF ||
    (c >= 0x200B && c <= 0x200F) ||
    (c >= 0x202A && c <= 0x202E) ||
    (c >= 0x2060 && c <= 0x206F) ||
    // Lone surrogates (possible via JSON escapes) are not valid names.
    (c >= 0xD800 && c <= 0xDFFF);
final _reservedWindows = RegExp(
  r'^(con|prn|aux|nul|com[0-9¹²³]|lpt[0-9¹²³]|conin\$|conout\$)$',
  caseSensitive: false,
);

/// Turns an untrusted, client-supplied file name into a safe single
/// path segment that is valid on Windows, Linux and Android.
String sanitizeFileName(String input, {int maxBytes = 180}) {
  // Only the last path segment is ever used.
  var name = input.split(_pathSeparators).last;
  name = String.fromCharCodes(name.runes.where((c) => !_isInvisible(c)));
  name = name.replaceAll(_forbidden, '_');
  name = name.trim();
  // No hidden files, no "." / "..", no trailing dots or spaces (Windows).
  name = name.replaceFirst(RegExp(r'^[.\s]+'), '');
  name = name.replaceFirst(RegExp(r'[.\s]+$'), '');
  if (name.isEmpty) name = 'file';

  var dot = name.lastIndexOf('.');
  var base = dot > 0 ? name.substring(0, dot) : name;
  var ext = dot > 0 ? name.substring(dot) : '';
  if (utf8.encode(ext).length > 32) {
    // Not a real extension; treat it as part of the name.
    base = name;
    ext = '';
  }

  // Windows reserved device names apply to the part before the first dot.
  final firstDot = base.indexOf('.');
  final stem = firstDot >= 0 ? base.substring(0, firstDot) : base;
  if (_reservedWindows.hasMatch(stem.trim())) base = '_$base';

  final budget = maxBytes - utf8.encode(ext).length;
  base = truncateUtf8(base, budget < 1 ? 1 : budget).trimRight();
  base = base.replaceFirst(RegExp(r'[.\s]+$'), '');
  if (base.isEmpty) base = 'file';
  return '$base$ext';
}

/// Truncates [s] to at most [maxBytes] UTF-8 bytes without splitting
/// a character.
String truncateUtf8(String s, int maxBytes) {
  if (utf8.encode(s).length <= maxBytes) return s;
  final out = StringBuffer();
  var used = 0;
  for (final rune in s.runes) {
    final ch = String.fromCharCode(rune);
    final len = utf8.encode(ch).length;
    if (used + len > maxBytes) break;
    out.write(ch);
    used += len;
  }
  return out.toString();
}

/// Returns `name (n).ext` for the n-th alternative of [name].
String numberedFileName(String name, int n) {
  final dot = name.lastIndexOf('.');
  if (dot > 0) {
    return '${name.substring(0, dot)} ($n)${name.substring(dot)}';
  }
  return '$name ($n)';
}

/// Short, display-safe label for a sender, derived from its User-Agent.
String describeUserAgent(String? ua) {
  if (ua == null || ua.isEmpty) return 'Unknown device';
  String os;
  if (ua.contains('iPhone')) {
    os = 'iPhone';
  } else if (ua.contains('iPad')) {
    os = 'iPad';
  } else if (ua.contains('Android')) {
    os = 'Android';
  } else if (ua.contains('Windows')) {
    os = 'Windows';
  } else if (ua.contains('Mac OS X') || ua.contains('Macintosh')) {
    os = 'Mac';
  } else if (ua.contains('CrOS')) {
    os = 'ChromeOS';
  } else if (ua.contains('Linux')) {
    os = 'Linux';
  } else {
    os = 'Unknown OS';
  }
  String browser;
  if (ua.contains('Edg/') || ua.contains('EdgA/')) {
    browser = 'Edge';
  } else if (ua.contains('SamsungBrowser')) {
    browser = 'Samsung Internet';
  } else if (ua.contains('OPR/')) {
    browser = 'Opera';
  } else if (ua.contains('Firefox/') || ua.contains('FxiOS')) {
    browser = 'Firefox';
  } else if (ua.contains('Chrome/') || ua.contains('CriOS')) {
    browser = 'Chrome';
  } else if (ua.contains('Safari/')) {
    browser = 'Safari';
  } else {
    browser = 'Browser';
  }
  return '$browser on $os';
}
