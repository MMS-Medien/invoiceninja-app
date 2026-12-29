# The daily money brief

Companion to CLAUDE.md § Dashboard panels. `/brief`: who to remind about late invoices today, one client at a time, then the rest of what the day has; and the morning message that opens it. What each figure is worked out from, what the device remembers, when the message goes and when it stays quiet. Code:

- `lib/domain/money_brief/`: the brief (`money_brief.dart`), how it is worked out (`money_brief_builder.dart`), what the device remembers (`money_brief_memory.dart`), when a message goes (`money_brief_schedule.dart`). Pure Dart.
- `lib/data/repositories/money_brief_repository.dart`: the inputs, from Drift and the dashboard's cached lists.
- `lib/app/money_brief_controller.dart`, `lib/app/money_brief_scheduler.dart`: the open company's brief and choices; the message.
- `lib/ui/features/money_brief/`: the page. `lib/ui/features/settings/widgets/money_brief_section.dart`: Device Settings → Notifications.

## Where the figures come from

**Everything is read from Drift or from the dashboard's cached lists, and a figure the device can't be sure of is not shown.** Drafts, paid, cancelled, reversed and deleted invoices never count.

- **Late.** An unpaid invoice whose due date has passed. Where a deposit is asked for and still open, its own due date counts, and only the deposit is late.
- **To remind.** Clients with a late invoice who are not waiting. **It is the client who rests, not the invoice:** a reminder of any of their late invoices, queued or sent, rests them until 7 days after the last one, whatever else of theirs is late. One that did not get through ends the rest. An invoice 1 or 2 days late, and one whose automatic reminder goes within 3 days, waits by itself: it does not hide another of theirs that is really late. The reminder to review is for the oldest invoice that needs one.
- **Reminded.** The later of this device's log, the server's `reminder_last_sent` and `last_sent_date`, and only when it is after that invoice's late date. The server's are UTC days, already tomorrow in an evening in the Americas: one after the device's today counts as today, and the one this device sent itself takes the day of its log. `EmailController` sets only `last_sent_date` for a reminder sent by hand; `reminder_last_sent` moves with the automatic ones, so either alone misses half.
- **Order.** Each client's sum of late amount × days late, highest first. In more than one currency: the oldest first. Amounts in two currencies are never compared or added.
- **Late in all.** Every late invoice, the waiting ones too. Shown only for one currency and a complete list. It links to the Past Due list only where that list adds up to the same: with a late deposit (only the deposit is late here, the whole balance there), an archived invoice or an archived client's, it is plain text.
- **Credit or money not applied.** Shown on the lead card, which then says Review. It is never taken off what they owe.
- **Due in the next 7 days.** Soonest first, three rows, a deposit alone where only that is due. Auto-billed ones say so.
- **Quotes.** Sent, unanswered, and out of date within 7 days; three rows, no total.
- **Ready to invoice.** Only on Mondays and the last 3 working days of a month: uninvoiced hours that are not running or only booked, approved quotes not turned into an invoice, expenses marked to invoice (before markup). A quote whose project has its hours listed is not counted twice.
- **Received.** Completed payments less refunds, since the last day a brief was due. Pending ones wait.

The dashboard's needs-attention band counts an invoice whose deposit date has passed with the deposit paid; the brief does not.

## The page

**One client leads, with one filled button; the rest are rows.** Lead, Also late (the others to remind; 4 rows, then View all), Also today (quotes, then work to invoice), Due in the next 7 days, Waiting (closed until opened). Two columns, 1.25 to 1, from 840 px, level at the end; under that one column of at most 640.

- **Red is only the lead's days late.**
- **Nothing is sent from the page.** Review reminder fetches the invoice, says so when it has been paid meanwhile, and otherwise opens its email on the next reminder. The email comes back here (`?from=brief`, `BillingDocEmailScreen.closeTo`).
- **After a reminder and 30 days, with a number and tap-to-call on, Call is the filled button** and the reminder is in the menu.
- **Data not from today adds "Check for payments first".**
- **No permission to email, no reminder anywhere**, and nothing that asks for one: the headline is how many invoices are past due, the message is not offered or sent, and the widget keeps the invoices. **Without clients to see, a row opens the invoice**, and work to invoice opens nothing. Quotes, payments, tasks and expenses each need their module and permission. The route needs invoices; without them it redirects home.
- **Ways in:** the needs-attention band (its footer, or the end of its one line on a quiet day), the command palette, the message. No side menu row, so Dashboard always enters its branch at the dashboard (`entersAtInitialLocation`): it reopened the brief after a visit.

