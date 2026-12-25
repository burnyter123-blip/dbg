package dev.gnm.rdbg_app

import android.Manifest
import android.app.Activity
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

class Speech(private val context: Context, private val channel: MethodChannel) :
    MethodChannel.MethodCallHandler, RecognitionListener {
    private var recognizer: SpeechRecognizer? = null
    private var session = 0
    private var lastLevel = 0L

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isAvailable" -> result.success(SpeechRecognizer.isRecognitionAvailable(context))
            "languages" -> languages(result)
            "start" -> start(call.argument<Int>("session")!!, call.argument<String>("language"), result)
            "finish" -> {
                recognizer?.stopListening()
                result.success(null)
            }
            "cancel" -> {
                end()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun start(id: Int, language: String?, result: MethodChannel.Result) {
        Host.request(context, listOf(Manifest.permission.RECORD_AUDIO)) { granted ->
            if (!granted) {
                result.error("permission", NOT_ALLOWED, null)
                return@request
            }
            end()
            session = id
            recognizer = SpeechRecognizer.createSpeechRecognizer(context).also {
                it.setRecognitionListener(this)
                it.startListening(request(language))
            }
            result.success(null)
        }
    }

    private fun request(language: String?) = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
        putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
        putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
        putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
        putExtra(RecognizerIntent.EXTRA_CALLING_PACKAGE, context.packageName)
        if (language != null) {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, language)
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            val own = ArrayList(ownLanguages())
            putExtra(RecognizerIntent.EXTRA_ENABLE_LANGUAGE_DETECTION, true)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_DETECTION_ALLOWED_LANGUAGES, own)
            putExtra(RecognizerIntent.EXTRA_ENABLE_LANGUAGE_SWITCH, RecognizerIntent.LANGUAGE_SWITCH_BALANCED)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_SWITCH_ALLOWED_LANGUAGES, own)
        }
    }

    private fun ownLanguages(): List<String> {
        val locales = context.resources.configuration.locales
        return (0 until locales.size()).map { locales[it].toLanguageTag() }
    }

    private fun describe(tag: String): Map<String, String> {
        val locale = Locale.forLanguageTag(tag)
        val name = locale.getDisplayName(locale).replaceFirstChar { it.titlecase(locale) }
        return mapOf("tag" to tag, "name" to name)
    }

    private fun languages(result: MethodChannel.Result) {
        val own = ownLanguages()
        val answer = { supported: List<String> ->
            val all = (own + supported.sorted()).distinct()
            result.success(mapOf("own" to own.map(::describe), "all" to all.map(::describe)))
        }
        val details = RecognizerIntent.getVoiceDetailsIntent(context) ?: return answer(emptyList())
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                answer(getResultExtras(true).getStringArrayList(RecognizerIntent.EXTRA_SUPPORTED_LANGUAGES).orEmpty())
            }
        }
        context.sendOrderedBroadcast(details, null, receiver, null, Activity.RESULT_OK, null, null)
    }

    private fun end() {
        recognizer?.apply {
            cancel()
            destroy()
        }
        recognizer = null
    }

    private fun tell(event: String, value: Any?) {
        channel.invokeMethod(event, mapOf("session" to session, "value" to value))
    }

    private fun heard(results: Bundle?) = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull().orEmpty()

    override fun onPartialResults(partialResults: Bundle?) {
        val text = heard(partialResults)
        if (text.isNotEmpty()) tell("partial", text)
    }

    override fun onResults(results: Bundle?) {
        val text = heard(results)
        end()
        tell("final", text)
    }

    override fun onRmsChanged(rmsdB: Float) {
        val now = SystemClock.elapsedRealtime()
        if (now - lastLevel < LEVEL_PERIOD_MS) return
        lastLevel = now
        tell("level", ((rmsdB - QUIET_DB) / (LOUD_DB - QUIET_DB)).coerceIn(0f, 1f).toDouble())
    }

    override fun onError(error: Int) {
        if (recognizer == null) return
        end()
        when (error) {
            SpeechRecognizer.ERROR_NO_MATCH, SpeechRecognizer.ERROR_SPEECH_TIMEOUT, SpeechRecognizer.ERROR_CLIENT ->
                tell("final", "")
            else -> tell("failed", explain(error))
        }
    }

    private fun explain(error: Int) = when (error) {
        SpeechRecognizer.ERROR_NETWORK, SpeechRecognizer.ERROR_NETWORK_TIMEOUT, SpeechRecognizer.ERROR_SERVER,
        SpeechRecognizer.ERROR_SERVER_DISCONNECTED ->
            "Android could not reach its speech recognition. Check the internet connection of the phone, " +
                "or download the language for offline use in the settings of Android."
        SpeechRecognizer.ERROR_AUDIO -> "The microphone could not be used."
        SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> NOT_ALLOWED
        SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED, SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE ->
            "Android has no speech recognition for this language on this phone."
        SpeechRecognizer.ERROR_RECOGNIZER_BUSY, SpeechRecognizer.ERROR_TOO_MANY_REQUESTS ->
            "The speech recognition of Android is busy. Try again in a moment."
        else -> "The speech recognition of Android failed (error $error)."
    }

    override fun onReadyForSpeech(params: Bundle?) = tell("ready", null)
    override fun onBeginningOfSpeech() {}
    override fun onBufferReceived(buffer: ByteArray?) {}
    override fun onEndOfSpeech() = tell("level", 0.0)
    override fun onEvent(eventType: Int, params: Bundle?) {}

    private companion object {
        const val LEVEL_PERIOD_MS = 60L
        const val QUIET_DB = -2f
        const val LOUD_DB = 10f
        const val NOT_ALLOWED = "rdbg may not use the microphone. Allow the permission \"Microphone\"."
    }
}
