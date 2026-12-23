import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:duanju_app/manga/manga_detail_screen.dart';
import 'package:duanju_app/manga/manga_models.dart';

void main() {
  testWidgets('summary info wraps and never inherits single-line ellipsis', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    const gallery = MangaGallery(
      gid: 123,
      token: 'abc',
      title:
          'A very long gallery title that should also wrap without ellipsis 2026',
      coverUrl: '',
      publishTime: '2026-12-23 12:34',
      uploader: 'a_very_long_uploader_name_for_wrapping_check',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: DefaultTextStyle(
          style: const TextStyle(color: Colors.white),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          child: const MangaDetailScreen(gallery: gallery),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('2026-12-23 12:34'), findsOneWidget);
    expect(
      find.text('上传者：a_very_long_uploader_name_for_wrapping_check'),
      findsOneWidget,
    );
    expect(
      find.text(
        'A very long gallery title that should also wrap without ellipsis 2026',
      ),
      findsOneWidget,
    );

    final timeText = tester.widget<Text>(
      find.text('2026-12-23 12:34'),
    );
    expect(timeText.overflow, TextOverflow.visible);
    expect(timeText.softWrap, isTrue);
    expect(timeText.maxLines, isNull);

    final ctx = tester.element(find.text('2026-12-23 12:34'));
    final effectiveDefault = DefaultTextStyle.of(ctx);
    expect(effectiveDefault.maxLines, isNull);
    expect(effectiveDefault.overflow, TextOverflow.visible);
    expect(effectiveDefault.softWrap, isTrue);
    expect(tester.takeException(), isNull);
  });
}
