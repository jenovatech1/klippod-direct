// Parse & classify Google Drive file links (aligned with desktop source-link.ts).

String? driveFileId(String value) {
  final url = _parseSourceUrl(value);
  if (url == null) return null;
  final host = url.host.toLowerCase();
  if (host != 'drive.google.com' &&
      host != 'docs.google.com' &&
      host != 'drive.usercontent.google.com') {
    return null;
  }
  final pathMatch = RegExp(
    r'^/file/d/([\w-]+)(?:/(?:view|edit|preview))?/?$',
  ).firstMatch(url.path);
  final id = pathMatch?.group(1) ??
      ((RegExp(r'^/(?:open|uc|download)$').hasMatch(url.path))
          ? url.queryParameters['id']
          : null);
  if (id == null) return null;
  if (!RegExp(r'^[\w-]{28,}$').hasMatch(id)) return null;
  return id;
}

bool looksLikeDriveUrl(String value) {
  final host = _parseSourceUrl(value)?.host.toLowerCase();
  if (host == null) return false;
  return host == 'drive.google.com' ||
      host == 'docs.google.com' ||
      host == 'drive.usercontent.google.com';
}

String? normalizeDriveViewUrl(String value) {
  final id = driveFileId(value);
  if (id == null) return null;
  final url = _parseSourceUrl(value)!;
  final canonical = Uri.https('drive.google.com', '/file/d/$id/view');
  final resourceKey = url.queryParameters['resourcekey'];
  if (resourceKey == null || resourceKey.isEmpty) return canonical.toString();
  return canonical.replace(queryParameters: {'resourcekey': resourceKey}).toString();
}

String driveDirectDownloadUrl(String fileId, {String? confirm}) {
  final params = <String, String>{
    'export': 'download',
    'id': fileId,
  };
  if (confirm != null && confirm.isNotEmpty) {
    params['confirm'] = confirm;
  }
  return Uri.https('drive.google.com', '/uc', params).toString();
}

Uri? _parseSourceUrl(String value) {
  final raw = value.trim();
  if (raw.isEmpty) return null;
  try {
    final withScheme = RegExp(r'^https?:\/\/', caseSensitive: false).hasMatch(raw)
        ? raw
        : 'https://$raw';
    final url = Uri.parse(withScheme);
    if (url.scheme != 'http' && url.scheme != 'https') return null;
    if (url.userInfo.isNotEmpty || url.hasPort) return null;
    return url;
  } catch (_) {
    return null;
  }
}
