import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:duanju_app/ui/gal_novel/epub_service.dart';
import 'package:duanju_app/ui/jav/jav_api.dart';
import 'package:duanju_app/ui/western/western_api.dart';

void main() {
  test('EPUB 错误提示不暴露英文异常文本', () {
    final text = friendlyEpubError(FormatException('Bad ZIP file'));
    expect(text, contains('EPUB'));
    expect(text.contains('Bad ZIP'), isFalse);
  });

  test('EPUB 中文业务错误原样保留', () {
    const message = '无法解析 EPUB 压缩包，请确认文件完整后重试';
    expect(friendlyEpubError(const FormatException(message)), message);
  });

  test('JAV 网络错误转换为中文', () {
    final error = DioException(
      requestOptions: RequestOptions(path: '/'),
      type: DioExceptionType.connectionTimeout,
    );
    final text = javErrorMessage(error);
    expect(text, '请求超时，请稍后重试');
    expect(text.contains('DioException'), isFalse);
  });

  test('欧美网络错误转换为中文', () {
    final error = DioException(
      requestOptions: RequestOptions(path: '/'),
      type: DioExceptionType.connectionTimeout,
    );
    final text = westernErrorMessage(error, fallback: '加载失败，请稍后重试');
    expect(text, contains('超时'));
    expect(text.contains('DioException'), isFalse);
  });
}