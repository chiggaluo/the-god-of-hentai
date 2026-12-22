import 'package:duanju_app/ui/gal_novel/epub_audio_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    EpubAudioSettings.resetForTest();
  });

  test('EPUB 音频倍速默认 1.0x，并可持久化保存', () async {
    await EpubAudioSettings.ensureLoaded();
    expect(EpubAudioSettings.speed.value, 1.0);

    await EpubAudioSettings.setSpeed(1.25);
    expect(EpubAudioSettings.speed.value, 1.25);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getDouble(EpubAudioSettings.prefsKey), 1.25);

    await EpubAudioSettings.setSpeed(2.0);
    expect(EpubAudioSettings.speed.value, 2.0);
    expect(prefs.getDouble(EpubAudioSettings.prefsKey), 2.0);
  });

  test('EPUB 音频倍速只接受预设档位，非法值回退到 1.0x', () async {
    expect(EpubAudioSettings.speeds, [1.0, 1.25, 1.5, 1.75, 2.0]);
    expect(EpubAudioSettings.normalize(1.5), 1.5);
    expect(EpubAudioSettings.normalize(3.0), 1.0);
    expect(EpubAudioSettings.normalize(null), 1.0);
  });

  test('EPUB 音频倍速标签格式正确', () {
    expect(EpubAudioSettings.label(1.0), '1.0×');
    expect(EpubAudioSettings.label(1.25), '1.25×');
    expect(EpubAudioSettings.label(1.5), '1.5×');
    expect(EpubAudioSettings.label(1.75), '1.75×');
    expect(EpubAudioSettings.label(2.0), '2.0×');
  });

  test('启动时从本机偏好恢复已保存的 EPUB 倍速', () async {
    SharedPreferences.setMockInitialValues({
      EpubAudioSettings.prefsKey: 1.5,
    });
    EpubAudioSettings.resetForTest();
    await EpubAudioSettings.ensureLoaded();
    expect(EpubAudioSettings.speed.value, 1.5);
  });
}