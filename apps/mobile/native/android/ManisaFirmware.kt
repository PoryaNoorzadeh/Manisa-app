package com.manisa.manisa_mobile

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import chip.devicecontroller.ChipDeviceController
import chip.devicecontroller.InvokeCallback
import chip.devicecontroller.ReportCallback
import chip.devicecontroller.model.ChipAttributePath
import chip.devicecontroller.model.ChipEventPath
import chip.devicecontroller.model.ChipPathId
import chip.devicecontroller.model.InvokeElement
import chip.devicecontroller.model.NodeState
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.atomic.AtomicBoolean
import matter.tlv.AnonymousTag
import matter.tlv.ContextSpecificTag
import matter.tlv.TlvReader
import matter.tlv.TlvWriter

internal object ManisaFirmware {
    private const val BASIC = 0x28L
    private const val PROVIDER = 0x29L
    private const val REQUESTOR = 0x2aL
    private const val UPDATE_STATE = 2L
    private const val CHANNEL = "manisa-device-updates"

    fun read(controller: ChipDeviceController, pointer: Long, result: MethodChannel.Result) {
        val fields = listOf(2L, 4L, 7L, 9L, 10L)
        val paths = fields.map { ChipAttributePath.newInstance(0, BASIC, it) } +
            ChipAttributePath.newInstance(
                ChipPathId.forWildcard(), ChipPathId.forId(REQUESTOR), ChipPathId.forId(UPDATE_STATE),
            )
        readPaths(controller, pointer, paths, result) { report ->
            val basic = requireNotNull(report.getEndpointState(0)?.getClusterState(BASIC))
            fun reader(id: Long) = TlvReader(requireNotNull(basic.getAttributeState(id)?.tlv))
            val requestor = report.endpointStates.entries.sortedBy { it.key }.firstNotNullOfOrNull { (ep, endpoint) ->
                val data = endpoint.getClusterState(REQUESTOR)?.getAttributeState(UPDATE_STATE)?.tlv
                data?.let { ep to TlvReader(it).getUByte(AnonymousTag).toInt() }
            }
            result.success(mapOf(
                "vendorId" to reader(2L).getUShort(AnonymousTag).toInt(),
                "productId" to reader(4L).getUShort(AnonymousTag).toInt(),
                "hardwareVersion" to reader(7L).getUShort(AnonymousTag).toInt(),
                "build" to reader(9L).getUInt(AnonymousTag).toLong(),
                "version" to reader(10L).getString(AnonymousTag),
                "requestorEndpoint" to requestor?.first,
                "updateState" to requestor?.second,
            ))
        }
    }

    private fun readPaths(
        controller: ChipDeviceController,
        pointer: Long,
        paths: List<ChipAttributePath>,
        result: MethodChannel.Result,
        onReport: (NodeState) -> Unit,
    ) {
        val finished = AtomicBoolean()
        controller.readPath(object : ReportCallback {
            override fun onError(attributePath: ChipAttributePath?, eventPath: ChipEventPath?, ex: Exception) {
                if (finished.compareAndSet(false, true)) result.error("matter_ota_read_failed", ex.message, null)
            }

            override fun onReport(nodeState: NodeState) {
                if (!finished.compareAndSet(false, true)) return
                try {
                    onReport(nodeState)
                } catch (error: Exception) {
                    result.error("matter_ota_read_failed", error.message, null)
                }
            }
        }, pointer, paths, null, false, 0)
    }

    fun announce(
        controller: ChipDeviceController,
        requestorPointer: Long,
        requestorEndpoint: Int,
        providerNodeId: Long,
        providerEndpoint: Int,
        providerVendorId: Int,
        result: MethodChannel.Result,
    ) {
        val writer = TlvWriter()
        writer.startStructure(AnonymousTag)
        writer.put(ContextSpecificTag(0), providerNodeId.toULong())
        writer.put(ContextSpecificTag(1), providerVendorId.toUShort())
        writer.put(ContextSpecificTag(2), 1.toUByte()) // UpdateAvailable
        writer.put(ContextSpecificTag(4), providerEndpoint.toUShort())
        writer.endStructure()
        val finished = AtomicBoolean()
        val invoke = InvokeElement.newInstance(requestorEndpoint, REQUESTOR, 0L, writer.getEncoded(), null)
        controller.invoke(object : InvokeCallback {
            override fun onError(ex: Exception?) {
                if (finished.compareAndSet(false, true)) result.error("matter_ota_announce_failed", ex?.message, null)
            }
            override fun onResponse(invokeElement: InvokeElement?, successCode: Long) {
                if (!finished.compareAndSet(false, true)) return
                if (successCode == 0L) result.success(null)
                else result.error("matter_ota_announce_failed", "Matter command returned error", successCode)
            }
        }, requestorPointer, invoke, 0, 10000)
    }

