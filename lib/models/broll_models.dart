import 'package:flutter/foundation.dart';

enum BrollMediaType { photo, video }

enum BrollSource { pexels, local, pack, htmlMotion }

/// Persisted B-roll placement. Times are relative to the edited clip.
@immutable
class BrollItem {
  static const double minimumDurationSeconds = 0.01;

  final String id;
  final BrollMediaType mediaType;
  final BrollSource source;
  final String localPath;
  final double startSeconds;
  final double endSeconds;
  final double sourceOffsetSeconds;
  final String? label;
  final String? query;
  final String? remoteUrl;

  /// Normalized pan (-1..1) for preview/export framing.
  final double panX;
  final double panY;
  final double zoom;

  factory BrollItem({
    required String id,
    required BrollMediaType mediaType,
    required BrollSource source,
    required String localPath,
    required double startSeconds,
    required double endSeconds,
    double sourceOffsetSeconds = 0,
    String? label,
    String? query,
    String? remoteUrl,
    double panX = 0,
    double panY = 0,
    double zoom = 1,
  }) {
    final normalizedId = id.trim();
    final normalizedPath = localPath.trim();
    if (normalizedId.isEmpty) {
      throw ArgumentError.value(id, 'id', 'must not be empty');
    }
    if (normalizedPath.isEmpty) {
      throw ArgumentError.value(
        localPath,
        'localPath',
        'must point to a persisted B-roll asset',
      );
    }

    final start = _nonNegativeFinite(startSeconds);
    final rawEnd = _finiteOr(endSeconds, start + minimumDurationSeconds);
    final end = rawEnd < start + minimumDurationSeconds
        ? start + minimumDurationSeconds
        : rawEnd;

    return BrollItem._(
      id: normalizedId,
      mediaType: mediaType,
      source: source,
      localPath: normalizedPath,
      startSeconds: start,
      endSeconds: end,
      sourceOffsetSeconds: mediaType == BrollMediaType.photo
          ? 0
          : _nonNegativeFinite(sourceOffsetSeconds),
      label: _optionalText(label),
      query: _optionalText(query),
      remoteUrl: _optionalText(remoteUrl),
      panX: panX.clamp(-1.0, 1.0).toDouble(),
      panY: panY.clamp(-1.0, 1.0).toDouble(),
      zoom: zoom.clamp(0.5, 3.0).toDouble(),
    );
  }

  const BrollItem._({
    required this.id,
    required this.mediaType,
    required this.source,
    required this.localPath,
    required this.startSeconds,
    required this.endSeconds,
    required this.sourceOffsetSeconds,
    this.label,
    this.query,
    this.remoteUrl,
    this.panX = 0,
    this.panY = 0,
    this.zoom = 1,
  });

  double get durationSeconds => endSeconds - startSeconds;

  BrollItem clampToDuration(double durationSeconds) {
    final maximum = _nonNegativeFinite(durationSeconds);
    if (maximum <= 0) {
      return copyWith(startSeconds: 0, endSeconds: minimumDurationSeconds);
    }
    final start = startSeconds.clamp(0.0, maximum).toDouble();
    final end = endSeconds.clamp(
      (start + minimumDurationSeconds).clamp(0.0, maximum),
      maximum,
    );
    if (end <= start) {
      final adjustedStart = (maximum - minimumDurationSeconds)
          .clamp(0.0, maximum)
          .toDouble();
      return copyWith(startSeconds: adjustedStart, endSeconds: maximum);
    }
    return copyWith(startSeconds: start, endSeconds: end);
  }

