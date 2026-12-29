package com.invoiceninja.admin.moneybrief

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import androidx.core.app.NotificationCompat
import com.invoiceninja.admin.R
import com.invoiceninja.admin.homewidgets.HomeWidgets
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.Calendar
import org.json.JSONObject

/**
 * The daily money brief's morning message on Android (docs/money-brief.md §
 * The morning message): kept, shown at its time with the app closed, and set
 * again after a reboot or an update. Its words come ready from Dart; nothing
 * here starts Flutter.
 *
 * Not flutter_local_notifications, which every other platform uses for it:
 * that plugin can't set the bridge tag, and the Wear OS app lets only this
 * one message of the phone's onto the watch (`WearApp`).
 */
object MoneyBriefMessages {
  /** Also `LocalNotifications._briefChannelId`. */
  const val CHANNEL_ID = "money_brief"

  /** The tag `WearApp` lets through; `money_brief_wear_tag_test.dart` holds the two together. */
  const val BRIDGE_TAG = "money_brief"

  /** Left out of the backups: a restored phone is not signed in. */
  private const val PREFS = "money_brief_messages"
  private const val TAG = "MoneyBrief"

  /** Longer than any of ours: what is kept is bounded, whoever wrote it. */
  private const val MAX_TEXT = 1000

  internal data class Message(
      val at: Long,
      val title: String,
      val body: String,
      val companyId: String,
      val channelName: String,
  ) {
    fun encode(): String =
        JSONObject()
            .put("at", at)
            .put("title", title)
            .put("body", body)
            .put("company", companyId)
            .put("channel", channelName)
            .toString()

    companion object {
      fun decode(raw: String): Message? {
        val j = runCatching { JSONObject(raw) }.getOrNull() ?: return null
        val at = j.optLong("at", 0)
        val title = j.optString("title").take(MAX_TEXT)
        if (at <= 0 || title.isEmpty()) return null
        return Message(
            at, title, j.optString("body").take(MAX_TEXT), j.optString("company"), j.optString("channel"))
      }
    }
  }

  private fun prefs(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

  internal fun kept(context: Context): Map<Int, Message> =
      prefs(context)
          .all
          .mapNotNull { (key, raw) ->
            val id = key.toIntOrNull() ?: return@mapNotNull null
            val message = (raw as? String)?.let(Message::decode) ?: return@mapNotNull null
            id to message
          }
          .toMap()

  /** Shows [message] at its time, in place of whatever [id] had. */
  internal fun schedule(context: Context, id: Int, message: Message) {
    prefs(context).edit().putString("$id", message.encode()).apply()
    setAlarm(context, id, message.at)
  }

  /** Takes [id] away, planned or on screen. */
  fun cancel(context: Context, id: Int) {
    prefs(context).edit().remove("$id").apply()
    alarms(context)?.cancel(alarm(context, id))
    notifications(context)?.cancel(id)
  }

  /** The time of [id] has come. One taken away since shows nothing. */
  internal fun show(context: Context, id: Int) {
    val message = kept(context)[id] ?: return
    prefs(context).edit().remove("$id").apply()
    post(context, id, message)
  }

  /**
   * After a reboot or an update, which drop the alarms. One whose time passed
   * meanwhile still shows on its own day; later its numbers are old.
   */
  internal fun restore(context: Context, now: Long = System.currentTimeMillis()) {
    for ((id, message) in kept(context)) {
      when {
        message.at > now -> setAlarm(context, id, message.at)
        sameDay(message.at, now) -> show(context, id)
        else -> prefs(context).edit().remove("$id").apply()
      }
    }
  }

  private fun sameDay(a: Long, b: Long): Boolean {
    val x = Calendar.getInstance().apply { timeInMillis = a }
    val y = Calendar.getInstance().apply { timeInMillis = b }
    return x[Calendar.YEAR] == y[Calendar.YEAR] && x[Calendar.DAY_OF_YEAR] == y[Calendar.DAY_OF_YEAR]
  }

  /** Inexact, so no exact-alarm permission is asked for. */
  private fun setAlarm(context: Context, id: Int, at: Long) {
    alarms(context)?.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, alarm(context, id))
  }

  private fun alarm(context: Context, id: Int): PendingIntent =
      PendingIntent.getBroadcast(
          context,
          id,
          Intent(context, MoneyBriefReceiver::class.java)
              .setAction(MoneyBriefReceiver.ACTION_SHOW)
              .putExtra(MoneyBriefReceiver.EXTRA_ID, id),
          PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
      )

  private fun post(context: Context, id: Int, message: Message) {
    val manager = notifications(context) ?: return
    manager.createNotificationChannel(
        NotificationChannel(
            CHANNEL_ID,
            message.channelName.ifEmpty { "Money brief" },
            NotificationManager.IMPORTANCE_DEFAULT,
        ))
    val notification =
        NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_ninja)
            .setContentTitle(message.title)
            .setContentText(message.body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(message.body))
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .setAutoCancel(true)
            .setContentIntent(HomeWidgets.link(context, "/brief", message.companyId, id))
            .extend(NotificationCompat.WearableExtender().setBridgeTag(BRIDGE_TAG))
            .build()
    try {
      manager.notify(id, notification)
    } catch (e: SecurityException) {
      Log.w(TAG, "The money brief's message was not shown", e)
    }
  }

  private fun alarms(context: Context) = context.getSystemService(AlarmManager::class.java)

  private fun notifications(context: Context) = context.getSystemService(NotificationManager::class.java)
}

/** Its alarm, a reboot and an update. Not exported; the action is still checked. */
class MoneyBriefReceiver : BroadcastReceiver() {
  override fun onReceive(context: Context, intent: Intent) {
    when (intent.action) {
      ACTION_SHOW -> MoneyBriefMessages.show(context, intent.getIntExtra(EXTRA_ID, 0))
      Intent.ACTION_BOOT_COMPLETED,
      Intent.ACTION_MY_PACKAGE_REPLACED -> MoneyBriefMessages.restore(context)
    }
  }

  companion object {
    const val ACTION_SHOW = "com.invoiceninja.admin.moneybrief.SHOW"
    const val EXTRA_ID = "id"
  }
}

/** The Android half of `invoice_ninja/money_brief` (`LocalNotifications` in Dart). */
class MoneyBriefChannel(context: Context, messenger: BinaryMessenger) {
  init {
    val app = context.applicationContext
    MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
      val id = call.argument<Int>("id")
      when {
        id == null -> result.error("bad_args", "no id", null)
        call.method == "schedule" -> {
          val at = call.argument<Number>("at")?.toLong() ?: 0
          val title = call.argument<String>("title") ?: ""
          if (at <= 0 || title.isEmpty()) {
            result.error("bad_args", "no time or title", null)
          } else {
            MoneyBriefMessages.schedule(
                app,
                id,
                MoneyBriefMessages.Message(
                    at = at,
                    title = title,
                    body = call.argument<String>("body") ?: "",
                    companyId = call.argument<String>("company") ?: "",
                    channelName = call.argument<String>("channelName") ?: "",
                ),
            )
            result.success(null)
          }
        }
        call.method == "cancel" -> {
          MoneyBriefMessages.cancel(app, id)
          result.success(null)
        }
        else -> result.notImplemented()
      }
    }
  }

  companion object {
    /** Same name as `LocalNotifications.briefChannel`. */
    const val CHANNEL = "invoice_ninja/money_brief"
  }
}
