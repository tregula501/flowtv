import 'package:flowtv/presentation/providers/app_info_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';

void _mockBuild({required String version, required String buildNumber}) {
  PackageInfo.setMockInitialValues(
    appName: 'FlowTV',
    packageName: 'io.github.tregula501.flowtv',
    version: version,
    buildNumber: buildNumber,
    buildSignature: '',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<String> readVersion() async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    return container.read(appVersionProvider.future);
  }

  test('reports the version of the built app', () async {
    _mockBuild(version: '9.8.7', buildNumber: '65');
    expect(await readVersion(), '9.8.7 (65)');
  });

  test('omits the build number when the platform has none', () async {
    _mockBuild(version: '9.8.7', buildNumber: '');
    expect(await readVersion(), '9.8.7');
  });
}
