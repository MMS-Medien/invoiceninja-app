import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/money_brief_controller.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/services/local_notifications.dart';
import 'package:admin/domain/money_brief/money_brief.dart';
import 'package:admin/domain/money_brief/money_brief_schedule.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/utils/calendar_week_start.dart';
import 'package:admin/ui/core/widgets/in_time_field.dart';
import 'package:admin/ui/features/money_brief/brief_words.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';
import 'package:admin/ui/features/settings/widgets/notification_permission.dart';
import 'package:admin/ui/features/settings/widgets/setting_row.dart';
import 'package:admin/ui/features/tasks/widgets/reminder_host.dart'
    show startTrackingNotifications;
import 'package:admin/utils/formatting.dart';

/// Where its settings are.
const String kMoneyBriefSettingsRoute =
    '/settings/device_settings/notifications';

/// What settings search finds of the card.
const kMoneyBriefSearchKeys = <String>[
  'daily_money_brief',
  'brief_settings_help',
  'brief_show_details',
];

/// Turns the morning message on and asks the system for permission, only now
/// (docs/money-brief.md § The morning message). Whether it may show.
Future<bool> _turnOn(BuildContext context) async {
  final services = context.read<Services>();
  final c = services.moneyBrief;
  // Started before the prompt, which needs it.
  await startTrackingNotifications(context, services.localNotifications);
  await c.setPrefs(c.prefs.copyWith(on: true));
  return await services.localNotifications.permitted() ||
      await services.localNotifications.requestPermission();
}

/// "Get this in the morning?" on the brief: turned on, then on to its
/// settings, where the message, the time and the days are.
Future<void> turnOnMoneyBrief(BuildContext context) async {
  await _turnOn(context);
  if (context.mounted) context.go(kMoneyBriefSettingsRoute);
}

/// Device Settings → Notifications: the daily money brief, with a picture of
/// the message as it would read.
class MoneyBriefSection extends StatefulWidget {
  const MoneyBriefSection({super.key});

  @override
  State<MoneyBriefSection> createState() => _MoneyBriefSectionState();
}

class _MoneyBriefSectionState extends State<MoneyBriefSection> {
  late final Services _services = context.read<Services>();
  late final AppLifecycleListener _lifecycle;

  /// Null until known; false once notifications have been refused.
  bool? _permitted;
  Formatter? _formatter;

  /// What the next message would be about; null shows an example.
  MoneyBrief? _brief;

