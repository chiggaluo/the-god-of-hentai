import 'package:duanju_app/ui/idj/idj_source.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('导入的订阅包含全部 36 个视频片源', () async {
    final sources = await IdjCatalog.load();
    expect(sources, hasLength(36));
    for (final s in sources) {
      expect(s.id, isNotEmpty);
      expect(s.name, isNotEmpty);
      expect(s.packagePath, startsWith('packages/'));
    }
  });
}