package org.noct.noct

import android.content.ComponentName
import android.content.pm.PackageManager
import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "noct/privacy")
            .setMethodCallHandler { call, result ->
                if (call.method != "icon" || call.arguments !is Boolean) {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val calculator = call.arguments == true
                val enable = if (calculator) "CalculatorLauncher" else "NoctLauncher"
                val disable = if (calculator) "NoctLauncher" else "CalculatorLauncher"
                try {
                    // Enable the replacement before hiding the current launcher.
                    setAlias(enable, PackageManager.COMPONENT_ENABLED_STATE_ENABLED)
                    setAlias(disable, PackageManager.COMPONENT_ENABLED_STATE_DISABLED)
                    result.success(null)
                } catch (_: RuntimeException) {
                    result.error("ICON", "Launcher unavailable", null)
                }
            }
    }

    private fun setAlias(alias: String, state: Int) {
        packageManager.setComponentEnabledSetting(
            ComponentName(this, "$packageName.$alias"), state, PackageManager.DONT_KILL_APP
        )
    }
}