  @override
  void initState() {
    super.initState();
    // Back from the system settings: asks again whether they are allowed.
    _lifecycle = AppLifecycleListener(onResume: _recheck);
    if (_c.prefs.on) {
      // After the first frame: starting them reads the localized strings.
      WidgetsBinding.instance.addPostFrameCallback((_) => _recheck());
    }
    unawaited(_load());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  MoneyBriefController get _c => _services.moneyBrief;

  Future<void> _load() async {
    final id = _c.companyId;
    if (id == null) return;
    try {
      final formatter = await _services.formatterFor(id);
      final inputs = await _c.load(ready: false);
      if (!mounted) return;
      setState(() {
        _formatter = formatter;
        _brief = inputs == null ? null : _c.build(inputs);
      });
    } catch (_) {
      // The example stands in.
    }
  }

  Future<void> _recheck() async {
    if (!mounted || !_c.prefs.on) return;
    // Not started yet reads as not allowed.
    await startTrackingNotifications(context, _services.localNotifications);
    final ok = await _services.localNotifications.permitted();
    if (mounted) setState(() => _permitted = ok);
  }

  Future<void> _toggle(bool on) async {
    if (!on) return _c.setPrefs(_c.prefs.copyWith(on: false));
    final ok = await _turnOn(context);
    if (mounted) setState(() => _permitted = ok);
  }

  Future<void> _openSettings() async {
    final ok = await openNotificationSettings(
      _services.localNotifications,
      androidPage: _services.timerNotifications.openSettings,
    );
    if (ok && mounted) setState(() => _permitted = true);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_c.choices, _services.auth.session]),
    builder: (context, _) {
      final p = _c.prefs;
      final locked = _services.auth.session.value?.biometricEnabled ?? false;
      final names = p.showDetails && !locked;
      final tokens = context.inTheme;
      final muted = Theme.of(
        context,
      ).textTheme.bodySmall?.copyWith(color: tokens.ink3, height: 1.4);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Beside(
            label: context.tr('preview'),
            child: _Preview(message: _message(context, names: names)),
          ),
          SizedBox(height: InSpacing.md(context)),
          FormSection(
            // On a phone the switch under it says the same.
            title: FormSectionSideLayout.maybeOf(context)?.enabled ?? false
                ? context.tr('money_brief')
                : null,
            flush: true,
            children: withSettingDividers([
              SettingRow.toggle(
                key: const Key('money_brief_on'),
                icon: const Icon(Icons.wb_sunny_outlined),
                title: context.tr('daily_money_brief'),
                subtitle: context.tr('brief_settings_help'),
                value: p.on,
                onChanged: (v) => unawaited(_toggle(v)),
              ),
              if (p.on && _permitted == false)
                SettingRow(
                  key: const Key('money_brief_blocked'),
                  icon: Icon(
                    Icons.notifications_off_outlined,
                    color: tokens.warning,
                  ),
                  title: context.tr('brief_notifications_off'),
                  control: OutlinedButton(
                    key: const Key('money_brief_open_settings'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(64, 40),
                    ),
                    onPressed: () => unawaited(_openSettings()),
                    child: Text(context.tr('open_settings')),
                  ),
                ),
              if (p.on) ...[
                SettingRow(
                  icon: const Icon(Icons.schedule),
                  title: context.tr('time'),
                  stackWhenNarrow: false,
                  control: SizedBox(
                    width: 130,
                    child: InTimeField(
                      formatter: _formatter,
                      value: TimeOfDay(
                        hour: p.minutes ~/ 60,
                        minute: p.minutes % 60,
                      ),
                      onChanged: (t) {
                        if (t == null) return;
                        unawaited(
                          _c.setPrefs(
                            _c.prefs.copyWith(minutes: t.hour * 60 + t.minute),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SettingRow(
                      icon: const Icon(Icons.calendar_today_outlined),
                      title: context.tr('days'),
                    ),
                    SettingBlock(
                      child: BriefDayStrip(
                        days: p.days,
                        firstDay: calendarFirstDayOfWeek(context, _formatter),
                        formatter: _formatter,
                        onChanged: (days) => unawaited(
                          _c.setPrefs(_c.prefs.copyWith(days: days)),
                        ),
                      ),
                    ),
                  ],
                ),
                SettingRow.toggle(
                  key: const Key('money_brief_details'),
                  icon: const Icon(Icons.visibility_outlined),
                  title: context.tr('brief_show_details'),
                  subtitle: context.tr(
                    locked ? 'brief_details_locked' : 'brief_show_details_help',
                  ),
                  value: names,
                  onChanged: locked
                      ? null
                      : (v) => unawaited(
                          _c.setPrefs(_c.prefs.copyWith(showDetails: v)),
                        ),
                ),
              ],
            ]),
          ),
          _Beside(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Text(
                context.tr(
                  LocalNotifications.schedulesWhileClosed
                      ? 'brief_settings_note'
                      : 'reminders_while_open',
                ),
                style: muted,
              ),
            ),
          ),
        ],
      );
    },
  );

  ({String title, String body}) _message(
    BuildContext context, {
    required bool names,
  }) {
    final brief = _brief;
    final today = _c.today;
    final session = _services.auth.session.value;
    return BriefWords(context, _formatter, today).message(
      BriefMessage(
        at: DateTime.now(),
        brief: brief != null && brief.needsAction ? brief : _example(today),
        hasNumbers: true,
      ),
      names: names,
      company: (session?.companies.length ?? 0) > 1
          ? session?.currentCompany?.displayName ?? ''
          : '',
    );
  }
}

