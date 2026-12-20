import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_tokens.dart';
import '../../engine/webview/auto_reauth_controller.dart';
import 'soft_components.dart';

/// Lapisan penutup native selama auto-reauth berlangsung agar halaman login
/// tidak terlihat berkedip.
class ReauthOverlay extends StatelessWidget {
  const ReauthOverlay({super.key, required this.progress});

  final ValueListenable<ReauthProgress> progress;

  String _label(ReauthProgress p, AppStrings l10n) => switch (p) {
        ReauthProgress.preparing => l10n.reauthPreparing,
        ReauthProgress.filling => l10n.reauthFilling,
        ReauthProgress.submitting => l10n.reauthSubmitting,
        ReauthProgress.verifying => l10n.reauthVerifying,
        ReauthProgress.idle => '',
      };

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = context.l10n;
    return ValueListenableBuilder<ReauthProgress>(
      valueListenable: progress,
      builder: (context, value, _) {
        if (value == ReauthProgress.idle) return const SizedBox.shrink();
        return Positioned.fill(
          child: AbsorbPointer(
            child: Semantics(
              liveRegion: true,
              label: _label(value, l10n),
              child: ColoredBox(
                color: p.bgCanvas.withValues(alpha: 0.94),
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: SoftCard(
                      elevated: true,
                      backgroundColor: p.surfaceElevated,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 28,
                        vertical: 24,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(
                            color: p.accentBlueFg,
                          ),
                          const SizedBox(height: 16),
                          Text(
                            l10n.reauthOverlayTitle,
                            style: AppTextStyles.cardTitle.copyWith(
                              color: p.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _label(value, l10n),
                            style: AppTextStyles.caption.copyWith(
                              color: p.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
