package com.jxmoore.rxstash

import android.app.ActivityManager
import android.content.Context
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // "rxstash/memory" (#47): free memory, so the local AI model isn't
        // loaded on a device that can't hold it.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "rxstash/memory")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "availableBytes" -> {
                        val manager =
                            getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
                        if (manager == null) {
                            result.success(null)
                        } else {
                            val info = ActivityManager.MemoryInfo()
                            manager.getMemoryInfo(info)
                            result.success(info.availMem)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
