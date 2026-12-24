package com.seejaye.flash_ink

import android.app.NotificationManager
import android.content.Context
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "flash_ink/app_badge"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "setBadgeCount" -> {
                    val count = call.argument<Int>("count") ?: 0
                    val clearDelivered = call.argument<Boolean>("clearDelivered") ?: (count <= 0)
                    if (count <= 0 || clearDelivered) {
                        val manager =
                            getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                        manager?.cancelAll()
                    }
                    result.success(null)
                }
                "clearBadge" -> {
                    val manager =
                        getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                    manager?.cancelAll()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }
}
