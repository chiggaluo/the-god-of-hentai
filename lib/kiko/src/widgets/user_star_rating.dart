import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';

/// 用户自己的五星评分（1～5 星），用实心/空心星星直观显示分数。
class UserStarRating extends StatelessWidget {
  final int rating;
  final double size;
  final bool showLabel;
  final Color color;

  const UserStarRating({
    super.key,
    required this.rating,
    this.size = 16,
    this.showLabel = false,
    this.color = const Color(0xFFFFB300),
  });

  @override
  Widget build(BuildContext context) {
    final clamped = rating.clamp(0, 5).toInt();
    final stars = Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(
        5,
        (index) => Padding(
          padding: EdgeInsets.only(right: index == 4 ? 0 : size * 0.05),
          child: Icon(
            index < clamped ? Icons.star_rounded : Icons.star_border_rounded,
            size: size,
            color: index < clamped ? color : color.withValues(alpha: 0.5),
          ),
        ),
      ),
    );
    if (!showLabel) return stars;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        stars,
        SizedBox(width: size * 0.25),
        Text(
          S.of(context).nStars(clamped),
          style: TextStyle(
            fontSize: size * 0.72,
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
      ],
    );
  }
}