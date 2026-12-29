package com.invoiceninja.admin.wear

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** Which of the phone's notifications reach the watch (docs/watch-apps.md). */
@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class, sdk = [35])
class BridgingTest {
  @Test
  fun onlyTheMoneyBriefIsLetThrough() {
    val config = WearApp.bridging(ApplicationProvider.getApplicationContext())
    // Off by default, so the phone's timer (which has no tag) stays off.
    assertFalse(config.isBridgingEnabled)
    assertEquals(setOf("money_brief"), config.excludedTags)
  }
}
