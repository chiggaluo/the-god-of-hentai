import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:duanju_app/kiko/src/providers/work_card_display_provider.dart';

void main() {
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });

  test('手机端默认每行 2 列，桌面端默认每行 4 列', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(defaultWorkCardGridColumns(), 2);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(defaultWorkCardGridColumns(), 2);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(defaultWorkCardGridColumns(), 4);
  });

  test('手机端旧默认值 4 自动迁移为 2，用户自定义值保留', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(resolveWorkCardGridColumns(savedColumns: null), 2);
    expect(resolveWorkCardGridColumns(savedColumns: 4, customized: false), 2);
    expect(resolveWorkCardGridColumns(savedColumns: 4, customized: true), 4);
    expect(resolveWorkCardGridColumns(savedColumns: 3, customized: false), 3);
  });

  test('桌面端列数设置不受手机默认值影响', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(resolveWorkCardGridColumns(savedColumns: null), 4);
    expect(resolveWorkCardGridColumns(savedColumns: 3), 3);
    expect(resolveWorkCardGridColumns(savedColumns: 4), 4);
  });
}
