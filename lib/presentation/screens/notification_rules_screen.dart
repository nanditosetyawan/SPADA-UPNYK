import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/notification_channels.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/security/log_sanitizer.dart';
import '../../core/theme/app_tokens.dart';
import '../../data/models/notification_rule.dart';
import '../../data/models/site_profile.dart';
import '../../data/repositories/notification_rule_repository.dart';
import '../../engine/notifications/local_notification_service.dart';
import '../providers/academic_provider.dart';
import '../providers/app_providers.dart';
import '../widgets/app_icon.dart';
import '../widgets/soft_components.dart';
import '../widgets/sound_picker_sheet.dart';

/// Manajemen aturan kata kunci dan kanal audio per situs.
class NotificationRulesScreen extends ConsumerStatefulWidget {
  const NotificationRulesScreen({super.key, required this.site});

  final SiteProfile site;

  @override
  ConsumerState<NotificationRulesScreen> createState() =>
      _NotificationRulesScreenState();
}

class _NotificationRulesScreenState
    extends ConsumerState<NotificationRulesScreen> {
  late final NotificationRuleRepository _repo;
  List<NotificationRule> _rules = const <NotificationRule>[];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _repo = ref.read(notificationRuleRepositoryProvider);
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await _repo.getBySite(widget.site.id);
      if (!mounted) return;
      setState(() {
        _rules = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = LogSanitizer.sanitizeError(e);
        _loading = false;
      });
    }
  }

  Future<void> _openEditor([NotificationRule? existing]) async {
    final saved = await showDialog<NotificationRule>(
      context: context,
      builder: (_) => _RuleEditorDialog(
        siteId: widget.site.id,
        ruleId: existing?.id ?? _repo.newId(),
        existing: existing,
      ),
    );
    if (saved == null) return;
    try {
      if (existing == null) {
        await _repo.create(saved);
      } else {
        await _repo.update(saved);
      }
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${context.l10n.failedSaveCred(LogSanitizer.sanitizeError(e)).split(':').first}: ${LogSanitizer.sanitizeError(e)}',
          ),
        ),
      );
    }
  }

  Future<void> _testSound(NotificationRule rule) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    try {
      await LocalNotificationService.instance.showTestNotification(rule);
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.ruleSentTest(rule.channelId))),
      );
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text('${l10n.failedLoadWithErr(LogSanitizer.sanitizeError(e))}')),
      );
    }
  }

  Future<void> _deleteRule(NotificationRule rule) async {
    final l10n = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.deleteRuleTitle),
        content: Text(l10n.deleteRuleDesc(rule.ruleName)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _repo.delete(rule.id);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final l10n = context.l10n;
    return Scaffold(
      backgroundColor: p.bgCanvas,
      appBar: AppBar(
        backgroundColor: p.bgCanvas,
        leading: IconButton(
          tooltip: l10n.back,
          icon: const AppSvgIcon(AppIcons.back, size: 22),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Text(l10n.rulesTitle(widget.site.name)),
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: p.accentBlue,
        foregroundColor: p.onAccentWhite,
        onPressed: () => _openEditor(),
        icon: AppSvgIcon(AppIcons.plus, size: 18, color: p.onAccentWhite),
        label: Text(l10n.addRuleTooltip),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text(l10n.failedLoadWithErr(_error!)))
              : _rules.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: SoftCard(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              CategoryBadge(
                                icon: AppIcons.bell,
                                color: p.accentOrange,
                                size: 48,
                                iconSize: 22,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                l10n.noKeywordRulesDesc,
                                textAlign: TextAlign.center,
                                style: AppTextStyles.body.copyWith(
                                  color: p.textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: EdgeInsets.fromLTRB(
                        16,
                        12,
                        16,
                        AppSpacing.subPageBottomPadding(context) + 64,
                      ),
                      itemCount: _rules.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (context, i) {
                        final rule = _rules[i];
                        final soundLabels = ref
                                .watch(customSoundLabelsProvider)
                                .asData
                                ?.value ??
                            const <String, String>{};
                        final soundLabel = NotificationChannels.displaySoundLabel(
                          rule.soundResourceName,
                          customLabels: soundLabels,
                        );
                        return SoftCard(
                          padding: const EdgeInsets.all(14),
                          onTap: () => _openEditor(rule),
                          child: Row(
                            children: [
                              CategoryBadge(
                                icon: AppIcons.bellRing,
                                color: AppColors.categoryAt(i),
                                size: 38,
                                iconSize: 18,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            rule.ruleName,
                                            style: AppTextStyles.cardTitle
                                                .copyWith(color: p.textPrimary),
                                          ),
                                        ),
                                        StatusPill(
                                          label: 'P${rule.priority}',
                                          tone: StatusTone.info,
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      'Pola (${rule.matchTarget.value}): ${rule.keywordPattern}',
                                      style: AppTextStyles.caption.copyWith(
                                        color: p.textSecondary,
                                      ),
                                    ),
                                    Text(
                                      'Audio: $soundLabel',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTextStyles.caption.copyWith(
                                        color: p.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 6),
                              Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        tooltip: context.l10n.testSoundBtn,
                                        icon: AppSvgIcon(
                                          AppIcons.sound,
                                          size: 18,
                                          color: p.isDark
                                              ? p.accentBlueFg
                                              : p.accentBlue,
                                        ),
                                        onPressed: () => _testSound(rule),
                                      ),
                                      IconButton(
                                        tooltip: context.l10n.delete,
                                        icon: AppSvgIcon(
                                          AppIcons.trash,
                                          size: 18,
                                          color: p.dangerFg,
                                        ),
                                        onPressed: () => _deleteRule(rule),
                                      ),
                                    ],
                                  ),
                                  Switch(
                                    value: rule.isEnabled,
                                    activeThumbColor: p.onAccentWhite,
                                    activeTrackColor: p.accentBlue,
                                    onChanged: (v) async {
                                      await _repo.setEnabled(rule.id, v);
                                      await _load();
                                    },
                                  ),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    ),
    );
  }
}

class _RuleEditorDialog extends ConsumerStatefulWidget {
  const _RuleEditorDialog({
    required this.siteId,
    required this.ruleId,
    this.existing,
  });

  final String siteId;
  final String ruleId;
  final NotificationRule? existing;

  @override
  ConsumerState<_RuleEditorDialog> createState() => _RuleEditorDialogState();
}

class _RuleEditorDialogState extends ConsumerState<_RuleEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _pattern;
  late final TextEditingController _priority;
  late MatchTarget _target;
  late String _sound;
  late bool _vibrate;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _name = TextEditingController(text: e?.ruleName ?? '');
    _pattern = TextEditingController(text: e?.keywordPattern ?? '');
    _priority = TextEditingController(text: '${e?.priority ?? 10}');
    _target = e?.matchTarget ?? MatchTarget.both;
    _sound = e?.soundResourceName ?? NotificationChannels.soundDefault;
    _vibrate = e == null ? true : (e.vibrationPattern?.isNotEmpty ?? true);
  }

  @override
  void dispose() {
    _name.dispose();
    _pattern.dispose();
    _priority.dispose();
    super.dispose();
  }

  NotificationRule _buildRule() {
    final e = widget.existing;
    final cleanBase = _name.text
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '');
    final baseId = e?.channelBaseId ??
        'wv_${cleanBase.isEmpty ? 'rule' : cleanBase}_${widget.ruleId.substring(0, 6)}';
    return NotificationRule(
      id: widget.ruleId,
      siteId: widget.siteId,
      ruleName: _name.text.trim(),
      keywordPattern: _pattern.text.trim(),
      matchTarget: _target,
      channelBaseId: baseId,
      channelVersion: e?.channelVersion ?? 1,
      soundResourceName: _sound,
      vibrationPattern: _vibrate ? const <int>[0, 300, 150, 300] : null,
      priority: int.tryParse(_priority.text.trim()) ?? 0,
      isEnabled: e?.isEnabled ?? true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(widget.existing == null ? l10n.newRuleTitle : l10n.editRuleTitle),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _name,
                decoration: InputDecoration(
                  labelText: l10n.ruleNameLabel,
                  hintText: l10n.ruleNameHint,
                ),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? l10n.requiredField : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _pattern,
                decoration: InputDecoration(
                  labelText: l10n.ruleKeywordLabel,
                  hintText: l10n.ruleKeywordHint,
                ),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? l10n.requiredField : null,
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<MatchTarget>(
                initialValue: _target,
                decoration: InputDecoration(labelText: l10n.matchTargetLabel),
                items: [
                  for (final t in MatchTarget.values)
                    DropdownMenuItem(value: t, child: Text(t.value)),
                ],
                onChanged: (v) => setState(() => _target = v ?? _target),
              ),
              const SizedBox(height: 12),
              Builder(
                builder: (ctx) {
                  final soundLabels = ref
                          .watch(customSoundLabelsProvider)
                          .asData
                          ?.value ??
                      const <String, String>{};
                  final label = NotificationChannels.displaySoundLabel(
                    _sound,
                    customLabels: soundLabels,
                  );
                  return InkWell(
                    onTap: () async {
                      final picked = await showSoundPickerSheet(
                        ctx,
                        ref,
                        currentSound: _sound,
                        title: l10n.ruleSoundSheetTitle,
                      );
                      if (picked != null && mounted) {
                        setState(() => _sound = picked);
                      }
                    },
                    child: InputDecorator(
                      decoration: InputDecoration(
                        labelText: l10n.ruleSoundFieldLabel,
                        suffixIcon: Padding(
                          padding: const EdgeInsets.all(10),
                          child: AppSvgIcon(
                            AppIcons.music,
                            size: 18,
                            color: context.palette.textOnInput,
                          ),
                        ),
                      ),
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _priority,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: l10n.rulePriorityLabel,
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.ruleVibrationSwitch),
                value: _vibrate,
                onChanged: (v) => setState(() => _vibrate = v),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            if (_formKey.currentState!.validate()) {
              LocalNotificationService.instance
                  .showTestNotification(_buildRule());
            }
          },
          child: Text(l10n.testSoundBtn),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () {
            if (_formKey.currentState!.validate()) {
              Navigator.pop(context, _buildRule());
            }
          },
          child: Text(l10n.save),
        ),
      ],
    );
  }
}

