import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/theme/app_tokens.dart';
import '../../engine/webview/auto_reauth_controller.dart';
import 'soft_components.dart';

/// Lapisan penutup native selama auto-reauth berlangsung agar halaman login
/// tidak terlihat berkedip.
class ReauthOverlay extends StatelessWidget {
  const ReauthOverlay({super.key, required this.progress});

  final ValueListenable<ReauthProgress> progress;

  String _label(ReauthProgress p) => switch (p) {
        ReauthProgress.preparing => 'Menyiapkan login ulang...',
        ReauthProgress.filling => 'Mengisi kredensial aman...',
        ReauthProgress.submitting => 'Masuk ke portal SPADA...',
        ReauthProgress.verifying => 'Memverifikasi sesi aktif...',
        ReauthProgress.idle => '',
      };

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ReauthProgress>(
      valueListenable: progress,
      builder: (context, value, _) {
        if (value == ReauthProgress.idle) return const SizedBox.shrink();
        return Positioned.fill(
          child: AbsorbPointer(
            child: Semantics(
              liveRegion: true,
              label: _label(value),
              child: ColoredBox(
                color: AppColors.bgCanvas.withValues(alpha: 0.94),
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: SoftCard(
                      elevated: true,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 28,
                        vertical: 24,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CircularProgressIndicator(
                            color: AppColors.accentBlue,
                          ),
                          const SizedBox(height: 16),
                          const Text(
                            'Memulihkan sesi SPADA',
                            style: AppTextStyles.cardTitle,
                          ),
                          const SizedBox(height: 4),
                          Text(_label(value), style: AppTextStyles.caption),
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
