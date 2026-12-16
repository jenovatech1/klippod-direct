import 'package:flutter/material.dart';
import 'package:klippod/utils/api_key_link.dart';

const geminiApiKeysUrl = 'https://aistudio.google.com/apikey';

Future<void> openGeminiApiKeys(BuildContext context) =>
    openApiKeyLink(context, geminiApiKeysUrl);

String? normalizeYoutubeWatchUrl(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return null;
  final host = uri.host.toLowerCase();
  if (host.contains('youtu.be')) {
    final id = uri.pathSegments.isNotEmpty ? uri.pathSegments.first : null;
    if (id == null || id.isEmpty) return null;
    return 'https://www.youtube.com/watch?v=$id';
  }
  if (!host.contains('youtube.com') && !host.contains('youtube-nocookie.com')) {
    return null;
  }
  final id = uri.queryParameters['v'];
  if (id == null || id.isEmpty) return null;
  return 'https://www.youtube.com/watch?v=$id';
}
