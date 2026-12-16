class SavedClipChannel {
  const SavedClipChannel({
    required this.id,
    required this.url,
    required this.title,
    this.handle,
    this.thumbnail,
    this.channelId,
    required this.addedAt,
  });

  final String id;
  final String url;
  final String title;
  final String? handle;
  final String? thumbnail;
  final String? channelId;
  final int addedAt;

  Map<String, dynamic> toJson() => {
        'id': id,
        'url': url,
        'title': title,
        if (handle != null) 'handle': handle,
        if (thumbnail != null) 'thumbnail': thumbnail,
        if (channelId != null) 'channelId': channelId,
        'addedAt': addedAt,
      };

  factory SavedClipChannel.fromJson(Map<String, dynamic> json) {
    return SavedClipChannel(
      id: json['id'] as String,
      url: json['url'] as String,
      title: json['title'] as String? ?? 'YouTube',
      handle: json['handle'] as String?,
      thumbnail: json['thumbnail'] as String?,
      channelId: json['channelId'] as String?,
      addedAt: json['addedAt'] as int? ?? 0,
    );
  }
}

class ChannelVideoItem {
  const ChannelVideoItem({
    required this.id,
    required this.url,
    required this.title,
    required this.channel,
    this.durationSec,
    this.thumbnail,
    this.viewCount,
    this.publishedAt,
  });

  final String id;
  final String url;
  final String title;
  final String channel;
  final int? durationSec;
  final String? thumbnail;
  final int? viewCount;
  final int? publishedAt;

  Map<String, dynamic> toJson() => {
        'id': id,
        'url': url,
        'title': title,
        'channel': channel,
        if (durationSec != null) 'durationSec': durationSec,
        if (thumbnail != null) 'thumbnail': thumbnail,
        if (viewCount != null) 'viewCount': viewCount,
        if (publishedAt != null) 'publishedAt': publishedAt,
      };

  factory ChannelVideoItem.fromJson(Map<String, dynamic> json) {
    return ChannelVideoItem(
      id: json['id'] as String? ?? '',
      url: json['url'] as String? ?? '',
      title: json['title'] as String? ?? '',
      channel: json['channel'] as String? ?? '',
      durationSec: json['durationSec'] as int?,
      thumbnail: json['thumbnail'] as String?,
      viewCount: json['viewCount'] as int?,
      publishedAt: json['publishedAt'] as int?,
    );
  }
}