## The handover

**A reminder that was queued is not "Reminded" until it has gone.** Back from the email, the page watches the Outbox:

- gone: the button turns to a check and "Reminded" for 1.1 s, one light haptic, then the next client moves up, the focus goes to the headline and both are announced;
- still there after 3 s: "Reminder waiting to send";
- failed, or possibly sent: "Reminder not sent", opening the Outbox. The client stays on the list;
- never queued, and no new reminder of theirs: nothing happened, the card is as it was. That they are waiting says nothing: someone snoozed or only just late can be reminded from Waiting, and closing that email read "Reminded".

**A reminder leaves the Outbox a moment before the log has it.** On a fast connection the page came back in between, found neither, and took it that the email had been closed: no "Reminded", no announcement. So finding neither is asked once more after 600 ms, and one that was seen queued and is gone counts as sent (`money_brief_app_test.dart`).

## The order holds while the page is up

**A change in the background updates the figures but not the order.** The list is ordered anew when the page is opened or come back to, and when a refresh ends, unless a finger is down or a menu open. Otherwise the lead could change under a tap, and a reminder be opened for the wrong client.

## The morning message

**It goes only when something is new, and at most weekly when nothing is.** New: a client who can be reminded, one back from waiting or a snooze, a quote out of date within 2 days (`newsKeys`). Opening the page counts as having been told.

- Off until turned on; permission is asked then. Its own Android channel (`money_brief`).
- Scheduled at an absolute time and replaced on every change. The next 3 chosen days are considered. Only the first has numbers: by the second the device's data is old, so it says "Some invoices may be late" and "Open for today's numbers.", or only the quote's own words with no one to remind. After that, silence until the app is opened.
- **Each day has an id of its own (`MoneyBriefScheduler.idFor`), and a new plan takes away only what was still to come**: with three fixed ids, opening the app cleared the morning's message unread. A session's end and turning it off clear every id, one on screen too.
- A count from a list that is not whole reads "3+", as the widget's does.
- "As of …" is added only when the data is not from that day.
- Counts only, unless Show names and amounts is on; never names or amounts while Biometric Authentication is on. With names on and several companies, the company leads.
- It covers the company opened last. Its tap opens `/brief` through the guarded switch, after an unlock. On Android the tap's payload reaches the app only because `ReminderIntentExtras` lets it: `MainActivity` drops every other extra, and with it dropped the tap only opened the app.
- Every session end cancels it, a 401 that keeps the data too.

**On Android the app posts it itself (`MoneyBriefMessages`), not through the notifications plugin.** The Wear OS app turns off every notification of the phone's but the one tagged `money_brief` (`WearApp`), and `flutter_local_notifications` 22 and 23 can't set that tag. `LocalNotifications` sends this one channel's messages to `invoice_ninja/money_brief`; the alarm, the reboot and the tap (a link to `/brief`) are native, with no Flutter started. Its channel comes with the engine (`AppEngine`), not the activity: a session can end in the timer notification's drain, which has none. One missed while the phone was off shows only on its own day. Kept in preferences left out of the backups. On an Apple Watch the iPhone's message is mirrored by the system.

`MoneyBriefScheduler.offered` is its own switch (not on the web); `kRemindersShipped` holds back the tracking reminders and is not read here.

## The widgets

**The Needs attention widget says the same as the page, from the snapshot's `brief` block** (`docs/home-screen-widgets.md` § The snapshot contract): who to remind, never a client already reminded, snoozed or only just late. Small, medium and the iPhone's lock screen (counts only) draw it and open `/brief`; on Android a widget too low for three rows does. Larger ones keep the invoices. `MoneyBriefController.briefFor` works it out for any company a widget is set to. It is not in the watch projection.

## What the device remembers

**The log of reminders sent and the snoozes are device preferences that go with the session** (`moneyBriefSends`, `moneyBriefSnoozes`, both `PrefScope.account`): they name the account's records. The log takes a reminder when its Outbox row lands (`LandedMutation.emailTemplate`), so a reminder sent from the invoice counts too. A snooze of a client created offline follows it to its real id. No schema change.

## Words

**It says "remind", never "chase"; plurals are two keys (`…_one`, `…_many`).** Where a language inflects the counted noun, its `_many` reads "Clients to remind: 5". All go through `BriefWords`, the message too. An amount whose currency isn't known is left out, never shown in the company's.

## Not yet seen on a device

The message itself: delivered, tapped, and after a restart, on a phone, on Windows and on macOS.
