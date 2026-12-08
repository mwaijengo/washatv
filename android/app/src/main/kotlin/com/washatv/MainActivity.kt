package com.washatv

import android.content.Intent
import android.os.Bundle
import android.view.WindowManager
import com.washatv.player.NativeStreamPlayer
import com.washatv.security.SecureClient
import com.washatv.security.SecureClientException
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    private val secureChannel = "com.washatv/secure"
    private var streamPlayer: NativeStreamPlayer? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        streamPlayer?.detach()
        streamPlayer = NativeStreamPlayer(this, flutterEngine).also { it.attach() }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, secureChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "findCaptureApps" -> result.success(
                        CaptureProtection.findEnabledCaptureApps(this).map {
                            mapOf("packageName" to it.packageName, "label" to it.label)
                        },
                    )
                    "openCaptureAppSettings" -> {
                        val packageName = call.argument<String>("packageName")
                        if (packageName == null || CaptureProtection.findEnabledCaptureApps(this)
                                .none { it.packageName == packageName }
                        ) {
                            result.error("invalid_package", "No enabled capture app found", null)
                        } else {
                            val intent = Intent(
                                android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                android.net.Uri.parse("package:$packageName"),
                            )
                            runCatching { startActivity(intent) }
                                .onSuccess { result.success(null) }
                                .onFailure { result.error("settings_failed", it.message, null) }
                        }
                    }
                    "setSecure" -> {
                        val secure = call.argument<Boolean>("secure") ?: true
                        if (secure) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        }
                        result.success(null)
                    }
                    "signSession" -> {
                        val challenge = call.argument<String>("challenge").orEmpty()
                        val deviceId = call.argument<String>("deviceId").orEmpty()
                        try {
                            result.success(SecureClient.signSession(applicationContext, challenge, deviceId))
                        } catch (e: SecureClientException) {
                            result.error(e.code, e.message, null)
                        } catch (e: Exception) {
                            result.error("sign_failed", "Unable to sign session", null)
                        }
                    }
                    "openSealed" -> {
                        val sessionId = call.argument<String>("sessionId").orEmpty()
                        val deviceId = call.argument<String>("deviceId").orEmpty()
                        val sealed = call.argument<String>("sealed").orEmpty()
                        try {
                            result.success(SecureClient.openSealed(sessionId, deviceId, sealed))
                        } catch (e: Exception) {
                            result.error("open_failed", "Unable to open playback payload", null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        streamPlayer?.detach()
        streamPlayer = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
