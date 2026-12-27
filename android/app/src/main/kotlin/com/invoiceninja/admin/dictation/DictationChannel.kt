package com.invoiceninja.admin.dictation

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * `invoice_ninja/dictation` (`ChannelDictation` in Dart) on Android: what the
 * user says to the AI assistant, as text, through the phone's own speech
 * service (docs/ai-assistant.md § Dictation).
 *
 * That service, usually Google's, listens; the app never holds the sound. It
 * may use its servers, which the app's own explanation says before the prompt.
 * Neither the words nor an error's text is ever logged. A phone with no such
 * service has no microphone button. Activity-scoped: the prompt needs one.
 * The pure parts are [DictationCore], tested on the JVM.
 */
class DictationChannel(private val activity: Activity, messenger: BinaryMessenger) {
  private val channel = MethodChannel(messenger, CHANNEL)
  private var pendingRequest: MethodChannel.Result? = null
  private var recognizer: SpeechRecognizer? = null

  init {
    channel.setMethodCallHandler { call, result ->
      when (call.method) {
        "status" -> result.success(mapOf("access" to access(), "onDevice" to false))
        "request" -> request(result)
        "start" -> {
          release()
          if (access() != "granted") {
            result.success(false)
          } else {
            val wanted = call.argument<String>("locale") ?: ""
            listen(call.argument<Number>("id")?.toInt() ?: 0, DictationCore.language(wanted, deviceLanguages()))
            result.success(true)
          }
        }
        "stop" -> {
          recognizer?.stopListening()
          result.success(null)
        }
        "cancel" -> {
          release()
          result.success(null)
        }
        else -> result.notImplemented()
      }
    }
  }

  private fun deviceLanguages(): List<String> {
    val locales = activity.resources.configuration.locales
    return (0 until locales.size()).map { locales[it].toLanguageTag() }
  }

  private fun granted(): Boolean =
      activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

  private fun prefs() = activity.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

  /** Refused is "denied" only once Android will not ask again: until then the
   * button may ask. */
  private fun access(): String =
      when {
        !SpeechRecognizer.isRecognitionAvailable(activity) -> "unavailable"
        granted() -> "granted"
        prefs().getBoolean(ASKED, false) &&
            !activity.shouldShowRequestPermissionRationale(Manifest.permission.RECORD_AUDIO) -> "denied"
        else -> "notAsked"
      }

  private fun request(result: MethodChannel.Result) {
    // The prompt is up already: this one answers with where it stands.
    if (access() != "notAsked" || pendingRequest != null) return result.success(access())
    pendingRequest = result
    activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), REQUEST_CODE)
  }

  /** From [Activity.onRequestPermissionsResult]; whether it was ours. A
   * prompt dismissed without an answer (no results) leaves it not asked. */
  fun onPermissionResult(requestCode: Int, grantResults: IntArray): Boolean {
    if (requestCode != REQUEST_CODE) return false
    if (grantResults.isNotEmpty()) prefs().edit().putBoolean(ASKED, true).apply()
    pendingRequest?.success(access())
    pendingRequest = null
    return true
  }

  private fun listen(id: Int, language: String?) {
    val service = SpeechRecognizer.createSpeechRecognizer(activity)
    recognizer = service
    service.setRecognitionListener(Listener(id, language, service))
    service.startListening(
        Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
          putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
          putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
          putExtra(RecognizerIntent.EXTRA_CALLING_PACKAGE, activity.packageName)
          if (language != null) putExtra(RecognizerIntent.EXTRA_LANGUAGE, language)
        })
  }

  private inner class Listener(
      private val id: Int,
      private val language: String?,
      private val service: SpeechRecognizer,
  ) : RecognitionListener {
    private var heard = false

    /** A late callback of one already replaced says nothing. */
    private val current: Boolean
      get() = recognizer === service

    private fun send(event: Map<String, Any?>) = channel.invokeMethod("event", event + ("id" to id))

    private fun words(results: Bundle?, settled: Boolean) {
      val text = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull() ?: ""
      if (text.isBlank()) return
      heard = true
      send(mapOf("type" to "words", "text" to text, "settled" to settled))
    }

    private fun end(reason: String) {
      release()
      send(mapOf("type" to "ended", "reason" to reason))
    }

    override fun onPartialResults(partialResults: Bundle?) {
      if (current) words(partialResults, settled = false)
    }

    override fun onResults(results: Bundle?) {
      if (!current) return
      words(results, settled = true)
      end(if (heard) "done" else "nothing")
    }

    override fun onError(error: Int) {
      if (!current) return
      if (!heard && language != null && DictationCore.isLanguageError(error)) {
        release()
        return listen(id, null)
      }
      end(DictationCore.ending(error, heard))
    }

    override fun onRmsChanged(rmsdB: Float) {
      if (current) send(mapOf("type" to "level", "level" to DictationCore.level(rmsdB)))
    }

    override fun onReadyForSpeech(params: Bundle?) {}

    override fun onBeginningOfSpeech() {}

    override fun onBufferReceived(buffer: ByteArray?) {}

    override fun onEndOfSpeech() {}

    override fun onEvent(eventType: Int, params: Bundle?) {}
  }

  private fun release() {
    val service = recognizer ?: return
    recognizer = null
    service.destroy()
  }

  fun dispose() {
    channel.setMethodCallHandler(null)
    release()
    pendingRequest?.success(access())
    pendingRequest = null
  }

  companion object {
    /** Same name as `ChannelDictation.kChannel`. */
    const val CHANNEL = "invoice_ninja/dictation"
    private const val PREFS = "dictation"
    private const val ASKED = "asked"
    private const val REQUEST_CODE = 7362
  }
}
