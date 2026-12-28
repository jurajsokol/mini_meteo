package sk.minimeteo.mini_meteo

import android.app.job.JobParameters
import android.app.job.JobService
import android.os.Handler
import android.os.Looper
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

// Run the same Dart authentication and e-paper code when no activity is alive.
class WidgetRefreshJob : JobService() {
    companion object {
        var uiActive = false
        private var refreshing = false
        private val waiting = mutableListOf<MethodChannel.Result>()

        // Supabase rotates refresh tokens. Let the worker finish before the UI restores.
        fun awaitRefresh(result: MethodChannel.Result) {
            if (refreshing) waiting.add(result) else result.success(null)
        }
    }

    private val handler = Handler(Looper.getMainLooper())
    private var engine: FlutterEngine? = null
    private var active: JobParameters? = null

    override fun onStartJob(params: JobParameters): Boolean {
        if (uiActive || refreshing || MeteoWidget.station(this) == null) return false
        active = params
        refreshing = true
        try {
            val worker = FlutterEngine(applicationContext)
            engine = worker
            MethodChannel(worker.dartExecutor.binaryMessenger, MeteoWidget.CHANNEL)
                .setMethodCallHandler { call, result ->
                    if (call.method == "finish") {
                        result.success(null)
                        handler.post { finish(params) }
                    } else {
                        MeteoWidget.handle(this, call, result)
                    }
                }
            val bundle = FlutterInjector.instance().flutterLoader().findAppBundlePath()
            worker.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint(bundle, "widgetMain"))
            handler.postDelayed({ finish(params) }, 90000)
            return true
        } catch (_: Exception) {
            release()
            return false
        }
    }

    private fun finish(params: JobParameters) {
        if (active !== params) return
        release()
        jobFinished(params, false)
    }

    override fun onStopJob(params: JobParameters): Boolean {
        release()
        return false
    }

    private fun release() {
        active = null
        handler.removeCallbacksAndMessages(null)
        engine?.destroy()
        engine = null
        refreshing = false
        waiting.forEach { it.success(null) }
        waiting.clear()
    }
}
