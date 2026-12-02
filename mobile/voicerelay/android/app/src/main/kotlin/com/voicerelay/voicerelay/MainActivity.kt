package com.voicerelay.voicerelay

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                val title = call.argument<String>("title") ?: "VoiceRelay"
                val text = call.argument<String>("text") ?: ""
                when (call.method) {
                    "start" -> {
                        RelayForegroundService.start(this, title, text)
                        result.success(null)
                    }
                    "update" -> {
                        RelayForegroundService.update(this, title, text)
                        result.success(null)
                    }
                    "stop" -> {
                        RelayForegroundService.stop(this)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    companion object {
        private const val CHANNEL = "com.voicerelay/notify"
    }
}
