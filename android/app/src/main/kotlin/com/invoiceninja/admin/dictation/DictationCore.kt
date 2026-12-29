package com.invoiceninja.admin.dictation

import java.util.Locale

/** The pure half of dictation (docs/ai-assistant.md § Dictation), tested on
 * the JVM: the language to listen in, and the recognizer's codes in the
 * channel's words. */
object DictationCore {
  /**
   * The app's language as the device has it ("en" is en-AU for an Australian);
   * a region the app names (pt_BR) is what the user picked. Null leaves it to
   * the speech service.
   */
  fun language(wanted: String, device: List<String>): String? {
    val tag = wanted.replace('_', '-')
    val language = primary(tag)
    if (language.isEmpty()) return null
    if (Locale.forLanguageTag(tag).country.isNotEmpty()) return tag
    return device.firstOrNull { primary(it) == language } ?: tag
  }

  private fun primary(tag: String): String =
      tag.replace('_', '-').substringBefore('-').lowercase(Locale.ROOT).let { if (it == "no") "nb" else it }

  /** `onRmsChanged` runs from about -2 to 10. */
  fun level(rmsDb: Float): Double =
      if (rmsDb.isNaN()) 0.0 else ((rmsDb + 2.0) / 12.0).coerceIn(0.0, 1.0)

  /** `SpeechRecognizer.ERROR_*`. [heard]: words came first, so it is only the
   * end of them. */
  fun ending(error: Int, heard: Boolean): String =
      when {
        error == INSUFFICIENT_PERMISSIONS -> "denied"
        heard -> "done"
        error == SPEECH_TIMEOUT || error == NO_MATCH -> "nothing"
        else -> "failed"
      }

  /**
   * Whether Android will not ask again. It wants an explanation
   * (`shouldShowRequestPermissionRationale`) after the first refusal and stops
   * wanting one at the last; a prompt closed with Back, and an "Only this
   * time" that ran out, never made it want one.
   */
  fun refusedForGood(granted: Boolean, rationaleBefore: Boolean, rationaleAfter: Boolean): Boolean =
      !granted && rationaleBefore && !rationaleAfter

  /** The service has no such language: worth one more try in its own. */
  fun isLanguageError(error: Int): Boolean = error == LANGUAGE_NOT_SUPPORTED || error == LANGUAGE_UNAVAILABLE

  // SpeechRecognizer's own, the last two of which came with API 31.
  const val SPEECH_TIMEOUT = 6
  const val NO_MATCH = 7
  const val INSUFFICIENT_PERMISSIONS = 9
  const val LANGUAGE_NOT_SUPPORTED = 12
  const val LANGUAGE_UNAVAILABLE = 13
}