    fun requireProvider(
        controller: ChipDeviceController,
        pointer: Long,
        endpoint: Int,
        result: MethodChannel.Result,
        ready: () -> Unit,
    ) {
        val revision = 0xfffdL
        readPaths(controller, pointer, listOf(ChipAttributePath.newInstance(endpoint, PROVIDER, revision)), result) {
            requireNotNull(it.getEndpointState(endpoint)?.getClusterState(PROVIDER)?.getAttributeState(revision)?.tlv)
            ready()
        }
    }

    fun enableNotifications(activity: MainActivity) {
        if (Build.VERSION.SDK_INT >= 33 &&
            activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 9108)
        }
    }

    fun schedule(context: Context) {
        val scheduler = context.getSystemService(JobScheduler::class.java)
        val jobId = 9108
        if (scheduler.getPendingJob(jobId) != null) return
        scheduler.schedule(JobInfo.Builder(jobId, ComponentName(context, ManisaFirmwareJob::class.java))
            .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
            .setPersisted(true)
            .setPeriodic(15 * 60 * 1000L)
            .build())
    }

    fun notify(context: Context, call: MethodCall) {
        val tag = call.argument<Number>("nodeId")?.toLong()?.toString() ?: return
        val digest = call.argument<String>("digest") ?: return
        val preferences = context.getSharedPreferences(CHANNEL, Context.MODE_PRIVATE)
        if (preferences.getString(tag, null) == digest) return
        val manager = context.getSystemService(NotificationManager::class.java)
        if (!manager.areNotificationsEnabled()) return
        if (Build.VERSION.SDK_INT >= 33 &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return
        val title = call.argument<String>("title") ?: return
        val body = call.argument<String>("body") ?: return
        manager.createNotificationChannel(NotificationChannel(CHANNEL, title, NotificationManager.IMPORTANCE_DEFAULT))
        if (manager.getNotificationChannel(CHANNEL)?.importance == NotificationManager.IMPORTANCE_NONE) return
        val launch = Intent(context, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val pending = PendingIntent.getActivity(context, 0, launch, PendingIntent.FLAG_IMMUTABLE)
        manager.notify(tag, 1, Notification.Builder(context, CHANNEL)
            .setSmallIcon(android.R.drawable.stat_sys_download_done)
            .setContentTitle(title)
            .setContentText(body)
            .setContentIntent(pending)
            .setAutoCancel(true)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .build())
        preferences.edit().putString(tag, digest).apply()
    }

    fun clearNotification(context: Context, nodeId: Long) {
        context.getSystemService(NotificationManager::class.java).cancel(nodeId.toString(), 1)
    }
}

/** Uses the same Dart release verification as the foreground, without starting Matter. */
class ManisaFirmwareJob : JobService() {
    private val handler = Handler(Looper.getMainLooper())
    private var engine: FlutterEngine? = null
    private var channel: MethodChannel? = null
    private var timeout: Runnable? = null

    override fun onStartJob(params: JobParameters): Boolean {
        val notifications = getSystemService(NotificationManager::class.java)
        if (!notifications.areNotificationsEnabled()) return false
        return try {
            val backgroundEngine = FlutterEngine(applicationContext)
            engine = backgroundEngine
            val methods = MethodChannel(backgroundEngine.dartExecutor.binaryMessenger,
                "com.manisa/firmware_notifications")
            channel = methods
            methods.setMethodCallHandler { call, result ->
                when (call.method) {
                    "notifyFirmware" -> {
                        ManisaFirmware.notify(this, call)
                        result.success(null)
                    }
                    "clearFirmwareNotification" -> {
                        call.argument<Number>("nodeId")?.let { ManisaFirmware.clearNotification(this, it.toLong()) }
                        result.success(null)
                    }
                    "finished" -> {
                        result.success(null)
                        handler.post {
                            if (engine === backgroundEngine) {
                                release()
                                jobFinished(params, false)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
            timeout = Runnable {
                release()
                jobFinished(params, false)
            }.also { handler.postDelayed(it, 120_000L) }
            val bundle = FlutterInjector.instance().flutterLoader().findAppBundlePath()
            backgroundEngine.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint(bundle, "manisaFirmwareBackground"),
            )
            true
        } catch (_: Exception) {
            release()
            false
        }
    }

    override fun onStopJob(params: JobParameters): Boolean {
        release()
        return true
    }

    override fun onDestroy() {
        release()
        super.onDestroy()
    }

    private fun release() {
        timeout?.let { handler.removeCallbacks(it) }
        timeout = null
        channel?.setMethodCallHandler(null)
        channel = null
        engine?.destroy()
        engine = null
    }
}
