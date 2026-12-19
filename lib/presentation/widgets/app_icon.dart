import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../core/theme/app_tokens.dart';

/// Indeks aset SVG Coolicons 5.5.0 Round (`assets/icons/`).
abstract final class AppIcons {
  static const String _dir = 'assets/icons';

  // Floating Dynamic Island Navbar
  static const String navHomeOutline = '$_dir/nav_home_outline.svg';
  static const String navHomeFill = '$_dir/nav_home_fill.svg';
  static const String navAttendanceOutline = '$_dir/nav_attendance_outline.svg';
  static const String navAttendanceFill = '$_dir/nav_attendance_fill.svg';
  static const String navServicesOutline = '$_dir/nav_services_outline.svg';
  static const String navServicesFill = '$_dir/nav_services_fill.svg';
  static const String navProfileOutline = '$_dir/nav_profile_outline.svg';
  static const String navProfileFill = '$_dir/nav_profile_fill.svg';
  static const String navLoginOutline = '$_dir/nav_login_outline.svg';
  static const String navLoginFill = '$_dir/nav_login_fill.svg';

  // Lencana filled lembut
  static const String assignment = '$_dir/ic_assignment.svg';
  static const String assignmentDone = '$_dir/ic_assignment_done.svg';
  static const String attendance = '$_dir/ic_attendance.svg';
  static const String award = '$_dir/ic_award.svg';
  static const String battery = '$_dir/ic_battery.svg';
  static const String bell = '$_dir/ic_bell.svg';
  static const String bellOff = '$_dir/ic_bell_off.svg';
  static const String bellRing = '$_dir/ic_bell_ring.svg';
  static const String bolt = '$_dir/ic_bolt.svg';
  static const String book = '$_dir/ic_book.svg';
  static const String bookOpen = '$_dir/ic_book_open.svg';
  static const String checkCircle = '$_dir/ic_check_circle.svg';
  static const String circleClose = '$_dir/ic_circle_close.svg';
  static const String clock = '$_dir/ic_clock.svg';
  static const String cpu = '$_dir/ic_cpu.svg';
  static const String document = '$_dir/ic_document.svg';
  static const String feedback = '$_dir/ic_feedback.svg';
  static const String fileShield = '$_dir/ic_file_shield.svg';
  static const String github = '$_dir/ic_github.svg';
  static const String globe = '$_dir/ic_globe.svg';
  static const String info = '$_dir/ic_info.svg';
  static const String key = '$_dir/ic_key.svg';
  static const String lock = '$_dir/ic_lock.svg';
  static const String log = '$_dir/ic_log.svg';
  static const String mobile = '$_dir/ic_mobile.svg';
  static const String music = '$_dir/ic_music.svg';
  static const String quiz = '$_dir/ic_quiz.svg';
  static const String shield = '$_dir/ic_shield.svg';
  static const String shieldCheck = '$_dir/ic_shield_check.svg';
  static const String shieldLock = '$_dir/ic_shield_lock.svg';
  static const String shieldPlain = '$_dir/ic_shield_plain.svg';
  static const String sound = '$_dir/ic_sound.svg';
  static const String timer = '$_dir/ic_timer.svg';
  static const String warning = '$_dir/ic_warning.svg';
  static const String wavyCheck = '$_dir/ic_wavy_check.svg';

  // Utilitas outline
  static const String back = '$_dir/ic_back.svg';
  static const String bellOutline = '$_dir/ic_bell_outline.svg';
  static const String chatOff = '$_dir/ic_chat_off.svg';
  static const String chatWarning = '$_dir/ic_chat_warning.svg';
  static const String check = '$_dir/ic_check.svg';
  static const String checkLarge = '$_dir/ic_check_large.svg';
  static const String chevronRight = '$_dir/ic_chevron_right.svg';
  static const String circleCheckOutline = '$_dir/ic_circle_check_outline.svg';
  static const String close = '$_dir/ic_close.svg';
  static const String edit = '$_dir/ic_edit.svg';
  static const String external = '$_dir/ic_external.svg';
  static const String eye = '$_dir/ic_eye.svg';
  static const String eyeOff = '$_dir/ic_eye_off.svg';
  static const String filter = '$_dir/ic_filter.svg';
  static const String fingerprint = '$_dir/ic_fingerprint.svg';
  static const String logout = '$_dir/ic_logout.svg';
  static const String mic = '$_dir/ic_mic.svg';
  static const String micFill = '$_dir/ic_mic_fill.svg';
  static const String more = '$_dir/ic_more.svg';
  static const String pause = '$_dir/ic_pause.svg';
  static const String play = '$_dir/ic_play.svg';
  static const String plus = '$_dir/ic_plus.svg';
  static const String search = '$_dir/ic_search.svg';
  static const String settings = '$_dir/ic_settings.svg';
  static const String sortAsc = '$_dir/ic_sort_asc.svg';
  static const String sortAz = '$_dir/ic_sort_az.svg';
  static const String sortDesc = '$_dir/ic_sort_desc.svg';
  static const String sortZa = '$_dir/ic_sort_za.svg';
  static const String sun = '$_dir/ic_sun.svg';
  static const String moon = '$_dir/ic_moon.svg';
  static const String sync = '$_dir/ic_sync.svg';
  static const String trash = '$_dir/ic_trash.svg';
  static const String undo = '$_dir/ic_undo.svg';
  static const String userAvatar = '$_dir/ic_user_avatar.svg';
  static const String usersGroup = '$_dir/ic_users_group.svg';
  static const String wifi = '$_dir/ic_wifi.svg';
}

/// Pembungkus SVG seragam yang mewarnai `currentColor` secara bersih.
class AppSvgIcon extends StatelessWidget {
  const AppSvgIcon(
    this.asset, {
    super.key,
    this.size = 20,
    this.color,
    this.semanticLabel,
  });

  final String asset;
  final double size;
  final Color? color;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final resolvedColor = color ??
        IconTheme.of(context).color ??
        Theme.of(context).colorScheme.onSurface;
    return SvgPicture.asset(
      asset,
      width: size,
      height: size,
      semanticsLabel: semanticLabel,
      excludeFromSemantics: semanticLabel == null,
      colorFilter: ColorFilter.mode(resolvedColor, BlendMode.srcIn),
    );
  }
}

/// Lencana lingkaran warna solid dengan ikon putih bersih (`design.md` 6B/6C/6E).
class CategoryBadge extends StatelessWidget {
  const CategoryBadge({
    super.key,
    required this.icon,
    required this.color,
    this.size = 38,
    this.iconSize = 18,
  });

  final String icon;
  final Color color;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final badgeColor = p.resolveBadgeColor(color);
    // Pastikan ikon di atas lencana pastel mode gelap tetap kontras >= 4.5:1.
    final iconColor = (p.isDark && badgeColor.computeLuminance() > 0.20)
        ? const Color(0xFF0D1117)
        : Colors.white;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: badgeColor,
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: AppSvgIcon(
        icon,
        size: iconSize,
        color: iconColor,
      ),
    );
  }
}

