import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/prefs/device_pref.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/repositories/money_brief_repository.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/money_brief/money_brief.dart';
import 'package:admin/domain/money_brief/money_brief_builder.dart';
import 'package:admin/domain/money_brief/money_brief_memory.dart';
import 'package:admin/domain/money_brief/money_brief_schedule.dart';
import 'package:admin/domain/sync/landed_mutation.dart';
import 'package:admin/domain/sync/mutation.dart';

/// The daily money brief of the company that is open, and what this device
/// remembers for it (docs/money-brief.md): the choices, the reminders it sent
/// and the clients put off. The page and the morning message both read it.
class MoneyBriefController {
  MoneyBriefController({
    required DevicePrefsStore store,
    required this.repository,
    required ValueListenable<AuthSession?> session,
    required bool Function(Company company, AuthSession session) remindersOn,
    required Future<Map<String, String>> Function(Iterable<String> ids) realIds,
    Stream<LandedMutation>? landed,
    DateTime Function()? now,
  }) : _session = session,
       _remindersOn = remindersOn,
       _realIds = realIds,
       _now = now ?? DateTime.now,
       choices = DevicePref(store, DevicePrefKeys.moneyBrief, fallback: ''),
       snoozed = DevicePref(
         store,
         DevicePrefKeys.moneyBriefSnoozes,
         fallback: '',
       ),
       sent = DevicePref(store, DevicePrefKeys.moneyBriefSends, fallback: ''),
       messages = DevicePref(
         store,
         DevicePrefKeys.moneyBriefMessages,
         fallback: '',
       ),
       offerHidden = DevicePref(
         store,
         DevicePrefKeys.moneyBriefOfferHidden,
         fallback: false,
       ) {
    _landed = landed?.listen(_onLanded);
  }

  final MoneyBriefRepository repository;
  final ValueListenable<AuthSession?> _session;
  final bool Function(Company company, AuthSession session) _remindersOn;
  final Future<Map<String, String>> Function(Iterable<String> ids) _realIds;
  final DateTime Function() _now;
  StreamSubscription<LandedMutation>? _landed;

  final DevicePref<String> choices;
  final DevicePref<String> snoozed;
  final DevicePref<String> sent;
  final DevicePref<String> messages;
  final DevicePref<bool> offerHidden;

  MoneyBriefPrefs get prefs => MoneyBriefPrefs.decode(choices.value);
  Future<void> setPrefs(MoneyBriefPrefs next) => choices.set(next.encode());

  Date get today {
    final now = _now().toLocal();
    return Date(now.year, now.month, now.day);
  }

  String? get companyId => _session.value?.currentCompany?.id;

  /// Whether the brief is this user's to see: it is about invoices.
  static bool mayOpen(AuthSession? session) =>
      _mayRead(session?.currentCompany);

  static bool _mayRead(AuthCompany? me) =>
      me != null &&
      me.moduleEnabled(EntityType.invoice) &&
      me.mayBrowse(EntityType.invoice);

  Future<MoneyBriefAccess?> _access() async {
    final session = _session.value;
    final me = session?.currentCompany;
    return session == null || me == null ? null : _accessTo(me, session);
  }

  Future<MoneyBriefAccess?> _accessTo(
    AuthCompany me,
    AuthSession session,
  ) async {
    if (!_mayRead(me)) return null;
    bool may(EntityType t) => me.moduleEnabled(t) && me.mayBrowse(t);
    final company = await repository.companies.get(me.id);
    return MoneyBriefAccess(
      quotes: may(EntityType.quote),
      payments: may(EntityType.payment),
      tasks: may(EntityType.task) && me.can('create_invoice'),
      expenses: may(EntityType.expense) && me.can('create_invoice'),
      mayRemind: me.maySendEmails,
      remindersOn: company != null && _remindersOn(company, session),
    );
  }

  /// What the open company's brief is worked out from, or null when it is not
  /// this user's to see. [ready] reads the work to invoice too.
  Future<MoneyBriefInputs?> load({bool ready = true}) async {
    final id = companyId;
    final access = await _access();
    if (id == null || access == null) return null;
    final inputs = await repository.load(
      id,
      access: access,
      sends: () => ReminderSends.decode(sent.value),
      snoozes: await _snoozesNow(),
      ready: ready,
    );
    return companyId == id ? inputs : null;
  }

  /// Today's brief of [company], open or not, for the home-screen widgets:
  /// no work to invoice, which they don't show. Null when it is not this
  /// user's to see.
  Future<MoneyBrief?> briefFor(AuthSession session, AuthCompany company) async {
    final access = await _accessTo(company, session);
    if (access == null) return null;
    return build(
      await repository.load(
        company.id,
        access: access,
        sends: () => ReminderSends.decode(sent.value),
        snoozes: await _snoozesNow(),
        ready: false,
      ),
    );
  }

  MoneyBrief build(MoneyBriefInputs inputs, {Date? day}) {
    final on = day ?? today;
    return buildMoneyBrief(
      inputs,
      day: on,
      recordedFrom: previousBriefDay(on, prefs.days),
    );
  }

  Future<void> refresh({Duration? maxAge}) async {
    final id = companyId;
    final access = await _access();
    if (id == null || access == null) return;
    await repository.refresh(id, access: access, maxAge: maxAge);
  }

  /// The snoozes, a client created offline under the id the server gave it.
  Future<BriefSnoozes> _snoozesNow() async {
    final now = BriefSnoozes.decode(snoozed.value);
    final temporary = now.temporaryIds;
    if (temporary.isEmpty) return now;
    final bound = now.rebound(await _realIds(temporary));
    if (!identical(bound, now)) await snoozed.set(bound.encode());
    return bound;
  }

  /// Leaves [clientId] alone until [until], or no longer when null.
  Future<void> snooze(String clientId, Date? until) async {
    final id = companyId;
    if (id == null) return;
    final now = await _snoozesNow();
    await snoozed.set(
      (until == null
              ? now.without(id, clientId)
              : now.until(id, clientId, until, today: today))
          .encode(),
    );
  }

  /// The page showed [brief]: the morning message has nothing to add to it.
  Future<void> seen(MoneyBrief brief) => messages.set(
    BriefMessageLog.decode(messages.value).seen(brief, _now()).encode(),
  );

  void _onLanded(LandedMutation m) {
    if (m.kind != MutationKind.emailEntity) return;
    if (m.entityType != 'invoice' && m.entityType != 'quote') return;
    if (!isReminderTemplate(m.emailTemplate) || m.entityId.isEmpty) return;
    unawaited(
      sent.set(
        ReminderSends.decode(sent.value)
            .adding(
              companyId: m.companyId,
              entity: m.entityType,
              id: m.entityId,
              sent: SentReminder(template: m.emailTemplate, at: _now()),
            )
            .encode(),
      ),
    );
  }

  /// Tells of a change to anything the brief is worked out from.
  late final Listenable remembered = Listenable.merge([snoozed, sent]);

  void dispose() {
    _landed?.cancel();
    for (final p in [choices, snoozed, sent, messages, offerHidden]) {
      p.dispose();
    }
  }
}
