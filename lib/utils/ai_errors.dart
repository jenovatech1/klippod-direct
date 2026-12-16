bool isAiRateLimitError(Object error) {
  final s = error.toString().toLowerCase();
  return s.contains('429') ||
      s.contains('rate limit') ||
      s.contains('rate_limit') ||
      s.contains('quota') ||
      s.contains('resource_exhausted') ||
      s.contains('too many requests');
}

bool isAiInvalidKeyError(Object error) {
  final s = error.toString().toLowerCase();
  return s.contains('401') ||
      s.contains('403') ||
      s.contains('invalid api key') ||
      s.contains('api key not valid') ||
      s.contains('permission_denied');
}
