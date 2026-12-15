package com.zyq1120.tv_show

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tv_show/startup")
            .setMethodCallHandler { call, result ->
                if (call.method == "setEnabled" && call.arguments is Boolean) {
                    getSharedPreferences("startup", MODE_PRIVATE).edit()
                        .putBoolean("enabled", call.arguments as Boolean).apply()
                    result.success(true)
                } else {
                    result.notImplemented()
                }
            }
    }
}

class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED) return
        if (!context.getSharedPreferences("startup", Context.MODE_PRIVATE)
                .getBoolean("enabled", false)) return
        context.startActivity(Intent(context, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }
}
