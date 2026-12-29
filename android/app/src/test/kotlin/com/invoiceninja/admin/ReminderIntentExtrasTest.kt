package com.invoiceninja.admin

import org.junit.Assert.assertEquals
import org.junit.Test

class ReminderIntentExtrasTest {
  private fun bundle(vararg pairs: Pair<String, Any>): (String) -> Any? {
    val m = mapOf(*pairs)
    return { m[it] }
  }

  @Test
  fun keepsTheReminderButtonsResponse() {
    val kept = ReminderIntentExtras.keep(
      "SELECT_FOREGROUND_NOTIFICATION",
      bundle(
        "payload" to "start",
        "actionId" to "later",
        "notificationId" to 7101,
        "cancelNotification" to true,
        "evil" to "x",
      ),
    )
    assertEquals(
      mapOf(
        "payload" to "start",
        "actionId" to "later",
        "notificationId" to 7101,
        "cancelNotification" to true,
      ),
      kept,
    )
  }

  @Test
  fun keepsATap() {
    assertEquals(
      mapOf("payload" to "log", "notificationId" to 7102),
      ReminderIntentExtras.keep(
        "SELECT_NOTIFICATION",
        bundle("payload" to "log", "notificationId" to 7102),
      ),
    )
  }

  /** Dropped, a tap on the morning message opened the app and not the brief. */
  @Test
  fun keepsTheMoneyBriefsTap() {
    fun kept(payload: String) =
      ReminderIntentExtras.keep("SELECT_NOTIFICATION", bundle("payload" to payload))
    assertEquals(mapOf("payload" to "money_brief:Wpmbk5ezJn"), kept("money_brief:Wpmbk5ezJn"))
    for (forged in listOf("money_brief:", "money_brief:a/b", "money_brief:a\nb", "xmoney_brief:a", "money_brief:" + "a".repeat(65))) {
      assertEquals(emptyMap<String, Any>(), kept(forged))
    }
  }

  @Test
  fun keepsNothingForAnyOtherIntentOrValue() {
    assertEquals(emptyMap<String, Any>(), ReminderIntentExtras.keep("android.intent.action.MAIN", bundle("payload" to "log")))
    assertEquals(emptyMap<String, Any>(), ReminderIntentExtras.keep("SELECT_NOTIFICATION", bundle("payload" to "anything")))
    assertEquals(
      mapOf("payload" to "start"),
      ReminderIntentExtras.keep("SELECT_FOREGROUND_NOTIFICATION", bundle("payload" to "start", "actionId" to "delete_everything")),
    )
  }
}
