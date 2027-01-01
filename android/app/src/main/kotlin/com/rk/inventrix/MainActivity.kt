package com.rk.inventrix

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        LicensingChannel(applicationContext)
            .register(flutterEngine.dartExecutor.binaryMessenger)
        InstallerChannel(applicationContext)
            .register(flutterEngine.dartExecutor.binaryMessenger)
    }
}
