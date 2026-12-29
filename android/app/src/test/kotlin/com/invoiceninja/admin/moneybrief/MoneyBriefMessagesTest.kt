package com.invoiceninja.admin.moneybrief

import android.app.AlarmManager
import android.app.Application
import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationCompat
import androidx.test.core.app.ApplicationProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.StandardMethodCodec
import java.nio.ByteBuffer
import java.util.Calendar
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** The morning message with the app closed (docs/money-brief.md). */
@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class, sdk = [35])
class MoneyBriefMessagesTest {
  private val context: Context = ApplicationProvider.getApplicationContext()
  private val notifications = context.getSystemService(NotificationManager::class.java)
  private val alarms = shadowOf(context.getSystemService(AlarmManager::class.java))

  private val noon =
      Calendar.getInstance().run {
        set(Calendar.HOUR_OF_DAY, 12)
        set(Calendar.MINUTE, 0)
        timeInMillis
      }
  private val hour = 3_600_000L

  private fun message(at: Long) =
      MoneyBriefMessages.Message(at, "3 clients to remind", "Open for the rest.", "Wpmbk5ezJn", "Daily money brief")

  private fun shown(): Notification? = shadowOf(notifications).allNotifications.firstOrNull()

  private fun send(action: String, id: Int = 0) =
      MoneyBriefReceiver()
          .onReceive(context, Intent(action).putExtra(MoneyBriefReceiver.EXTRA_ID, id))

  @Before
  fun clean() {
    for (id in 7111..7125) MoneyBriefMessages.cancel(context, id)
  }

  @Test
  fun atItsTimeItShowsAndOpensTheBrief() {
    MoneyBriefMessages.schedule(context, 7111, message(noon + hour))
    assertEquals(noon + hour, alarms.scheduledAlarms.single().triggerAtMs)
    assertNull(shown())
    send(MoneyBriefReceiver.ACTION_SHOW, 7111)
    val n = shown()!!
    assertEquals("3 clients to remind", n.extras.getString(Notification.EXTRA_TITLE))
    assertEquals(MoneyBriefMessages.CHANNEL_ID, n.channelId)
    val open = shadowOf(n.contentIntent).savedIntent
    assertEquals("invoiceninja://app/brief?company=Wpmbk5ezJn", open.dataString)
    // Once: a second alarm has nothing left to show.
    notifications.cancelAll()
    send(MoneyBriefReceiver.ACTION_SHOW, 7111)
    assertNull(shown())
  }

  /** The only one of the phone's notifications the Wear app lets onto the watch. */
  @Test
  fun itCarriesTheBridgeTag() {
    MoneyBriefMessages.schedule(context, 7111, message(noon))
    send(MoneyBriefReceiver.ACTION_SHOW, 7111)
    assertEquals(MoneyBriefMessages.BRIDGE_TAG, NotificationCompat.WearableExtender(shown()!!).bridgeTag)
  }

  @Test
  fun aNewPlanReplacesTheOldOne() {
    MoneyBriefMessages.schedule(context, 7111, message(noon + hour))
    MoneyBriefMessages.schedule(context, 7111, message(noon + 2 * hour))
    assertEquals(noon + 2 * hour, alarms.scheduledAlarms.single().triggerAtMs)
  }

  /** A sign-out: nothing planned, nothing on screen, and a late alarm says nothing. */
  @Test
  fun cancelledItIsGone() {
    MoneyBriefMessages.schedule(context, 7111, message(noon))
    send(MoneyBriefReceiver.ACTION_SHOW, 7111)
    MoneyBriefMessages.schedule(context, 7112, message(noon + hour))
    MoneyBriefMessages.cancel(context, 7111)
    MoneyBriefMessages.cancel(context, 7112)
    assertNull(shown())
    assertTrue(alarms.scheduledAlarms.isEmpty())
    send(MoneyBriefReceiver.ACTION_SHOW, 7112)
    assertNull(shown())
  }

  @Test
  fun aRebootSetsItAgain() {
    MoneyBriefMessages.schedule(context, 7111, message(System.currentTimeMillis() + 48 * hour))
    // What a reboot leaves: the kept message, no alarm.
    val alarm = alarms.scheduledAlarms.single()
    context.getSystemService(AlarmManager::class.java).cancel(alarm.operation!!)
    assertTrue(alarms.scheduledAlarms.isEmpty())
    send(Intent.ACTION_BOOT_COMPLETED)
    assertEquals(1, alarms.scheduledAlarms.size)
    assertNull(shown())
  }

  @Test
  fun oneMissedWhileOffShowsOnItsOwnDayOnly() {
    MoneyBriefMessages.schedule(context, 7111, message(noon - 4 * hour))
    MoneyBriefMessages.restore(context, now = noon + 24 * hour)
    assertNull(shown())
    assertTrue(MoneyBriefMessages.kept(context).isEmpty())
    MoneyBriefMessages.schedule(context, 7111, message(noon - 4 * hour))
    MoneyBriefMessages.restore(context, now = noon)
    assertNotNull(shown())
  }

  /** On a drain's engine too, which has no activity (AppEngine). */
  @Test
  fun theChannelNeedsNoActivity() {
    val messenger = FakeMessenger()
    MoneyBriefChannel(context, messenger)
    messenger.call("schedule", mapOf("id" to 7111, "at" to noon + hour, "title" to "3 clients to remind"))
    assertEquals(noon + hour, alarms.scheduledAlarms.single().triggerAtMs)
    MoneyBriefMessages.schedule(context, 7112, message(noon))
    send(MoneyBriefReceiver.ACTION_SHOW, 7112)
    assertNotNull(shown())
    // The session ended: what is planned and what is on screen.
    messenger.call("cancel", mapOf("id" to 7111))
    messenger.call("cancel", mapOf("id" to 7112))
    assertTrue(alarms.scheduledAlarms.isEmpty())
    assertTrue(MoneyBriefMessages.kept(context).isEmpty())
    assertNull(shown())
  }

  private class FakeMessenger : BinaryMessenger {
    private var handler: BinaryMessenger.BinaryMessageHandler? = null

    override fun send(channel: String, message: ByteBuffer?) {}

    override fun send(channel: String, message: ByteBuffer?, callback: BinaryMessenger.BinaryReply?) {}

    override fun setMessageHandler(channel: String, handler: BinaryMessenger.BinaryMessageHandler?) {
      if (channel == MoneyBriefChannel.CHANNEL) this.handler = handler
    }

    fun call(method: String, arguments: Map<String, Any>) {
      val message = StandardMethodCodec.INSTANCE.encodeMethodCall(MethodCall(method, arguments))
      message.flip()
      var answered = false
      handler!!.onMessage(message) { reply ->
        reply!!.flip()
        StandardMethodCodec.INSTANCE.decodeEnvelope(reply)
        answered = true
      }
      assertTrue(answered)
    }
  }

  @Test
  fun whatCannotBeReadShowsNothing() {
    context.getSharedPreferences("money_brief_messages", Context.MODE_PRIVATE).edit()
        .putString("7111", "not json").putInt("7112", 4).putString("x", "{}").putString("7113", "{\"at\":\"x\"}").commit()
    send(Intent.ACTION_MY_PACKAGE_REPLACED)
    send(MoneyBriefReceiver.ACTION_SHOW, 7111)
    send("something.else", 7111)
    assertNull(shown())
  }
}
