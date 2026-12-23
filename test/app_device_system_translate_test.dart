import 'package:duanju_app/app_device.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final calls = <MethodCall>[];
  Object? Function(MethodCall call)? handler;

  setUp(() {
    calls.clear();
    handler = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AppDevice.channel, (call) async {
          calls.add(call);
          return handler?.call(call);
        });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AppDevice.channel, null);
  });

  test('系统翻译仅在 iOS 上调用原生通道', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(await AppDevice.systemTranslate('你好'), isFalse);
    expect(calls, isEmpty);

    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    handler = (call) => call.method == 'systemTranslate' ? true : null;
    expect(await AppDevice.systemTranslate('  你好  '), isTrue);
    expect(calls, hasLength(1));
    expect(calls.single.method, 'systemTranslate');
    expect(calls.single.arguments, {'text': '你好'});
  });

  test('空白文本不调用原生通道，原生报错时回落到 false', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(await AppDevice.systemTranslate('   '), isFalse);
    expect(calls, isEmpty);

    handler = (call) => throw PlatformException(
      code: 'system_translate_unavailable',
      message: '系统翻译需要 iOS 17.4 及以上版本',
    );
    expect(await AppDevice.systemTranslate('hello'), isFalse);
    expect(calls, hasLength(1));
  });
}