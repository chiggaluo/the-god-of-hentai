import 'package:flutter/material.dart';

import '../services/translation_service.dart';

class _DescriptionPair {
  final String source;
  final String translation;

  const _DescriptionPair({
    required this.source,
    required this.translation,
  });
}

/// 作品简介 / 作品介绍：全宽翻译按钮，翻译后按句双语展示，
/// 原文在上、中文译文在下（青色区分）。翻译固定走 Google。
class TranslatableDescriptionSection extends StatefulWidget {
  final String title;
  final String description;
  final String sourceLang;
  final String translateLabel;

  const TranslatableDescriptionSection({
    super.key,
    required this.title,
    required this.description,
    this.sourceLang = 'ja',
    this.translateLabel = '翻译作品简介为中文',
  });

  @override
  State<TranslatableDescriptionSection> createState() =>
      _TranslatableDescriptionSectionState();
}

class _TranslatableDescriptionSectionState
    extends State<TranslatableDescriptionSection> {
  static const _translationColor = Color(0xFF7DE8D4);

  List<List<_DescriptionPair>>? _paragraphs;
  bool _translating = false;
  bool _showTranslation = false;
  String? _error;

  @override
  void didUpdateWidget(covariant TranslatableDescriptionSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.description != widget.description) {
      _paragraphs = null;
      _translating = false;
      _showTranslation = false;
      _error = null;
    }
  }

  List<List<String>> _splitParagraphs(String text) {
    final paragraphs = <List<String>>[];
    for (final line in text.split(RegExp(r'\r?\n'))) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final sentences = trimmed
          .split(RegExp(r'(?<=[。！？!?])\s*'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList(growable: false);
      paragraphs.add(sentences.isEmpty ? [trimmed] : sentences);
    }
    return paragraphs;
  }

  Future<void> _onTranslatePressed() async {
    if (_translating) return;
    if (_paragraphs != null) {
      setState(() => _showTranslation = !_showTranslation);
      return;
    }

    setState(() {
      _translating = true;
      _error = null;
    });

    try {
      final rawParagraphs = _splitParagraphs(widget.description);
      final flat = <String>[
        for (final paragraph in rawParagraphs) ...paragraph,
      ];
      final translations = List<String>.filled(flat.length, '');
      final service = TranslationService();
      const batchSize = 4;
      for (var i = 0; i < flat.length; i += batchSize) {
        final end = i + batchSize < flat.length ? i + batchSize : flat.length;
        await Future.wait([
          for (var j = i; j < end; j++)
            service
                .translate(
                  flat[j],
                  sourceLang: widget.sourceLang,
                  forceSource: 'google',
                )
                .then((value) => translations[j] = value),
        ]);
      }

      var cursor = 0;
      final result = <List<_DescriptionPair>>[];
      for (final paragraph in rawParagraphs) {
        final pairs = <_DescriptionPair>[];
        for (final sentence in paragraph) {
          pairs.add(
            _DescriptionPair(
              source: sentence,
              translation: translations[cursor++],
            ),
          );
        }
        result.add(pairs);
      }

      if (!mounted) return;
      setState(() {
        _paragraphs = result;
        _translating = false;
        _showTranslation = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _translating = false;
        _error = '翻译失败：$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final paragraphs = _paragraphs;
    final showBilingual = paragraphs != null && _showTranslation;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          widget.title,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          height: 48,
          child: FilledButton.tonalIcon(
            onPressed: _translating ? null : _onTranslatePressed,
            style: FilledButton.styleFrom(
              backgroundColor: theme.colorScheme.primaryContainer
                  .withValues(alpha: 0.58),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(
                  color: Colors.white.withValues(alpha: 0.16),
                ),
              ),
            ),
            icon: _translating
                ? const SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.translate_rounded, size: 20),
            label: Text(
              _translating
                  ? '正在翻译成中文…'
                  : paragraphs == null
                  ? widget.translateLabel
                  : (_showTranslation ? '收起中文翻译' : '显示中文翻译'),
              style: const TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _error!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: Container(
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(
              color: const Color(0xB3141D2E),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.12),
              ),
            ),
            child: showBilingual
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var p = 0; p < paragraphs.length; p++) ...[
                        if (p > 0) const SizedBox(height: 14),
                        for (final pair in paragraphs[p])
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  pair.source,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    height: 1.6,
                                    color: Colors.white.withValues(alpha: 0.88),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  pair.translation,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    height: 1.6,
                                    color: _translationColor,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ],
                  )
                : Text(
                    widget.description,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      height: 1.65,
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}