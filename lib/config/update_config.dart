/// Saluran update KHUSUS KlipPod Direct.
///
/// JANGAN publish ke Releases source repo `jenovatech1/klippod-direct`
/// (dulu `yt-downloader`) — itu masih dipakai redirect update user gratis lama.
class UpdateConfig {
  static const githubOwner = 'jenovatech1';
  static const githubRepo = 'klippod-direct-releases';

  static const latestJsonUrl =
      'https://github.com/$githubOwner/$githubRepo/releases/latest/download/latest.json';
}
