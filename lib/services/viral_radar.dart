import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/youtube_channel.dart';

typedef RadarHit = ({
  ChannelVideoItem video,
  double perHour,
  double ratio,
  bool measured,
});

List<ChannelVideoItem> feedVideos(String text, String channel) {
  final doc = XmlDocument.parse(text);
  final out = <ChannelVideoItem>[];
  for (final e in doc.findAllElements('entry')) {
    final id = e.getElement('yt:videoId')?.innerText;
    final views = int.tryParse(
      e
              .findAllElements('media:statistics')
              .firstOrNull
              ?.getAttribute('views') ??
          '',
    );
    final date = DateTime.tryParse(e.getElement('published')?.innerText ?? '');
    if (id == null ||
        !RegExp(r'^[a-zA-Z0-9_-]{11}$').hasMatch(id) ||
        date == null ||
        views == null) {
      continue;
    }
    out.add(
      ChannelVideoItem(
        id: id,
        title: e.getElement('title')?.innerText ?? channel,
        channel: channel,
        url: 'https://www.youtube.com/watch?v=$id',
        thumbnail: 'https://i.ytimg.com/vi/$id/mqdefault.jpg',
        viewCount: views,
        publishedAt: date.millisecondsSinceEpoch,
      ),
    );
  }
  return out;
}

List<RadarHit> rankVideos(
  List<ChannelVideoItem> videos,
  int now,
  Map<String, dynamic> previous,
) {
  final averages = <String, double>{}, rates = <String, double>{};
  final hours = (now - (previous['time'] as int? ?? now)) / 3600000;
  for (final v in videos) {
    if (v.viewCount == null || v.publishedAt == null || v.publishedAt! >= now) {
      continue;
    }
    final age = (now - v.publishedAt!) / 3600000;
    averages[v.id] = v.viewCount! / age.clamp(.5, double.infinity);
    final old = previous[v.id];
    if (hours >= .5 && hours <= 168 && old is int && v.viewCount! >= old) {
      rates[v.id] = (v.viewCount! - old) / hours;
    }
  }
  final hits = <RadarHit>[];
  for (final v in videos) {
    if (!averages.containsKey(v.id)) continue;
    final measured = rates.containsKey(v.id) && rates.length >= 4;
    final src = measured ? rates : averages;
    final others = [
      for (final e in src.entries)
        if (e.key != v.id) e.value,
    ]..sort();
    final baseline = others.length < 3
        ? 0
        : (others[(others.length - 1) ~/ 2] + others[others.length ~/ 2]) / 2;
    final speed = src[v.id]!;
    hits.add((
      video: v,
      perHour: speed,
      ratio: baseline > 0 ? speed / baseline : 0.0,
      measured: measured,
    ));
  }
  hits.sort((a, b) => b.ratio.compareTo(a.ratio));
  return hits;
}

class ViralRadar {
  final client = http.Client();

  void close() {
    client.close();
  }

  Future<List<RadarHit>> scan(SavedClipChannel channel) async {
    final id = channel.channelId;
    if (id == null) return [];
    final response = await client
        .get(
          Uri.https('www.youtube.com', '/feeds/videos.xml', {'channel_id': id}),
        )
        .timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) {
      throw const FormatException('Feed tidak tersedia');
    }
    final videos = feedVideos(utf8.decode(response.bodyBytes), channel.title);
    if (videos.isEmpty) return [];
    final store = await SharedPreferences.getInstance();
    final key = 'radar.v1.$id';
    final now = DateTime.now().millisecondsSinceEpoch;
    final last =
        jsonDecode(store.getString(key) ?? '{}') as Map<String, dynamic>;
    final elapsed = now - (last['time'] as int? ?? 0);
    final previous = elapsed < 1800000
        ? last['prior'] as Map<String, dynamic>? ?? {}
        : last;
    if (elapsed >= 1800000) {
      await store.setString(
        key,
        jsonEncode({
          'time': now,
          for (final v in videos) v.id: v.viewCount,
          'prior': {...last}..remove('prior'),
        }),
      );
    }
    return rankVideos(videos, now, previous);
  }
}
