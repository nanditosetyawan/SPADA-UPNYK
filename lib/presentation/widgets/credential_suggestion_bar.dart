import 'package:flutter/material.dart';

import '../../core/theme/app_tokens.dart';
import 'app_icon.dart';

/// Bilah saran pengisian kredensial (halaman login) dan prompt simpan
/// username/password setelah login manual berhasil.
class CredentialSuggestionBar extends StatelessWidget {
  const CredentialSuggestionBar({
    super.key,
    required this.siteName,
    this.showSavePrompt = false,
    this.pendingUsername,
    this.isUpdatingExisting = false,
    this.showSuggestion = false,
    this.savedUsername,
    this.hasOtherAccounts = false,
    this.onSave,
    this.onDismissSave,
    this.onFillOnly,
    this.onFillAndSubmit,
    this.onPickFromVault,
    this.onDismissSuggestion,
  });

  final String siteName;
  final bool showSavePrompt;
  final String? pendingUsername;
  final bool isUpdatingExisting;

  final bool showSuggestion;
  final String? savedUsername;
  final bool hasOtherAccounts;

  final VoidCallback? onSave;
  final VoidCallback? onDismissSave;
  final VoidCallback? onFillOnly;
  final VoidCallback? onFillAndSubmit;
  final VoidCallback? onPickFromVault;
  final VoidCallback? onDismissSuggestion;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    if (!showSavePrompt && !showSuggestion) return const SizedBox.shrink();

    if (showSavePrompt && pendingUsername != null) {
      return Container(
        decoration: BoxDecoration(
          color: p.surfaceElevated,
          border: p.isDark
              ? Border(top: BorderSide(color: p.borderSubtle))
              : null,
          boxShadow: p.elevatedCardShadow,
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                CategoryBadge(
                  icon: AppIcons.key,
                  color: p.accentBlue,
                  size: 36,
                  iconSize: 17,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        isUpdatingExisting
                            ? 'Perbarui kata sandi $siteName?'
                            : 'Simpan login untuk $siteName?',
                        style: AppTextStyles.cardTitle.copyWith(
                          fontSize: 14,
                          color: p.textPrimary,
                        ),
                      ),
                      Text(
                        'Akun: $pendingUsername · Disimpan terenkripsi',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.caption.copyWith(
                          color: p.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: onDismissSave,
                  child: const Text('Jangan'),
                ),
                FilledButton(
                  onPressed: onSave,
                  child: const Text('Simpan'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: p.surfaceElevated,
        border: p.isDark
            ? Border(top: BorderSide(color: p.borderSubtle))
            : null,
        boxShadow: p.elevatedCardShadow,
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              CategoryBadge(
                icon: AppIcons.lock,
                color: p.accentOrange,
                size: 32,
                iconSize: 15,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: savedUsername != null
                    ? SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            ActionChip(
                              backgroundColor: p.surfaceInput,
                              side: BorderSide.none,
                              avatar: AppSvgIcon(
                                AppIcons.navProfileOutline,
                                size: 15,
                                color: p.textPrimary,
                              ),
                              label: Text(
                                'Isi: $savedUsername',
                                style: TextStyle(color: p.textPrimary),
                              ),
                              onPressed: onFillOnly,
                            ),
                            const SizedBox(width: 8),
                            FilledButton(
                              onPressed: onFillAndSubmit,
                              child: const Text('Isi & Masuk'),
                            ),
                            if (hasOtherAccounts) ...[
                              const SizedBox(width: 6),
                              TextButton(
                                onPressed: onPickFromVault,
                                child: const Text('Akun lain'),
                              ),
                            ],
                          ],
                        ),
                      )
                    : Row(
                        children: [
                          Expanded(
                            child: Text(
                              hasOtherAccounts
                                  ? 'Belum ada login tersimpan untuk akun ini.'
                                  : 'Masuk sekali, tanpa login ulang',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyles.caption.copyWith(
                                color: p.textSecondary,
                              ),
                            ),
                          ),
                          if (hasOtherAccounts)
                            FilledButton.tonal(
                              onPressed: onPickFromVault,
                              child: const Text('Pilih akun'),
                            ),
                        ],
                      ),
              ),
              IconButton(
                tooltip: 'Tutup saran',
                icon: AppSvgIcon(
                  AppIcons.close,
                  size: 18,
                  color: p.textSecondary,
                ),
                onPressed: onDismissSuggestion,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
