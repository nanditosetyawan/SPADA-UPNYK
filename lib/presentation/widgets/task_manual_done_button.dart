import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_tokens.dart';
import '../../data/models/course_item.dart';
import 'app_icon.dart';

/// Menentukan apakah tombol `Mark as done` dua arah boleh ditampilkan pada
/// sebuah item.
///
/// Secara ketat dibatasi HANYA pada tugas/kuis yang belum memiliki pengumpulan
/// resmi (`!item.isSubmitted`) dan memiliki `cmid` numerik valid sehingga tidak
/// pernah menimbulkan risiko atau kebingungan terhadap pengiriman tugas asli.
bool canShowManualDoneToggle(CourseItem item) {
  if (item.category != CourseItemCategory.task) return false;
  if (item.isSubmitted) return false;
  final cmid = int.tryParse(item.remoteCmid.trim());
  if (cmid == null || cmid <= 0) return false;
  return item.canToggleCompletion || item.itemUrl != null;
}

/// Tombol pil kompak untuk menyinkronkan checklist `Mark as done` / `Done`
/// dua arah ke SPADA (khusus tugas & deadline).
class TaskManualDoneButton extends StatelessWidget {
  const TaskManualDoneButton({
    super.key,
    required this.completed,
    required this.busy,
    required this.onPressed,
    this.completedLabel,
    this.incompleteLabel,
  });

  final bool completed;
  final bool busy;
  final VoidCallback? onPressed;
  final String? completedLabel;
  final String? incompleteLabel;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = context.l10n;
    final bgColor = completed ? p.successBg : p.surfaceCanvasButton;
    final borderColor = completed
        ? p.successFg.withValues(alpha: 0.30)
        : p.searchBorder;
    final fgColor = completed ? p.successFg : p.textPrimary;
    final iconColor = completed ? p.successFg : p.textSecondary;
    final label = completed
        ? (completedLabel ?? l10n.statusMarkedDone)
        : (incompleteLabel ?? l10n.markDone);

    return Semantics(
      button: true,
      toggled: completed,
      label: completed ? l10n.tooltipUnmarkDone : l10n.tooltipMarkDone,
      child: Material(
        color: bgColor,
        shape: StadiumBorder(
          side: BorderSide(color: borderColor, width: 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: (busy || onPressed == null)
              ? null
              : () {
                  HapticFeedback.selectionClick();
                  onPressed!();
                },
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 36),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (busy)
                    SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        color: fgColor,
                      ),
                    )
                  else
                    AppSvgIcon(
                      AppIcons.check,
                      size: 12,
                      color: iconColor,
                    ),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.caption.copyWith(
                        fontSize: 11.5,
                        height: 1.2,
                        fontWeight: FontWeight.w600,
                        color: fgColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
