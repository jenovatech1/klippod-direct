import 'package:flutter_secure_storage/flutter_secure_storage.dart';

enum SocialPostProviderId { none, uploadPost, zernio }

class SocialPostSettings {
  final SocialPostProviderId provider;
  final String uploadPostApiKey;
  final String uploadPostProfile;
  final String zernioApiKey;

  const SocialPostSettings({
    this.provider = SocialPostProviderId.none,
    this.uploadPostApiKey = '',
    this.uploadPostProfile = '',
    this.zernioApiKey = '',
  });

  SocialPostSettings copyWith({
    SocialPostProviderId? provider,
    String? uploadPostApiKey,
    String? uploadPostProfile,
    String? zernioApiKey,
  }) {
    return SocialPostSettings(
      provider: provider ?? this.provider,
      uploadPostApiKey: uploadPostApiKey ?? this.uploadPostApiKey,
      uploadPostProfile: uploadPostProfile ?? this.uploadPostProfile,
      zernioApiKey: zernioApiKey ?? this.zernioApiKey,
    );
  }
}

class SocialPrefs {
  static const _androidOptions = AndroidOptions(
    encryptedSharedPreferences: true,
  );
  static const _storage = FlutterSecureStorage();

  Future<SocialPostSettings> load() async {
    try {
      final provider = await _storage.read(
        key: 'social_provider',
        aOptions: _androidOptions,
      );
      final uploadKey = await _storage.read(
        key: 'upload_post_key',
        aOptions: _androidOptions,
      );
      final profile = await _storage.read(
        key: 'upload_post_profile',
        aOptions: _androidOptions,
      );
      final zernio = await _storage.read(
        key: 'zernio_key',
        aOptions: _androidOptions,
      );
      return SocialPostSettings(
        provider: switch (provider) {
          'upload-post' || 'uploadPost' => SocialPostProviderId.uploadPost,
          'zernio' => SocialPostProviderId.zernio,
          _ => SocialPostProviderId.none,
        },
        uploadPostApiKey: uploadKey ?? '',
        uploadPostProfile: profile ?? '',
        zernioApiKey: zernio ?? '',
      );
    } catch (_) {
      return const SocialPostSettings();
    }
  }

  Future<void> save(SocialPostSettings settings) async {
    await _storage.write(
      key: 'social_provider',
      value: switch (settings.provider) {
        SocialPostProviderId.uploadPost => 'upload-post',
        SocialPostProviderId.zernio => 'zernio',
        SocialPostProviderId.none => 'none',
      },
      aOptions: _androidOptions,
    );
    await _storage.write(
      key: 'upload_post_key',
      value: settings.uploadPostApiKey,
      aOptions: _androidOptions,
    );
    await _storage.write(
      key: 'upload_post_profile',
      value: settings.uploadPostProfile,
      aOptions: _androidOptions,
    );
    await _storage.write(
      key: 'zernio_key',
      value: settings.zernioApiKey,
      aOptions: _androidOptions,
    );
  }
}
