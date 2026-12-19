import 'package:pillxai_api_client/api.dart';

void main() {
  final release = AndroidRelease(
    versionCode: 42,
    versionName: '1.2.3',
    packageName: 'com.pillxai.pillxai_client',
    sha256: 'a' * 64,
    sizeBytes: 128,
    minAndroidSdk: 24,
    abis: ['arm64-v8a'],
    minApi: 1,
    maxApi: 1,
    notes: 'Test package',
  );
  if (AndroidRelease.fromJson(release.toJson()) != release) {
    throw StateError('Android update metadata lost in the generated Dart SDK');
  }
}
