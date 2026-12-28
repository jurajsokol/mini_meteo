package sk.minimeteo.mini_meteo

import android.R.color
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        WidgetRefreshJob.uiActive = false
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        WidgetRefreshJob.uiActive = true
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MeteoWidget.CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "ready") WidgetRefreshJob.awaitRefresh(result)
                else MeteoWidget.handle(applicationContext, call, result)
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "sk.minimeteo/colors")
            .setMethodCallHandler { call, result ->
                when {
                    call.method != "palette" -> result.notImplemented()
                    Build.VERSION.SDK_INT < Build.VERSION_CODES.S -> result.success(null)
                    else -> result.success(
                        mapOf(
                            "light" to getColor(color.system_accent1_600),
                            "dark" to getColor(color.system_accent1_200),
                            "lightContainer" to getColor(color.system_accent1_100),
                            "darkContainer" to getColor(color.system_accent1_700),
                        )
                    )
                }
            }
    }
}