  BrollItem copyWith({
    String? id,
    BrollMediaType? mediaType,
    BrollSource? source,
    String? localPath,
    double? startSeconds,
    double? endSeconds,
    double? sourceOffsetSeconds,
    Object? label = _noChange,
    Object? query = _noChange,
    Object? remoteUrl = _noChange,
    double? panX,
    double? panY,
    double? zoom,
  }) {
    return BrollItem(
      id: id ?? this.id,
      mediaType: mediaType ?? this.mediaType,
      source: source ?? this.source,
      localPath: localPath ?? this.localPath,
      startSeconds: startSeconds ?? this.startSeconds,
      endSeconds: endSeconds ?? this.endSeconds,
      sourceOffsetSeconds: sourceOffsetSeconds ?? this.sourceOffsetSeconds,
      label: identical(label, _noChange) ? this.label : label as String?,
      query: identical(query, _noChange) ? this.query : query as String?,
      remoteUrl: identical(remoteUrl, _noChange)
          ? this.remoteUrl
          : remoteUrl as String?,
      panX: panX ?? this.panX,
      panY: panY ?? this.panY,
      zoom: zoom ?? this.zoom,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'mediaType': mediaType.name,
    'source': source.name,
    'localPath': localPath,
    'startSeconds': startSeconds,
    'endSeconds': endSeconds,
    'sourceOffsetSeconds': sourceOffsetSeconds,
    'label': label,
    'query': query,
    'remoteUrl': remoteUrl,
    'panX': panX,
    'panY': panY,
    'zoom': zoom,
  };

  factory BrollItem.fromJson(Map<String, dynamic> json) {
    final mediaType = _enumByName(
      BrollMediaType.values,
      json['mediaType'] ?? json['type'],
    );
    final source = _enumByName(
      BrollSource.values,
      json['source'] ?? json['sourceType'],
    );
    if (mediaType == null || source == null) {
      throw const FormatException('Invalid B-roll media type or source');
    }
    return BrollItem(
      id: (json['id'] ?? '').toString(),
      mediaType: mediaType,
      source: source,
      localPath: (json['localPath'] ?? json['path'] ?? '').toString(),
      startSeconds: _readSeconds(json, 'startSeconds', 'start', 'startMs'),
      endSeconds: _readSeconds(json, 'endSeconds', 'end', 'endMs'),
      sourceOffsetSeconds: _readSeconds(
        json,
        'sourceOffsetSeconds',
        'sourceOffset',
        'sourceOffsetMs',
      ),
      label: json['label']?.toString(),
      query: json['query']?.toString(),
      remoteUrl: (json['remoteUrl'] ?? json['url'])?.toString(),
      panX: _number(json['panX']),
      panY: _number(json['panY']),
      zoom: _number(json['zoom']) <= 0 ? 1 : _number(json['zoom']),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BrollItem &&
          id == other.id &&
          mediaType == other.mediaType &&
          source == other.source &&
          localPath == other.localPath &&
          startSeconds == other.startSeconds &&
          endSeconds == other.endSeconds &&
          sourceOffsetSeconds == other.sourceOffsetSeconds &&
          label == other.label &&
          query == other.query &&
          remoteUrl == other.remoteUrl &&
          panX == other.panX &&
          panY == other.panY &&
          zoom == other.zoom;

  @override
  int get hashCode => Object.hash(
    id,
    mediaType,
    source,
    localPath,
    startSeconds,
    endSeconds,
    sourceOffsetSeconds,
    label,
    query,
    remoteUrl,
    panX,
    panY,
    zoom,
  );
}

const Object _noChange = Object();

double _number(Object? value) {
  final number = value is num ? value.toDouble() : double.tryParse('$value');
  return number ?? 0;
}

double _readSeconds(
  Map<String, dynamic> json,
  String secondsKey,
  String legacySecondsKey,
  String millisecondsKey,
) {
  if (json[secondsKey] != null) return _number(json[secondsKey]);
  if (json[legacySecondsKey] != null) {
    return _number(json[legacySecondsKey]);
  }
  return _number(json[millisecondsKey]) / 1000;
}

double _finiteOr(double value, double fallback) =>
    value.isFinite ? value : fallback;

double _nonNegativeFinite(double value) =>
    value.isFinite && value > 0 ? value : 0;

String? _optionalText(String? value) {
  final normalized = value?.trim();
  return normalized == null || normalized.isEmpty ? null : normalized;
}

T? _enumByName<T extends Enum>(List<T> values, Object? raw) {
  final name = raw?.toString();
  for (final value in values) {
    if (value.name == name) return value;
  }
  return null;
}
