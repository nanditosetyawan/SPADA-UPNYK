import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/theme/app_tokens.dart';

double _relativeLuminance(Color c) {
  double lin(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b);
}

double _contrastRatio(Color fg, Color bg) {
  final l1 = _relativeLuminance(fg);
  final l2 = _relativeLuminance(bg);
  final lighter = math.max(l1, l2);
  final darker = math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  test('seluruh pasangan warna teks memenuhi standar WCAG AA (>= 4.5:1)', () {
    final pairs = <({String name, Color fg, Color bg})>[
      (
        name: 'textPrimary on bgCanvas',
        fg: AppColors.textPrimary,
        bg: AppColors.bgCanvas,
      ),
      (
        name: 'textPrimary on surfaceCard',
        fg: AppColors.textPrimary,
        bg: AppColors.surfaceCard,
      ),
      (
        name: 'textSecondary on bgCanvas',
        fg: AppColors.textSecondary,
        bg: AppColors.bgCanvas,
      ),
      (
        name: 'textSecondary on surfaceCard',
        fg: AppColors.textSecondary,
        bg: AppColors.surfaceCard,
      ),
      (
        name: 'textOnInput on surfaceInput',
        fg: AppColors.textOnInput,
        bg: AppColors.surfaceInput,
      ),
      (
        name: 'white on accentBlue CTA',
        fg: Colors.white,
        bg: AppColors.accentBlue,
      ),
      (name: 'success pill', fg: AppColors.successFg, bg: AppColors.successBg),
      (name: 'warning pill', fg: AppColors.warningFg, bg: AppColors.warningBg),
      (name: 'danger pill', fg: AppColors.dangerFg, bg: AppColors.dangerBg),
      (name: 'info pill', fg: AppColors.infoFg, bg: AppColors.infoBg),
    ];

    for (final p in pairs) {
      final ratio = _contrastRatio(p.fg, p.bg);
      expect(
        ratio,
        greaterThanOrEqualTo(4.5),
        reason: '${p.name} contrast=${ratio.toStringAsFixed(2)} < 4.5',
      );
    }
  });

  test('AppTheme memakai PlusJakartaSans dan latar bgCanvas', () {
    final theme = AppTheme.light();
    expect(theme.scaffoldBackgroundColor, AppColors.bgCanvas);
    expect(theme.textTheme.bodyMedium?.fontFamily, 'PlusJakartaSans');
  });
}