/// A brief that shows what a message looks like, on a day with nothing to say.
MoneyBrief _example(Date today) {
  BriefClientRow row(String name, int amount, int days) => BriefClientRow(
    clientId: name,
    clientName: name,
    amount: Decimal.fromInt(amount),
    invoices: [
      BriefInvoice(
        id: name,
        number: '',
        lateSince: today.addDays(-days),
        daysLate: days,
        amount: Decimal.fromInt(amount),
      ),
    ],
  );
  return MoneyBrief(
    companyId: '',
    day: today,
    asOf: DateTime(today.year, today.month, today.day, 7),
    recordedFrom: today.addDays(-1),
    remind: BriefSection(
      rows: [
        row('Harbor Coffee', 2400, 18),
        row('Lakeside Dental', 1300, 11),
        row('Pine & Co', 480, 5),
      ],
    ),
    quotes: BriefSection(
      rows: [
        BriefQuoteRow(
          quoteId: 'q',
          number: '',
          clientId: '',
          clientName: '',
          validUntil: today.addDays(1),
          daysLeft: 1,
          amount: Decimal.zero,
        ),
      ],
    ),
  );
}

/// [child] in the column of the cards, its [label] over it, or in the column
/// of their titles where there is one (`FormSection`).
class _Beside extends StatelessWidget {
  const _Beside({this.label, required this.child});

  final String? label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final side = FormSectionSideLayout.maybeOf(context);
    final text = label;
    if (side != null && side.enabled) {
      return Row(
        children: [
          SizedBox(
            width: side.startWidth,
            child: text == null
                ? null
                : Text(
                    text,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: context.inTheme.ink,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
          ),
          SizedBox(width: side.gap),
          Expanded(child: child),
        ],
      );
    }
    if (text == null) return child;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 14, bottom: 6),
          child: Text(
            text,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: context.inTheme.ink3),
          ),
        ),
        child,
      ],
    );
  }
}

/// The message, as a notification draws it.
class _Preview extends StatelessWidget {
  const _Preview({required this.message});

  final ({String title, String body}) message;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Container(
      key: const Key('money_brief_preview'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(InRadii.r4),
        border: Border.all(color: tokens.border),
      ),
      child: Row(
        children: [
          ExcludeSemantics(
            child: Image.asset('assets/images/icon.png', width: 36, height: 36),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  message.title,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: tokens.ink,
                  ),
                ),
                if (message.body.isNotEmpty)
                  Text(
                    message.body,
                    style: TextStyle(fontSize: 14, color: tokens.ink),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The week as one joined strip, a day on or off each. The last day on can't
/// be switched off: that is what the switch above is for.
class BriefDayStrip extends StatelessWidget {
  const BriefDayStrip({
    super.key,
    required this.days,
    required this.firstDay,
    required this.onChanged,
    this.formatter,
  });

  /// `DateTime.monday` … `DateTime.sunday`.
  final Set<int> days;

  /// 0 for Sunday.
  final int firstDay;
  final Formatter? formatter;
  final ValueChanged<Set<int>> onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    // A Sunday to count the names from.
    final sunday = Date(2023, 1, 1);
    final order = [
      for (var i = 0; i < 7; i++)
        (firstDay + i) % 7 == 0 ? DateTime.sunday : (firstDay + i) % 7,
    ];
    return Material(
      color: tokens.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(InRadii.r2),
        side: BorderSide(color: tokens.borderStrong),
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, day) in order.indexed) ...[
              if (i > 0)
                VerticalDivider(
                  width: 1,
                  thickness: 1,
                  color: tokens.borderStrong,
                ),
              Expanded(child: _day(context, day, sunday.addDays(day % 7))),
            ],
          ],
        ),
      ),
    );
  }

  Widget _day(BuildContext context, int day, Date sample) {
    final tokens = context.inTheme;
    final on = days.contains(day);
    return Semantics(
      button: true,
      selected: on,
      label: formatter?.weekday(sample) ?? '$day',
      excludeSemantics: true,
      onTap: () => _toggle(day),
      child: ColoredBox(
        color: on ? tokens.accent : tokens.surface,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: ValueKey('brief_day_$day'),
            onTap: () => _toggle(day),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: InSizes.touchTarget),
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    formatter?.weekdayShort(sample) ?? '',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: on ? tokens.onAccent : tokens.ink2,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _toggle(int day) {
    final next = {...days};
    if (!next.remove(day)) next.add(day);
    if (next.isNotEmpty) onChanged(next);
  }
}
