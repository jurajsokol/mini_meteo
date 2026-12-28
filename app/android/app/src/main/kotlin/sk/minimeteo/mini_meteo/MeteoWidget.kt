package sk.minimeteo.mini_meteo

import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.BitmapFactory
import android.graphics.Color
import android.text.format.DateFormat
import android.util.AtomicFile
import android.util.Base64
import android.view.View
import android.widget.RemoteViews
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.File
import java.util.Date

class MeteoWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        val snapshot = read(context)
        render(context, manager, ids, snapshot)
        if (snapshot != null && !WidgetRefreshJob.uiActive) {
            val job = JobInfo.Builder(JOB_ID, ComponentName(context, WidgetRefreshJob::class.java))
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .build()
            context.getSystemService(JobScheduler::class.java).schedule(job)
        }
    }

    override fun onDisabled(context: Context) {
        context.getSystemService(JobScheduler::class.java).cancel(JOB_ID)
    }

    companion object {
        const val CHANNEL = "sk.minimeteo/widget"
        private const val JOB_ID = 53814

        // Only the rendered display and its station metadata go into this private cache.
        private fun cache(context: Context) =
            AtomicFile(File(context.noBackupFilesDir, "widget.json"))

        private fun read(context: Context): JSONObject? = runCatching {
            JSONObject(String(cache(context).readFully(), Charsets.UTF_8))
        }.getOrNull()

        fun station(context: Context) = read(context)?.optString("id")

        fun handle(context: Context, call: io.flutter.plugin.common.MethodCall, result: MethodChannel.Result) {
            try {
                when (call.method) {
                    "current" -> {
                        val row = read(context)
                        result.success(row?.let { mapOf("id" to it.getString("id"), "name" to it.getString("name")) })
                    }
                    "publish", "clear" -> {
                        val file = cache(context)
                        val row = if (call.method == "clear") {
                            file.delete()
                            null
                        } else {
                            val data = JSONObject(call.arguments as Map<*, *>)
                            val stream = file.startWrite()
                            try {
                                stream.write(data.toString().toByteArray())
                                file.finishWrite(stream)
                            } catch (e: Exception) {
                                file.failWrite(stream)
                                throw e
                            }
                            data
                        }
                        val manager = AppWidgetManager.getInstance(context)
                        val ids = manager.getAppWidgetIds(ComponentName(context, MeteoWidget::class.java))
                        if (ids.isNotEmpty()) render(context, manager, ids, row)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error("widget", "Widget cache unavailable", null)
            }
        }

        private fun render(context: Context, manager: AppWidgetManager, ids: IntArray, row: JSONObject?) {
            val views = RemoteViews(context.packageName, R.layout.meteo_widget)
            val open = Intent(context, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            views.setOnClickPendingIntent(android.R.id.background, PendingIntent.getActivity(
                context, 0, open, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
            ))
            val png = row?.optString("png").orEmpty()
            val image = if (png.isEmpty()) null else runCatching {
                val bytes = Base64.decode(png, Base64.DEFAULT)
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
            }.getOrNull()
            if (row != null) {
                views.setTextViewText(R.id.station, row.optString("name"))
                views.setTextViewText(R.id.empty, context.getString(R.string.widget_waiting))
            }
            views.setViewVisibility(R.id.empty, if (image == null) View.VISIBLE else View.GONE)
            views.setViewVisibility(R.id.replica, if (image == null) View.GONE else View.VISIBLE)
            val light = image != null && row?.optBoolean("dark", true) == false
            views.setInt(android.R.id.background, "setBackgroundResource",
                if (light) R.drawable.meteo_widget_light else R.drawable.meteo_widget_dark)
            views.setTextColor(R.id.station, if (light) Color.BLACK else Color.WHITE)
            views.setTextColor(R.id.reading_time, if (light) 0xFF815900.toInt() else 0xFFFFCD35.toInt())
            views.setTextViewText(R.id.reading_time, "")
            if (image != null && row != null) {
                val measured = Date(row.optLong("time"))
                val time = DateFormat.getTimeFormat(context).format(measured)
                val date = DateFormat.format("d MMM", measured)
                views.setTextViewText(R.id.reading_time, "$date · $time")
                views.setImageViewBitmap(R.id.replica, image)
                views.setContentDescription(R.id.replica, row.optString("summary"))
            }
            manager.updateAppWidget(ids, views)
        }
    }
}
