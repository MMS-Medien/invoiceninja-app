package com.invoiceninja.admin.wear

import android.app.Application
import android.content.Context
import android.util.Log
import androidx.wear.phone.interactions.notifications.BridgingConfig
import androidx.wear.phone.interactions.notifications.BridgingManager

class WearApp : Application() {
  override fun onCreate() {
    super.onCreate()
    try {
      BridgingManager.fromContext(this).setConfig(bridging(this))
    } catch (e: Exception) {
      Log.w("WearApp", "Bridging not turned off", e)
    }
  }

  companion object {
    /** `MoneyBriefMessages.BRIDGE_TAG` on the phone; `money_brief_wear_tag_test.dart` holds the two together. */
    const val MONEY_BRIEF_TAG = "money_brief"

    /**
     * D9: the watch posts its own running timer (an Ongoing Activity), so the
     * phone app's timer notification is not bridged here as a second one.
     * Nothing of the phone's is, but the money brief's morning message, which
     * the watch has none of (docs/watch-apps.md).
     */
    fun bridging(context: Context): BridgingConfig =
        BridgingConfig.Builder(context, false).addExcludedTag(MONEY_BRIEF_TAG).build()
  }
}
