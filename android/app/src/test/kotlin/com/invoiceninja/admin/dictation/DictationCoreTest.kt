package com.invoiceninja.admin.dictation

import android.speech.SpeechRecognizer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Dictation's pure half (docs/ai-assistant.md § Dictation). */
class DictationCoreTest {
  @Test
  fun theAppsLanguageAsTheDeviceHasIt() {
    assertEquals("en-AU", DictationCore.language("en", listOf("en-AU")))
    assertEquals("de-AT", DictationCore.language("de", listOf("en-US", "de-AT")))
    assertEquals("de", DictationCore.language("de", listOf("en-US")))
    assertEquals("pt-BR", DictationCore.language("pt_BR", listOf("pt-PT")))
    assertEquals("zh-TW", DictationCore.language("zh_TW", listOf("zh-Hans-CN")))
    assertNull(DictationCore.language("", listOf("en-US")))
  }

  @Test
  fun howLoud() {
    assertEquals(0.0, DictationCore.level(-2f), 0.001)
    assertEquals(0.5, DictationCore.level(4f), 0.001)
    assertEquals(1.0, DictationCore.level(40f), 0.001)
    assertEquals(0.0, DictationCore.level(Float.NaN), 0.001)
  }

  @Test
  fun whyItEnded() {
    assertEquals("nothing", DictationCore.ending(SpeechRecognizer.ERROR_NO_MATCH, heard = false))
    assertEquals("nothing", DictationCore.ending(SpeechRecognizer.ERROR_SPEECH_TIMEOUT, heard = false))
    assertEquals("done", DictationCore.ending(SpeechRecognizer.ERROR_NO_MATCH, heard = true))
    assertEquals("denied", DictationCore.ending(SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS, heard = true))
    assertEquals("failed", DictationCore.ending(SpeechRecognizer.ERROR_NETWORK, heard = false))
  }

  @Test
  fun refusedForGoodOnlyAtTheLastRefusal() {
    // "Only this time" and Allow; then the first refusal, and the last.
    assertFalse(DictationCore.refusedForGood(true, false, false))
    assertFalse(DictationCore.refusedForGood(false, false, true))
    assertTrue(DictationCore.refusedForGood(false, true, false))
    // Back closed the prompt.
    assertFalse(DictationCore.refusedForGood(false, false, false))
    assertFalse(DictationCore.refusedForGood(false, true, true))
  }

  @Test
  fun aLanguageTheServiceHasNot() {
    assertTrue(DictationCore.isLanguageError(SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED))
    assertTrue(DictationCore.isLanguageError(SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE))
    assertFalse(DictationCore.isLanguageError(SpeechRecognizer.ERROR_NETWORK))
  }
}
