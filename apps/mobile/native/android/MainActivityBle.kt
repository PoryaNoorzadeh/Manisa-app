package com.manisa.manisa_mobile

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.speech.RecognizerIntent
import android.util.Base64
import android.util.Log
import chip.devicecontroller.AttestationTrustStoreDelegate
import chip.devicecontroller.ChipDeviceController
import chip.devicecontroller.ClusterIDMapping.OnOff
import chip.devicecontroller.CommissionParameters
import chip.devicecontroller.ControllerParams
import chip.devicecontroller.DeviceAttestation
import chip.devicecontroller.GetConnectedDeviceCallbackJni.GetConnectedDeviceCallback
import chip.devicecontroller.InvokeCallback
import chip.devicecontroller.NetworkCredentials
import chip.devicecontroller.OpenCommissioningCallback
import chip.devicecontroller.UnpairDeviceCallback
import chip.devicecontroller.ReportCallback
import chip.devicecontroller.ResubscriptionAttemptCallback
import chip.devicecontroller.SubscriptionEstablishedCallback
import chip.devicecontroller.model.ChipAttributePath
import chip.devicecontroller.model.ChipPathId
import chip.devicecontroller.model.ChipEventPath
import chip.devicecontroller.model.InvokeElement
import chip.devicecontroller.model.NodeState
import chip.platform.AndroidBleManager
import chip.platform.AndroidChipPlatform
import chip.platform.AndroidNfcCommissioningManager
import chip.platform.ChipMdnsCallbackImpl
import chip.platform.DiagnosticDataProviderImpl
import chip.platform.NsdManagerServiceBrowser
import chip.platform.NsdManagerServiceResolver
import chip.platform.PreferencesConfigurationManager
import chip.platform.PreferencesKeyValueStoreManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.Arrays
import matter.onboardingpayload.OnboardingPayloadParser
import matter.tlv.AnonymousTag
import matter.tlv.ContextSpecificTag
import matter.tlv.TlvReader
import matter.tlv.TlvWriter

/**
 * M1 Android Matter bridge.
 *
 * Commissioning deliberately follows the BLE rendezvous path used by the official Matter
 * CHIPTool: QR parse -> BLE scan by discriminator -> GATT -> pairDeviceThroughBLE -> Wi-Fi.
 * This is the same transport path already proven on the Manisa test hardware.
 */
class MainActivity : FlutterActivity(), MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
    companion object {
        // One controller per Android process, including Activity recreation.
        private var sharedPlatform: AndroidChipPlatform? = null
        private var sharedController: ChipDeviceController? = null
        private const val TAG = "ManisaMatter"
        private const val METHODS = "com.manisa/matter/methods"
        private const val EVENTS = "com.manisa/matter/events"
        private const val LEVEL_EVENTS = "com.manisa/matter/level_events"
        private const val COLOR_EVENTS = "com.manisa/matter/color_events"
        private const val ELECTRICAL_EVENTS = "com.manisa/matter/electrical_events"
        private const val SENSOR_EVENTS = "com.manisa/matter/sensor_events"
        private val SENSOR_ATTRIBUTES = listOf(
            Triple(0x0402L, 0L, "temperature"),
            Triple(0x0405L, 0L, "humidity"),
            Triple(0x0406L, 0L, "occupancy"),
            Triple(0x0045L, 0L, "contactClosed"),
        )
        private const val COLOR_CLUSTER = 0x0300L
        // Attribute id -> wire name. Values >= 0x4000 plus x/y use uint16.
        private val COLOR_ATTRIBUTES = mapOf(
            0L to "hue", 1L to "saturation", 3L to "x", 4L to "y",
            8L to "mode", 0x4000L to "enhancedHue", 0x4001L to "enhancedMode",
            0x400AL to "capabilities",
        )
        private val ELECTRICAL_ATTRIBUTES = listOf(
            Triple(0x0090L, 4L, "voltageMillivolts"),
            Triple(0x0090L, 5L, "activeCurrentMilliamps"),
            Triple(0x0090L, 8L, "activePowerMilliwatts"),
            Triple(0x0091L, 1L, "cumulativeEnergyImportedMilliwattHours"),
        )
        private const val VENDOR_ID = 0xFFF4
        private const val STATUS_OK = 0L
        private const val PERMISSION_REQUEST_MATTER = 9101
        private const val DEVICE_ATTESTATION_TIMEOUT = 600
        private const val COMMISSION_TIMEOUT_MS = 120_000L
    }

    private data class CommissionRequest(
        val setupPayload: String,
        val ssid: String,
        val password: String,
        val result: MethodChannel.Result,
        val onNetwork: Boolean = false,
    )

    private lateinit var platform: AndroidChipPlatform
    private lateinit var controller: ChipDeviceController
    private var initializationError: Throwable? = null
    private var bleCommissioner: ManisaBleCommissioner? = null
    private var eventSink: EventChannel.EventSink? = null
    private var levelEventSink: EventChannel.EventSink? = null
    private var colorEventSink: EventChannel.EventSink? = null
    private var electricalEventSink: EventChannel.EventSink? = null
    private var sensorEventSink: EventChannel.EventSink? = null
    private val pendingRemovals = mutableSetOf<Long>()
    private val removalGate = ManisaRemovalGate()
    private val powerReadTokens = mutableMapOf<Long, Any>()
    private val sensorReadTokens = mutableMapOf<Long, Any>()
    private val sensorSubscriptionPaths = mutableMapOf<Long, List<Triple<Int, Long, Long>>>()
    private val sensorHandler = Handler(Looper.getMainLooper())
    private val subscriptionIds = mutableMapOf<Pair<Long, String>, Long>()
    private val subscriptionEpochs = mutableMapOf<Pair<Long, String>, Any>()
    private val colorCapabilities = mutableMapOf<Long, Map<Int, Int>>()
    private val colorLifetimes = mutableMapOf<Long, Any>()
    private val colorSubscriptionTokens = mutableMapOf<Long, Any>()
    private val colorSubscriptionPaths = mutableMapOf<Long, List<Pair<Int, Long>>>()
    private val electricalSubscriptionPaths =
        mutableMapOf<Long, List<Triple<Int, Long, Long>>>()
    private val levelSubscriptionEndpoints = mutableMapOf<Long, List<Int>>()
    private val onOffSubscriptionEndpoints = mutableMapOf<Long, List<Int>>()
    private class CommissionAttempt(val nodeId: Long, val result: MethodChannel.Result) {
        var commissioned = false
        var timeout: Runnable? = null
    }
    private val commissionGate = ManisaCommissioningGate<CommissionAttempt>()
    private val pendingCommission: CommissionAttempt? get() = commissionGate.current
    private var pendingPermissionCommission: CommissionRequest? = null
    private val discovery by lazy { ManisaDiscovery(this) }
    private var sceneVoiceResult: MethodChannel.Result? = null
    private val sceneVoiceRequestCode = 6138
    private val sharingNodes = mutableSetOf<Long>()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "manisa/scene_voice")
            .setMethodCallHandler { call, result ->
                if (call.method == "listenFa") listenForScene(result)
                else result.notImplemented()
            }
        ManisaUpdateInstaller(this).register(flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHODS)
            .setMethodCallHandler(this)
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENTS)
            .setStreamHandler(this)
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, COLOR_EVENTS)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                    colorEventSink = events
                }
                override fun onCancel(arguments: Any?) {
                    colorEventSink = null
                }
            })
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, LEVEL_EVENTS)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                    levelEventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    levelEventSink = null
                }
            })
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, ELECTRICAL_EVENTS)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                    electricalEventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    electricalEventSink = null
                }
            })
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, SENSOR_EVENTS)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                    sensorEventSink = events
                }
                override fun onCancel(arguments: Any?) {
                    sensorEventSink = null
                }
            })
        try {
            Log.i(TAG, "Initializing Matter runtime")
            initializeMatter()
            Log.i(TAG, "Matter runtime ready")
        } catch (error: Exception) {
            initializationError = error
            Log.e(TAG, "Matter initialization failed", error)
        } catch (error: LinkageError) {
            initializationError = error
            Log.e(TAG, "Matter native library loading failed", error)
        }
    }

    private fun initializeMatter() {
        ChipDeviceController.loadJni()
        platform = sharedPlatform ?: AndroidChipPlatform(
            AndroidBleManager(applicationContext),
            AndroidNfcCommissioningManager(),
            PreferencesKeyValueStoreManager(applicationContext),
            PreferencesConfigurationManager(applicationContext),
            NsdManagerServiceResolver(
                applicationContext,
                NsdManagerServiceResolver.NsdManagerResolverAvailState(),
            ),
            NsdManagerServiceBrowser(applicationContext),
            ChipMdnsCallbackImpl(),
            DiagnosticDataProviderImpl(applicationContext),
        ).also { sharedPlatform = it }
        controller = sharedController ?: ChipDeviceController(
            ControllerParams.newBuilder()
                .setControllerVendorId(VENDOR_ID)
                .setEnableServerInteractions(true)
                .build(),
        ).also { sharedController = it }
        controller.setAttestationTrustStoreDelegate(ManisaTestAttestationTrustStore())

        controller.setCompletionListener(GenericChipDeviceListener())
        controller.startDnssd()
        Log.i(TAG, "Matter operational discovery ready; controllerNodeId=${controller.controllerNodeId}")
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        initializationError?.let { error ->
            result.error(
                "matter_initialization_failed",
                "Matter could not start: ${error.javaClass.simpleName}: ${error.message}",
                null,
            )
            return
        }
        try {
            when (call.method) {
                "isSupported" -> result.success(true)
                "commissionWifi" -> commissionWifi(call, result)
                "cancelCommissioning" -> result.success(cancelCommissioning())
                "scanWifi" -> discovery.wifi(result)
                "currentWifi" -> discovery.currentWifi(result)
                "readMatterNfc" -> discovery.nfc(result)
                "cancelDiscovery" -> { discovery.cancel(); result.success(null) }
                "openSharingWindow" -> withNodeId(call, result) { nodeId -> openSharingWindow(nodeId, result) }
                "discoverOnOffEndpoints" -> withNodeId(call, result) { nodeId ->
                    discoverOnOffEndpoints(nodeId, result, subscribe = true)
                }
                "readFirmware" -> withNodeId(call, result) { nodeId ->
                    withConnectedDevice(nodeId, result) { pointer ->
                        ManisaFirmware.read(controller, pointer, result)
                    }
                }
                "announceFirmware" -> withNodeId(call, result) { nodeId ->
                    announceFirmware(nodeId, call, result)
                }
                "enableFirmwareNotifications" -> {
                    ManisaFirmware.enableNotifications(this)
                    result.success(null)
                }
                "scheduleFirmwareChecks" -> {
                    ManisaFirmware.schedule(this)
                    result.success(null)
                }
                "notifyFirmware" -> {
                    ManisaFirmware.notify(this, call)
                    result.success(null)
                }
                "clearFirmwareNotification" -> withNodeId(call, result) { nodeId ->
                    ManisaFirmware.clearNotification(this, nodeId)
                    result.success(null)
                }
                "readDeviceTypes" -> withNodeId(call, result) { nodeId ->
                    readDeviceTypes(nodeId, result)
                }
                "readLevels" -> withNodeId(call, result) { nodeId ->
                    readLevels(nodeId, result)
                }
                "readColors" -> withNodeId(call, result) { nodeId ->
                    readColors(nodeId, result)
                }
                "setColor" -> withNodeAndEndpoint(call, result) { nodeId, endpoint ->
                    val mode = call.argument<String>("mode")
                    val first = call.argument<Number>("first")?.toInt()
                    val second = call.argument<Number>("second")?.toInt()
                    val maximum = if (mode == "hs") 254 else 65279
                    val capability = if (mode == "hs") 1 else 8
                    if ((mode != "hs" && mode != "xy") || first == null || second == null ||
                        first !in 0..maximum || second !in 0..maximum ||
                        (mode == "xy" && (second == 0 || first + second > 65536))) {
                        result.error("invalid_args", "Invalid color command", null)
                    } else if (((colorCapabilities[nodeId]?.get(endpoint) ?: 0) and capability) == 0) {
                        result.error("unsupported_color", "Read device color capabilities first", null)
                    } else {
                        invokeColor(nodeId, endpoint, mode, first, second, result)
                    }
                }
                "readPowerSources" -> withNodeId(call, result) { nodeId ->
                    readPowerSources(nodeId, result)
                }
                "readSensorMeasurements" -> withNodeId(call, result) { nodeId ->
                    readSensorMeasurements(nodeId, result)
                }
                "readElectricalMeasurements" -> withNodeId(call, result) { nodeId ->
                    readElectricalMeasurements(nodeId, result)
                }
                "setLevel" -> withNodeAndEndpoint(call, result) { nodeId, endpoint ->
                    val level = call.argument<Number>("level")?.toInt()
                    if (level == null || level !in 1..254) {
                        result.error("invalid_args", "level must be between 1 and 254", null)
                    } else {
                        invokeLevel(nodeId, endpoint, level, result)
                    }
                }
                "readOnOff" -> withNodeAndEndpoint(call, result) { nodeId, endpoint ->
                    readOnOff(nodeId, endpoint, result)
                }
                "setOnOff" -> withNodeAndEndpoint(call, result) { nodeId, endpoint ->
                    val value = call.argument<Boolean>("value")
                        ?: return@withNodeAndEndpoint result.error(
                            "invalid_args",
                            "value is required",
                            null,
                        )
                    invokeOnOff(
                        nodeId,
                        endpoint,
                        if (value) OnOff.Command.On else OnOff.Command.Off,
                        result,
                    )
                }
                "toggleOnOff" -> withNodeAndEndpoint(call, result) { nodeId, endpoint ->
                    invokeOnOff(nodeId, endpoint, OnOff.Command.Toggle, result)
                }
                "forgetDeviceLocally" -> withNodeId(call, result) { nodeId ->
                    removalGate.cancel(nodeId)
                    pendingRemovals.remove(nodeId)
                    clearDeviceTracking(nodeId)
                    result.success(null)
                }
                "resetConnection" -> withNodeId(call, result) { nodeId ->
                    try {
                        controller.shutdownSubscriptions(controller.fabricIndex, nodeId)
                    } catch (error: Exception) {
                        Log.w(TAG, "Could not close old subscriptions for nodeId=$nodeId", error)
                    }
                    clearDeviceTracking(nodeId)
                    result.success(null)
                }
                "removeDevice" -> withNodeId(call, result) { nodeId ->
                    removeDevice(nodeId, result)
                }
                else -> result.notImplemented()
            }
        } catch (error: Throwable) {
            Log.e(TAG, "Matter method ${call.method} failed", error)
            result.error("matter_exception", error.message, null)
        }
    }

    private fun commissionWifi(call: MethodCall, result: MethodChannel.Result) {
        Log.i(TAG, "commissionWifi request received")
        if (pendingCommission != null || pendingPermissionCommission != null) {
            result.error(
                "commissioning_busy",
                "Another Matter device is already being commissioned",
                null,
            )
            return
        }

        commissionGate.clearOutcome()
        val setupPayload = call.argument<String>("setupPayload")?.trim().orEmpty()
        val ssid = call.argument<String>("ssid").orEmpty()
        val password = call.argument<String>("password").orEmpty()
        val onNetwork = call.argument<Boolean>("onNetwork") == true
        if (!setupPayload.startsWith("MT:", ignoreCase = true) || (!onNetwork && ssid.isEmpty())) {
            result.error(
                "invalid_args",
                "Valid Matter setup payload and Wi-Fi SSID are required",
                null,
            )
            return
        }

        val request = CommissionRequest(setupPayload, ssid, password, result, onNetwork)
        val missingPermissions = (if (onNetwork) emptyList() else requiredMatterPermissions()).filter {
            checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED
        }
        if (missingPermissions.isNotEmpty()) {
            pendingPermissionCommission = request
            requestPermissions(missingPermissions.toTypedArray(), PERMISSION_REQUEST_MATTER)
            return
        }
        startCommissionWifi(request)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (discovery.permissionsResult(requestCode, grantResults)) return
        if (requestCode != PERMISSION_REQUEST_MATTER) return

        val pending = pendingPermissionCommission ?: return
        pendingPermissionCommission = null
        val granted = grantResults.isNotEmpty() && grantResults.all {
            it == PackageManager.PERMISSION_GRANTED
        }
        if (!granted) {
            pending.result.error(
                "matter_permission_denied",
                "Bluetooth permission is required to add a Matter device",
                null,
            )
            return
        }
        startCommissionWifi(pending)
    }

    private fun requiredMatterPermissions(): List<String> =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            listOf(
                Manifest.permission.BLUETOOTH_SCAN,
                Manifest.permission.BLUETOOTH_CONNECT,
            )
        } else {
            listOf(Manifest.permission.ACCESS_FINE_LOCATION)
        }

    private fun startCommissionWifi(request: CommissionRequest) {
        val payload = try {
            OnboardingPayloadParser().parseQrCode(request.setupPayload.uppercase())
        } catch (error: Throwable) {
            request.result.error(
                "invalid_matter_qr",
                "Matter QR payload could not be parsed",
                error.message,
            )
            return
        }

        val nodeId = nextNodeId()
        val network = NetworkCredentials.forWiFi(
            NetworkCredentials.WiFiCredentials(request.ssid, request.password),
        )
        val params = CommissionParameters.Builder()
            .setCsrNonce(null)
            .setNetworkCredentials(network)
            .setICDRegistrationInfo(null)
            .build()

        val attempt = CommissionAttempt(nodeId, request.result)
        check(commissionGate.begin(attempt))
        attempt.timeout = Runnable {
            if (pendingCommission !== attempt) return@Runnable
            if (attempt.commissioned) completeCommission(attempt, emptyList<Any>())
            else failPendingCommission(attempt, "commissioning_timeout", "Matter commissioning timed out; retry is available", null)
        }.also { sensorHandler.postDelayed(it, COMMISSION_TIMEOUT_MS) }
        try {
            controller.setCompletionListener(commissioningListener(attempt))
            bindAttestationDelegate(attempt)
        } catch (error: Exception) {
            failPendingCommission(attempt, "commissioning_error", error.message ?: "Unable to prepare commissioning", null)
            return
        }

        if (request.onNetwork) {
            try {
                controller.pairDeviceWithCode(nodeId, request.setupPayload, false, true,
                    CommissionParameters.Builder().build())
            } catch (error: Exception) {
                failPendingCommission(attempt, "network_commission_failed", "اتصال انجام نشد؛ هر دو گوشی و وسیله باید روی یک شبکه باشند.", error.message)
            }
            return
        }

        val discriminator = payload.getLongDiscriminatorValue()
        val isShortDiscriminator = payload.hasShortDiscriminator
        val setupPinCode = payload.setupPinCode

        Log.i(
            TAG,
            "Starting CHIPTool-compatible BLE commissioning nodeId=$nodeId " +
                "discriminator=$discriminator short=$isShortDiscriminator",
        )

        bleCommissioner?.cancel()
        val commissioner = ManisaBleCommissioner(this, platform, controller)
        bleCommissioner = commissioner
        try {
            commissioner.start(
                discriminator = discriminator,
                isShortDiscriminator = isShortDiscriminator,
                connected = { gatt, connectionId ->
                    if (pendingCommission !== attempt) return@start
                    try {
                        Log.i(TAG, "BLE rendezvous ready connectionId=$connectionId")
                        controller.pairDeviceThroughBLE(
                            gatt,
                            connectionId,
                            nodeId,
                            setupPinCode,
                            params,
                        )
                    } catch (error: Throwable) {
                        failPendingCommission(
                            attempt, "matter_ble_pairing_failed",
                            error.message ?: "Unable to start Matter BLE pairing",
                            null,
                        )
                    }
                },
                failed = { message ->
                    failPendingCommission(attempt, "matter_ble_failed", message, null)
                },
            )
        } catch (error: Throwable) {
            failPendingCommission(attempt, "matter_ble_failed", error.message ?: "Unable to start Bluetooth commissioning", null)
        }
    }

    private fun bindAttestationDelegate(attempt: CommissionAttempt) {
        // M1 validation uses development roots. Bind to this attempt rather than
        // attributing a late callback to whichever device is currently pending.
        // Always enqueue, even on the main thread: BLE JNI can call this
        // delegate synchronously with the non-reentrant Matter StackLock held.
        // Activity.runOnUiThread would execute inline and deadlock re-entering JNI.
        controller.setDeviceAttestationDelegate(DEVICE_ATTESTATION_TIMEOUT) { devicePtr, _, errorCode ->
            sensorHandler.post {
                if (pendingCommission !== attempt || attempt.commissioned) return@post
                // Both APIs use the native CommissioneeDeviceProxy pointer in SDK
                // v1.5.1.0. Never continue a proxy belonging to a retired attempt.
                val currentPointer = try {
                    controller.getDeviceBeingCommissionedPointer(attempt.nodeId)
                } catch (_: Exception) {
                    // A native callback can already be queued while cancellation stops
                    // its proxy, or while the next attempt is still scanning.
                    return@post
                }
                if (devicePtr == 0L || currentPointer != devicePtr) return@post
                try {
                    Log.i(TAG, "Device attestation completed nodeId=${attempt.nodeId} errorCode=$errorCode")
                    controller.continueCommissioning(devicePtr, true)
                } catch (error: Exception) {
                    failPendingCommission(attempt, "commissioning_error", error.message ?: "Attestation continuation failed", null)
                }
            }
        }
    }

    private fun commissioningListener(attempt: CommissionAttempt) = object : GenericChipDeviceListener() {
        override fun onPairingComplete(code: Long) {
            // SDK v1.5.1.0 dispatches through its mutable completionListener field.
            // This callback has no node ID, so a delayed prior attempt can arrive
            // on the current listener. Only node-qualified completion may settle it.
            Log.i(TAG, "Matter pairing status (unqualified) errorCode=$code")
        }

        override fun onCommissioningStatusUpdate(nodeId: Long, stage: String, errorCode: Long) {
            Log.i(TAG, "Commissioning status nodeId=$nodeId stage=$stage errorCode=$errorCode")
        }

        override fun onCommissioningComplete(nodeId: Long, errorCode: Long) {
            sensorHandler.post {
                if (pendingCommission !== attempt || nodeId != attempt.nodeId || attempt.commissioned) return@post
                if (errorCode != STATUS_OK) {
                    failPendingCommission(attempt, "commissioning_failed", "Matter commissioning failed (error $errorCode)", errorCode)
                    return@post
                }
                // The node is already on this fabric. Discovery is optional and must never
                // turn a successful add into a timeout/failure that loses its local record.
                attempt.commissioned = true
                attempt.timeout?.let { sensorHandler.removeCallbacks(it) }
                attempt.timeout = Runnable { completeCommission(attempt, emptyList<Any>()) }
                    .also { sensorHandler.postDelayed(it, 8_000L) }
                try {
                    discoverOnOffEndpoints(nodeId, object : MethodChannel.Result {
                        override fun success(result: Any?) {
                            sensorHandler.post { completeCommission(attempt, result as? List<*> ?: emptyList<Any>()) }
                        }
                        override fun error(code: String, message: String?, details: Any?) { success(emptyList<Any>()) }
                        override fun notImplemented() { success(emptyList<Any>()) }
                    }, subscribe = false)
                } catch (error: Exception) {
                    completeCommission(attempt, emptyList<Any>())
                }
            }
        }

        override fun onError(error: Throwable?) {
            // Identity-less SDK errors are diagnostic hints, not proof that this
            // attempt failed. Node-qualified completion or the bounded watchdog
            // settles the request; locally caught exceptions still fail immediately.
            Log.w(TAG, "Matter listener error (unqualified); awaiting node completion or timeout", error)
        }
    }

    private fun releaseCommission(attempt: CommissionAttempt, stop: Boolean): Boolean {
        // Detach before native cleanup: stopDevicePairing may synchronously invoke callbacks.
        if (!commissionGate.finish(attempt, succeeded = !stop)) return false
        attempt.timeout?.let { sensorHandler.removeCallbacks(it) }
        controller.setCompletionListener(GenericChipDeviceListener())
        if (stop) {
            try { controller.stopDevicePairing(attempt.nodeId) }
            catch (error: Exception) { Log.w(TAG, "Unable to stop finished commissioning", error) }
        }
        // In SDK v1.5.1.0 close() clears only the Java BLE connection-id guard.
        // It does not destroy the shared controller or erase fabric/device storage.
        controller.close()
        bleCommissioner?.cancel()
        bleCommissioner = null
        return true
    }

    private fun completeCommission(attempt: CommissionAttempt, endpoints: List<*>) {
        if (!releaseCommission(attempt, stop = false)) return
        attempt.result.success(mapOf("nodeId" to attempt.nodeId, "onOffEndpoints" to endpoints))
    }

    private fun failPendingCommission(attempt: CommissionAttempt, code: String, message: String, details: Any?) {
        if (attempt.commissioned) {
            completeCommission(attempt, emptyList<Any>())
            return
        }
        if (!releaseCommission(attempt, stop = true)) return
        attempt.result.error(code, message, details)
    }

    private fun cancelCommissioning(): Boolean {
        val attempt = pendingCommission
        val alreadyCommissioned = attempt?.commissioned == true ||
            (attempt == null && commissionGate.lastSucceeded)
        val permission = pendingPermissionCommission
        pendingPermissionCommission = null
        permission?.result?.error("commissioning_cancelled", "Matter commissioning cancelled", null)
        attempt?.let {
            failPendingCommission(it, "commissioning_cancelled", "Matter commissioning cancelled", null)
        }
        return alreadyCommissioned
    }

    private fun clearDeviceTracking(nodeId: Long) {
        levelSubscriptionEndpoints.remove(nodeId)
        onOffSubscriptionEndpoints.remove(nodeId)
        subscriptionEpochs.keys.filter { it.first == nodeId }.toList()
            .forEach { stopSubscription(it.first, it.second) }
        colorCapabilities.remove(nodeId)
        colorLifetimes.remove(nodeId)
        colorSubscriptionTokens.remove(nodeId)
        colorSubscriptionPaths.remove(nodeId)
        electricalSubscriptionPaths.remove(nodeId)
        powerReadTokens.remove(nodeId)
        sensorReadTokens.remove(nodeId)
        sensorSubscriptionPaths.remove(nodeId)
    }

    private fun removeDevice(nodeId: Long, result: MethodChannel.Result) {
        val token = removalGate.begin(nodeId)
        if (token == null) {
            result.error("removal_busy", "Device removal is already in progress", nodeId)
            return
        }
        pendingRemovals.add(nodeId)
        val timeout = Runnable {
            if (removalGate.finish(nodeId, token)) {
                pendingRemovals.remove(nodeId)
                Log.w(TAG, "Fabric removal timed out nodeId=$nodeId; retry is allowed")
                result.error("matter_remove_timeout", "Removal not confirmed; retry or explicitly forget locally", nodeId)
            }
        }
        sensorHandler.postDelayed(timeout, 30000)
        Log.i(TAG, "Requesting removal of current fabric from nodeId=$nodeId")
        try {
            controller.unpairDeviceCallback(nodeId, object : UnpairDeviceCallback {
                override fun onSuccess(remoteDeviceId: Long) {
                    runOnUiThread {
                        if (!removalGate.finish(nodeId, token)) return@runOnUiThread
                        sensorHandler.removeCallbacks(timeout)
                        pendingRemovals.remove(nodeId)
                        clearDeviceTracking(nodeId)
                        Log.i(TAG, "Device confirmed fabric removal nodeId=$remoteDeviceId")
                        result.success(null)
                    }
                }
                override fun onError(status: Int, remoteDeviceId: Long) {
                    runOnUiThread {
                        if (!removalGate.finish(nodeId, token)) return@runOnUiThread
                        sensorHandler.removeCallbacks(timeout)
                        pendingRemovals.remove(nodeId)
                        result.error("matter_remove_failed", "Device did not confirm removal (error $status)", remoteDeviceId)
                    }
                }
            })
        } catch (error: Exception) {
            if (removalGate.finish(nodeId, token)) {
                sensorHandler.removeCallbacks(timeout)
                pendingRemovals.remove(nodeId)
                result.error("matter_remove_failed", error.message, nodeId)
            }
        }
    }

    private fun discoverOnOffEndpoints(
        nodeId: Long,
        result: MethodChannel.Result,
        subscribe: Boolean,
    ) {
        withConnectedDevice(nodeId, result) { devicePointer ->
            controller.readPath(
                object : ReportCallback {
                    override fun onError(
                        attributePath: ChipAttributePath?,
                        eventPath: ChipEventPath?,
                        ex: Exception,
                    ) {
                        result.error("matter_read_failed", ex.message, null)
                    }

                    override fun onReport(nodeState: NodeState) {
                        val endpoints = nodeState.endpointStates
                            .filter { (_, endpointState) ->
                                endpointState.clusterStates.containsKey(OnOff.ID)
                            }
                            .keys
                            .map { it.toInt() }
                            .filter { it > 0 }
                            .sorted()
                        if (subscribe && endpoints.isNotEmpty()) {
                            subscribeOnOff(nodeId, devicePointer, endpoints)
                        }
                        result.success(endpoints)
                    }
                },
                devicePointer,
                // A null path list means no attributes, not a wildcard read.
                // Read OnOff on every endpoint to discover all switch channels.
                listOf(
                    ChipAttributePath.newInstance(
                        ChipPathId.forWildcard(),
                        ChipPathId.forId(OnOff.ID),
                        ChipPathId.forId(OnOff.Attribute.OnOff.id),
                    ),
                ),
                null,
                false,
                0,
            )
        }
    }

    private fun announceFirmware(nodeId: Long, call: MethodCall, result: MethodChannel.Result) {
        val requestorEndpoint = call.argument<Number>("requestorEndpoint")?.toInt()
        val providerNode = call.argument<Number>("providerNodeId")?.toLong()
        val providerEndpoint = call.argument<Number>("providerEndpoint")?.toInt()
        val vendor = call.argument<Number>("providerVendorId")?.toInt()
        if (requestorEndpoint == null || requestorEndpoint !in 0..65534 ||
            providerNode == null || providerNode <= 0 || providerNode == nodeId ||
            providerEndpoint == null || providerEndpoint !in 0..65534 ||
            vendor == null || vendor !in 1..65535) {
            result.error("invalid_args", "Invalid Matter OTA address", null)
            return
        }
        // Keep follow-up JNI calls out of Matter read/invoke callbacks.
        withConnectedDevice(providerNode, result) { pointer ->
            ManisaFirmware.requireProvider(controller, pointer, providerEndpoint, result) {
                runOnUiThread {
                    if (pendingRemovals.contains(nodeId)) {
                        result.error("matter_ota_announce_failed", "Requestor is being removed", null)
                    } else {
                        withConnectedDevice(nodeId, result) { requestorPointer ->
                            ManisaFirmware.announce(controller, requestorPointer, requestorEndpoint,
                                providerNode, providerEndpoint, vendor, result)
                        }
                    }
                }
            }
        }
    }

    private fun readDeviceTypes(nodeId: Long, result: MethodChannel.Result) {
        withConnectedDevice(nodeId, result) { devicePointer ->
            var finished = false
            fun finish(value: Map<String, List<Long>>?, error: String?) {
                runOnUiThread {
                    if (!finished) {
                        finished = true
                        if (error == null) result.success(value)
                        else result.error("matter_descriptor_failed", error, null)
                    }
                }
            }
            controller.readPath(
                object : ReportCallback {
                    override fun onError(attributePath: ChipAttributePath?, eventPath: ChipEventPath?, ex: Exception) {
                        finish(null, ex.message ?: "Descriptor read failed")
                    }
                    override fun onReport(nodeState: NodeState) {
                        try {
                            val types = mutableMapOf<String, List<Long>>()
                            for ((endpoint, state) in nodeState.endpointStates) {
                                val tlv = state.getClusterState(0x001DL)?.getAttributeState(0L)?.tlv ?: continue
                                val reader = TlvReader(tlv)
                                val ids = mutableListOf<Long>()
                                reader.enterArray(AnonymousTag)
                                while (!reader.isEndOfContainer()) {
                                    reader.enterStructure(AnonymousTag)
                                    ids.add(reader.getUInt(ContextSpecificTag(0)).toLong())
                                    reader.getUShort(ContextSpecificTag(1))
                                    reader.exitContainer()
                                }
                                reader.exitContainer()
                                types[endpoint.toString()] = ids
                            }
                            finish(types, null)
                        } catch (error: Exception) {
                            finish(null, error.message ?: "Invalid Descriptor")
                        }
                    }
                }, devicePointer,
                listOf(ChipAttributePath.newInstance(
                    ChipPathId.forWildcard(), ChipPathId.forId(0x001DL), ChipPathId.forId(0L),
                )), null, false, 0,
            )
        }
    }

    private fun readOnOff(nodeId: Long, endpoint: Int, result: MethodChannel.Result) {
        withConnectedDevice(nodeId, result) { devicePointer ->
            val path = ChipAttributePath.newInstance(
                endpoint,
                OnOff.ID,
                OnOff.Attribute.OnOff.id,
            )
            controller.readPath(
                object : ReportCallback {
                    override fun onError(
                        attributePath: ChipAttributePath?,
                        eventPath: ChipEventPath?,
                        ex: Exception,
                    ) {
                        result.error("matter_read_failed", ex.message, null)
                    }

                    override fun onReport(nodeState: NodeState) {
                        val tlv = nodeState
                            .getEndpointState(endpoint)
                            ?.getClusterState(OnOff.ID)
                            ?.getAttributeState(OnOff.Attribute.OnOff.id)
                            ?.tlv
                        if (tlv == null) {
                            result.error(
                                "missing_state",
                                "OnOff state was not returned",
                                null,
                            )
                            return
                        }
                        result.success(TlvReader(tlv).getBool(AnonymousTag))
                    }
                },
                devicePointer,
                listOf(path),
                null,
                false,
                0,
            )
        }
    }

    private fun stopSubscription(nodeId: Long, kind: String) {
        val key = nodeId to kind
        subscriptionEpochs.remove(key)
        subscriptionIds.remove(key)?.let { id ->
            try { controller.shutdownSubscriptions(controller.fabricIndex, nodeId, id) }
            catch (error: Exception) { Log.w(TAG, "Subscription cleanup failed", error) }
        }
    }

    private fun startSubscription(nodeId: Long, kind: String): Any {
        stopSubscription(nodeId, kind)
        return Any().also { subscriptionEpochs[nodeId to kind] = it }
    }

    private fun rememberSubscription(nodeId: Long, kind: String, token: Any, id: Long) {
        runOnUiThread {
            if (subscriptionEpochs[nodeId to kind] === token) {
                subscriptionIds[nodeId to kind] = id
            } else {
                try { controller.shutdownSubscriptions(controller.fabricIndex, nodeId, id) }
                catch (error: Exception) { Log.w(TAG, "Late subscription cleanup failed", error) }
            }
        }
    }

    private fun openSharingWindow(nodeId: Long, result: MethodChannel.Result) {
        if (!sharingNodes.add(nodeId)) { result.error("sharing_busy", "در حال آماده‌سازی اشتراک‌گذاری.", null); return }
        var completed = false
        fun complete(value: Any?, code: String? = null) {
            runOnUiThread {
                if (!completed) {
                    completed = true
                    sharingNodes.remove(nodeId)
                    if (code == null) result.success(value)
                    else result.error(code, "اشتراک‌گذاری انجام نشد؛ اتصال و ظرفیت کاربران وسیله را بررسی کن.", null)
                }
            }
        }
        sensorHandler.postDelayed({ complete(null, "sharing_timeout") }, 25000)
        controller.getConnectedDevicePointer(nodeId, object : GetConnectedDeviceCallback {
            override fun onDeviceConnected(devicePointer: Long) {
                if (completed) return
                try {
                    val started = controller.openPairingWindowWithPINCallback(devicePointer, 180, 1000L,
                        java.security.SecureRandom().nextInt(4096), null,
                        object : OpenCommissioningCallback {
                            override fun onError(status: Int, deviceId: Long) { complete(null, "sharing_failed") }
                            override fun onSuccess(deviceId: Long, manualPairingCode: String, qrCode: String) {
                                complete(mapOf("qrCode" to qrCode, "expiresAt" to (System.currentTimeMillis() + 170000L)))
                            }
                        })
                    if (!started) complete(null, "sharing_failed")
                } catch (_: Exception) { complete(null, "sharing_failed") }
            }
            override fun onConnectionFailure(nodeId: Long, error: Exception) { complete(null, "sharing_unreachable") }
        })
    }

    @Suppress("DEPRECATION")
    private fun listenForScene(result: MethodChannel.Result) {
        if (sceneVoiceResult != null) {
            result.error("voice_busy", null, null)
            return
        }
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE, "fa-IR")
            .putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
        sceneVoiceResult = result
        try {
            startActivityForResult(intent, sceneVoiceRequestCode)
        } catch (_: ActivityNotFoundException) {
            sceneVoiceResult = null
            result.error("voice_unavailable", null, null)
        } catch (_: SecurityException) {
            sceneVoiceResult = null
            result.error("voice_unavailable", null, null)
        }
    }

    @Deprecated("Receives the result from Android's speech recognition activity")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != sceneVoiceRequestCode) return
        val callback = sceneVoiceResult ?: return
        sceneVoiceResult = null
        when (resultCode) {
            Activity.RESULT_CANCELED -> callback.success(null)
            Activity.RESULT_OK -> callback.success(
                data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)?.firstOrNull() ?: ""
            )
            else -> callback.error("voice_unavailable", null, null)
        }
    }

    override fun onStop() {
        discovery.cancel()
        super.onStop()
    }

    override fun onDestroy() {
        sceneVoiceResult?.success(null)
        sceneVoiceResult = null
        if (::controller.isInitialized) cancelCommissioning()
        discovery.cancel()
        eventSink = null
        levelEventSink = null
        colorEventSink = null
        electricalEventSink = null
        sensorEventSink = null
        removalGate.clear()
        pendingRemovals.clear()
        powerReadTokens.clear()
        sensorReadTokens.clear()
        sensorSubscriptionPaths.clear()
        sensorHandler.removeCallbacksAndMessages(null)
        subscriptionEpochs.keys.toList().forEach { stopSubscription(it.first, it.second) }
        colorLifetimes.clear()
        colorSubscriptionTokens.clear()
        colorSubscriptionPaths.clear()
        electricalSubscriptionPaths.clear()
        super.onDestroy()
    }

    private fun decodeColors(nodeState: NodeState): Map<Int, Map<String, Int?>> {
        val colors = mutableMapOf<Int, Map<String, Int?>>()
        for ((endpoint, state) in nodeState.endpointStates) {
            if (endpoint <= 0) continue
            val cluster = state.getClusterState(COLOR_CLUSTER) ?: continue
            val values = mutableMapOf<String, Int?>()
            for ((attribute, name) in COLOR_ATTRIBUTES) {
                val tlv = cluster.getAttributeState(attribute)?.tlv ?: continue
                val reader = TlvReader(tlv)
                values[name] = if (reader.isNull()) {
                    reader.getNull(AnonymousTag)
                    null
                } else if (attribute == 3L || attribute == 4L ||
                    attribute == 0x4000L || attribute == 0x400AL) {
                    reader.getUShort(AnonymousTag).toInt()
                } else {
                    reader.getUByte(AnonymousTag).toInt()
                }
            }
            if (values.isNotEmpty()) colors[endpoint] = values
        }
        return colors
    }

    private fun readColors(nodeId: Long, result: MethodChannel.Result) {
        val lifetime = colorLifetimes.getOrPut(nodeId) { Any() }
        val replied = java.util.concurrent.atomic.AtomicBoolean(false)
        withConnectedDevice(nodeId, result) { devicePointer ->
            controller.readPath(object : ReportCallback {
                override fun onError(attributePath: ChipAttributePath?, eventPath: ChipEventPath?, ex: Exception) {
                    if (replied.compareAndSet(false, true)) {
                        runOnUiThread { result.error("matter_color_read_failed", ex.message, null) }
                    }
                }
                override fun onReport(nodeState: NodeState) {
                    if (!replied.compareAndSet(false, true)) return
                    try {
                        val all = decodeColors(nodeState)
                        val colors = all.filterValues { ((it["capabilities"] ?: 0) and 9) != 0 }
                        runOnUiThread {
                            if (colorLifetimes[nodeId] !== lifetime || pendingRemovals.contains(nodeId)) {
                                result.error("device_removed", "Color read belongs to an old device", null)
                                return@runOnUiThread
                            }
                            colorCapabilities[nodeId] = colors.mapValues { it.value["capabilities"]!! }
                            result.success(colors.mapKeys { it.key.toString() })
                            // Subscribe only to attributes actually returned by this device.
                            val paths = colors.flatMap { (endpoint, values) ->
                                COLOR_ATTRIBUTES.filterValues { values.containsKey(it) }.keys
                                    .map { endpoint to it }
                            }.sortedWith(compareBy({ it.first }, { it.second }))
                            if (paths.isNotEmpty() && colorSubscriptionPaths[nodeId] != paths) {
                                try { subscribeColors(nodeId, devicePointer, paths) }
                                catch (error: Exception) {
                                    colorSubscriptionPaths.remove(nodeId)
                                    colorSubscriptionTokens.remove(nodeId)
                                    Log.e(TAG, "Color subscription setup failed", error)
                                }
                            } else if (paths.isEmpty()) {
                                stopSubscription(nodeId, "color")
                                colorSubscriptionTokens.remove(nodeId)
                                colorSubscriptionPaths.remove(nodeId)
                            }
                        }
                    } catch (error: Exception) {
                        runOnUiThread { result.error("matter_color_read_failed", error.message, null) }
                    }
                }
            }, devicePointer, COLOR_ATTRIBUTES.keys.map { attribute ->
                ChipAttributePath.newInstance(ChipPathId.forWildcard(),
                    ChipPathId.forId(COLOR_CLUSTER), ChipPathId.forId(attribute))
            }, null, false, 0)
        }
    }

    private fun invokeColor(nodeId: Long, endpoint: Int, mode: String,
        first: Int, second: Int, result: MethodChannel.Result) {
        withConnectedDevice(nodeId, result) { devicePointer ->
            val writer = TlvWriter()
            writer.startStructure(AnonymousTag)
            if (mode == "hs") {
                writer.put(ContextSpecificTag(0), first.toUByte())
                writer.put(ContextSpecificTag(1), second.toUByte())
            } else {
                writer.put(ContextSpecificTag(0), first.toUShort())
                writer.put(ContextSpecificTag(1), second.toUShort())
            }
            writer.put(ContextSpecificTag(2), 0.toUShort()) // immediate; read back final color
            // ExecuteIfOff allows configuring the indicator without changing OnOff or level.
            writer.put(ContextSpecificTag(3), 1.toUByte())
            writer.put(ContextSpecificTag(4), 1.toUByte())
            writer.endStructure()
            val invoke = InvokeElement.newInstance(endpoint, COLOR_CLUSTER,
                if (mode == "hs") 0x06L else 0x07L, writer.getEncoded(), null)
            controller.invoke(object : InvokeCallback {
                override fun onError(ex: Exception?) {
                    result.error("matter_color_invoke_failed", ex?.message, null)
                }
                override fun onResponse(invokeElement: InvokeElement?, successCode: Long) {
                    if (successCode == STATUS_OK) result.success(null)
                    else result.error("matter_color_invoke_failed", "Color command rejected", successCode)
                }
            }, devicePointer, invoke, 0, 0)
        }
    }

    private fun subscribeColors(nodeId: Long, devicePointer: Long, paths: List<Pair<Int, Long>>) {
        val token = startSubscription(nodeId, "color")
        colorSubscriptionTokens[nodeId] = token
        colorSubscriptionPaths[nodeId] = paths
        fun stale() {
            runOnUiThread {
                if (colorSubscriptionTokens[nodeId] !== token) return@runOnUiThread
                for (endpoint in paths.map { it.first }.distinct()) {
                    colorEventSink?.success(mapOf("nodeId" to nodeId, "endpoint" to endpoint,
                        "stale" to true, "values" to emptyMap<String, Int>()))
                }
            }
        }
        controller.subscribeToPath(
            SubscriptionEstablishedCallback { id -> rememberSubscription(nodeId, "color", token, id) },
            ResubscriptionAttemptCallback { _, _ -> stale() },
            object : ReportCallback {
                override fun onError(attributePath: ChipAttributePath?, eventPath: ChipEventPath?, ex: Exception) {
                    stale()
                    runOnUiThread {
                        if (colorSubscriptionTokens[nodeId] === token) {
                            colorSubscriptionPaths.remove(nodeId)
                            colorSubscriptionTokens.remove(nodeId)
                        }
                    }
                }
                override fun onReport(nodeState: NodeState) {
                    try {
                        val colors = decodeColors(nodeState)
                        runOnUiThread {
                            if (colorSubscriptionTokens[nodeId] !== token || pendingRemovals.contains(nodeId)) return@runOnUiThread
                            for ((endpoint, values) in colors) {
                                if (colorCapabilities[nodeId]?.containsKey(endpoint) != true) continue
                                colorEventSink?.success(mapOf("nodeId" to nodeId,
                                    "endpoint" to endpoint, "values" to values))
                            }
                        }
                    } catch (error: Exception) {
                        Log.e(TAG, "Invalid color report", error)
                        stale()
                    }
                }
            }, devicePointer, paths.map { (endpoint, attribute) ->
                ChipAttributePath.newInstance(endpoint, COLOR_CLUSTER, attribute)
            }, null, 1, 60, true, false, 0)
    }

    private fun readLevels(nodeId: Long, result: MethodChannel.Result) {
        withConnectedDevice(nodeId, result) { devicePointer ->
            controller.readPath(
                object : ReportCallback {
                    override fun onError(attributePath: ChipAttributePath?, eventPath: ChipEventPath?, ex: Exception) {
                        result.error("matter_level_read_failed", ex.message, null)
                    }

                    override fun onReport(nodeState: NodeState) {
                        try {
                            val levels = mutableMapOf<String, Int?>()
                            for ((endpoint, state) in nodeState.endpointStates) {
                                if (endpoint <= 0) continue
                                val tlv = state.getClusterState(0x0008L)
                                    ?.getAttributeState(0L)?.tlv ?: continue
                                val reader = TlvReader(tlv)
                                levels[endpoint.toString()] = if (reader.isNull()) {
                                    reader.getNull(AnonymousTag)
                                    null
                                } else {
                                    reader.getUByte(AnonymousTag).toInt()
                                }
                            }
                            val endpoints = levels.keys.map(String::toInt).sorted()
                            result.success(levels)
                            if (endpoints.isNotEmpty() &&
                                levelSubscriptionEndpoints[nodeId] != endpoints) {
                                try {
                                    subscribeLevels(nodeId, devicePointer, endpoints)
                                    levelSubscriptionEndpoints[nodeId] = endpoints
                                } catch (error: Exception) {
                                    Log.e(TAG, "LevelControl subscription setup failed", error)
                                }
                            }
                        } catch (error: Exception) {
                            result.error("matter_level_read_failed", error.message, null)
                        }
                    }
                },
                devicePointer,
                listOf(ChipAttributePath.newInstance(
                    ChipPathId.forWildcard(), ChipPathId.forId(0x0008L), ChipPathId.forId(0L),
                )), null, false, 0,
            )
        }
    }

    private fun invokeLevel(nodeId: Long, endpoint: Int, level: Int, result: MethodChannel.Result) {
        withConnectedDevice(nodeId, result) { devicePointer ->
            val writer = TlvWriter()
            writer.startStructure(AnonymousTag)
            writer.put(ContextSpecificTag(0), level.toUByte())
            writer.put(ContextSpecificTag(2), 0.toUByte())
            writer.put(ContextSpecificTag(3), 0.toUByte())
            writer.endStructure()
            val invoke = InvokeElement.newInstance(
                endpoint, 0x0008L, 0x04L, writer.getEncoded(), null,
            )
            controller.invoke(
                object : InvokeCallback {
                    override fun onError(ex: Exception?) {
                        result.error("matter_level_invoke_failed", ex?.message ?: "Level command failed", null)
                    }

                    override fun onResponse(invokeElement: InvokeElement?, successCode: Long) {
                        if (successCode == STATUS_OK) result.success(null)
                        else result.error("matter_level_invoke_failed", "Level command returned error", successCode)
                    }
                }, devicePointer, invoke, 0, 0,
            )
        }
    }

    private fun readPowerSources(nodeId: Long, result: MethodChannel.Result) {
        val token = Any()
        powerReadTokens[nodeId] = token
        var completed = false
        fun active() = !completed && powerReadTokens[nodeId] === token && !pendingRemovals.contains(nodeId)
        val timeout = Runnable {
            if (!completed) {
                completed = true
                if (powerReadTokens[nodeId] === token) powerReadTokens.remove(nodeId)
                result.error("matter_power_timeout", "Power source read timed out", null)
            }
        }
        sensorHandler.postDelayed(timeout, 14000)
        fun fail(message: String?) = runOnUiThread {
            if (completed) return@runOnUiThread
            completed = true
            sensorHandler.removeCallbacks(timeout)
            if (powerReadTokens[nodeId] === token) powerReadTokens.remove(nodeId)
            result.error("matter_power_read_failed", message, null)
        }
        val connectionResult = object : MethodChannel.Result {
            override fun success(result: Any?) { }
            override fun error(code: String, message: String?, details: Any?) = fail(message)
            override fun notImplemented() = fail("Power source read unavailable")
        }
        try {
            withConnectedDevice(nodeId, connectionResult) { devicePointer ->
                runOnUiThread {
                    if (!active()) return@runOnUiThread
                    try {
                        controller.readPath(object : ReportCallback {
                            override fun onError(attributePath: ChipAttributePath?,
                                eventPath: ChipEventPath?, ex: Exception) = fail(ex.message)
                            override fun onReport(nodeState: NodeState) {
                                runOnUiThread {
                                    if (!active()) return@runOnUiThread
                                    try {
                                        val readings = mutableMapOf<String, Map<String, Any?>>()
                                        for ((endpoint, state) in nodeState.endpointStates) {
                                            if (endpoint !in 0..65534) continue
                                            val cluster = state.getClusterState(0x002FL) ?: continue
                                            val values = mutableMapOf<String, Any?>()
                                            for ((attribute, _) in ManisaPowerCodec.attributes) {
                                                val tlv = cluster.getAttributeState(attribute)?.tlv ?: continue
                                                val reader = TlvReader(tlv)
                                                val raw: Any? = if (reader.isNull()) {
                                                    reader.getNull(AnonymousTag)
                                                    null
                                                } else when (attribute) {
                                                    15L, 9L -> reader.getBool(AnonymousTag)
                                                    0xFFFCL -> reader.getUInt(AnonymousTag).toLong()
                                                    else -> reader.getUByte(AnonymousTag).toLong()
                                                }
                                                ManisaPowerCodec.decode(attribute, raw)?.let { (name, value) -> values[name] = value }
                                            }
                                            require(values.containsKey("features") && values.containsKey("status")) {
                                                "Incomplete power source response"
                                            }
                                            readings[endpoint.toString()] = values
                                        }
                                        completed = true
                                        sensorHandler.removeCallbacks(timeout)
                                        powerReadTokens.remove(nodeId)
                                        result.success(readings)
                                    } catch (error: Exception) { fail(error.message) }
                                }
                            }
                        }, devicePointer, ManisaPowerCodec.attributes.keys.map { attribute ->
                            ChipAttributePath.newInstance(ChipPathId.forWildcard(),
                                ChipPathId.forId(0x002FL), ChipPathId.forId(attribute))
                        }, null, false, 0)
                    } catch (error: Exception) { fail(error.message) }
                }
            }
        } catch (error: Exception) { fail(error.message) }
    }

    private fun contactSensorEndpoints(nodeState: NodeState): Set<Int> {
        val endpoints = mutableSetOf<Int>()
        for ((endpoint, state) in nodeState.endpointStates) {
            // BooleanState also belongs to other device types. Never infer a door
            // from that cluster alone or from an old cached device label.
            if (endpoint !in 1..65534 || state.getClusterState(0x0045L) == null) continue
            val tlv = state.getClusterState(0x001DL)?.getAttributeState(0L)?.tlv ?: continue
            try {
                val reader = TlvReader(tlv)
                val types = mutableSetOf<Long>()
                reader.enterArray(AnonymousTag)
                while (!reader.isEndOfContainer()) {
                    reader.enterStructure(AnonymousTag)
                    types.add(reader.getUInt(ContextSpecificTag(0)).toLong())
                    reader.getUShort(ContextSpecificTag(1))
                    reader.exitContainer()
                }
                reader.exitContainer()
                if (ManisaSensorCodec.CONTACT_DEVICE_TYPE in types) endpoints.add(endpoint)
            } catch (error: Exception) {
                Log.w(TAG, "Contact type not confirmed on endpoint=$endpoint", error)
            }
        }
        return endpoints
    }

    private fun decodeSensorMeasurements(nodeState: NodeState,
        contacts: Set<Int> = contactSensorEndpoints(nodeState)): Map<Int, Map<String, Any?>> {
        val readings = mutableMapOf<Int, Map<String, Any?>>()
        for ((endpoint, state) in nodeState.endpointStates) {
            if (endpoint !in 1..65534) continue
            val values = mutableMapOf<String, Any?>()
            for ((cluster, attribute, _) in SENSOR_ATTRIBUTES) {
                if (cluster == 0x0045L && endpoint !in contacts) continue
                val tlv = state.getClusterState(cluster)?.getAttributeState(attribute)?.tlv ?: continue
                val reader = TlvReader(tlv)
                val raw: Any? = if (reader.isNull()) {
                    reader.getNull(AnonymousTag)
                    null
                } else when (cluster) {
                    0x0402L -> reader.getShort(AnonymousTag).toInt()
                    0x0405L -> reader.getUShort(AnonymousTag).toInt()
                    0x0406L -> reader.getUByte(AnonymousTag).toInt()
                    0x0045L -> reader.getBool(AnonymousTag)
                    else -> continue
                }
                val types = if (endpoint in contacts) setOf(ManisaSensorCodec.CONTACT_DEVICE_TYPE)
                    else emptySet()
                ManisaSensorCodec.decode(cluster, raw, types)?.let { (name, value) -> values[name] = value }
            }
            if (values.isNotEmpty()) readings[endpoint] = values
        }
        return readings
    }

    private fun readSensorMeasurements(nodeId: Long, result: MethodChannel.Result) {
        val token = Any()
        sensorReadTokens[nodeId] = token
        var completed = false // Read callbacks and connection callbacks are serialized on main.
        fun active() = sensorReadTokens[nodeId] === token && !pendingRemovals.contains(nodeId)
        val timeout = Runnable {
            if (!completed && sensorReadTokens[nodeId] === token) {
                completed = true
                sensorReadTokens.remove(nodeId)
                result.error("matter_sensor_timeout", "Sensor read timed out", null)
            }
        }
        sensorHandler.postDelayed(timeout, 14000)
        fun fail(message: String?) {
            runOnUiThread {
                if (completed || !active()) return@runOnUiThread
                completed = true
                sensorHandler.removeCallbacks(timeout)
                sensorReadTokens.remove(nodeId)
                result.error("matter_sensor_read_failed", message, null)
            }
        }
        val connectionResult = object : MethodChannel.Result {
            override fun success(result: Any?) { }
            override fun error(code: String, message: String?, details: Any?) = fail(message)
            override fun notImplemented() = fail("Sensor read unavailable")
        }
        try {
            withConnectedDevice(nodeId, connectionResult) { devicePointer ->
                runOnUiThread {
                    if (completed || !active()) return@runOnUiThread
                    try {
                        controller.readPath(object : ReportCallback {
                            override fun onError(attributePath: ChipAttributePath?,
                                eventPath: ChipEventPath?, ex: Exception) = fail(ex.message)
                            override fun onReport(nodeState: NodeState) {
                                runOnUiThread {
                                    if (completed || !active()) return@runOnUiThread
                                    val readings = try { decodeSensorMeasurements(nodeState) }
                                        catch (error: Exception) { fail(error.message); return@runOnUiThread }
                                    completed = true
                                    sensorHandler.removeCallbacks(timeout)
                                    sensorReadTokens.remove(nodeId)
                                    result.success(readings.mapKeys { it.key.toString() })
                                    val paths = readings.flatMap { (endpoint, values) ->
                                        SENSOR_ATTRIBUTES.filter { values.containsKey(it.third) }
                                            .map { Triple(endpoint, it.first, it.second) }
                                    }.sortedWith(compareBy({ it.first }, { it.second }, { it.third }))
                                    if (paths.isEmpty()) {
                                        stopSubscription(nodeId, "sensors")
                                        sensorSubscriptionPaths.remove(nodeId)
                                    } else if (sensorSubscriptionPaths[nodeId] != paths) {
                                        subscribeSensorMeasurements(nodeId, devicePointer, paths)
                                    }
                                }
                            }
                        }, devicePointer, SENSOR_ATTRIBUTES.map { (cluster, attribute, _) ->
                            ChipAttributePath.newInstance(ChipPathId.forWildcard(),
                                ChipPathId.forId(cluster), ChipPathId.forId(attribute))
                        } + listOf(ChipAttributePath.newInstance(ChipPathId.forWildcard(),
                            ChipPathId.forId(0x001DL), ChipPathId.forId(0L))), null, false, 0)
                    } catch (error: Exception) { fail(error.message) }
                }
            }
        } catch (error: Exception) { fail(error.message) }
    }

    private fun subscribeSensorMeasurements(nodeId: Long, devicePointer: Long,
        paths: List<Triple<Int, Long, Long>>) {
        val token = startSubscription(nodeId, "sensors")
        sensorSubscriptionPaths[nodeId] = paths
        fun markStale() {
            runOnUiThread {
                if (subscriptionEpochs[nodeId to "sensors"] !== token ||
                    pendingRemovals.contains(nodeId)) return@runOnUiThread
                for ((endpoint, endpointPaths) in paths.groupBy { it.first }) {
                    val names = endpointPaths.mapNotNull { path ->
                        SENSOR_ATTRIBUTES.firstOrNull {
                            it.first == path.second && it.second == path.third
                        }?.third
                    }
                    sensorEventSink?.success(mapOf("nodeId" to nodeId,
                        "endpoint" to endpoint, "staleMetrics" to names))
                }
            }
        }
        fun terminate() {
            runOnUiThread {
                if (subscriptionEpochs[nodeId to "sensors"] !== token) return@runOnUiThread
                markStale()
                stopSubscription(nodeId, "sensors")
                sensorSubscriptionPaths.remove(nodeId)
            }
        }
        try {
            controller.subscribeToPath(
                SubscriptionEstablishedCallback { id -> rememberSubscription(nodeId, "sensors", token, id) },
                ResubscriptionAttemptCallback { _, _ -> markStale() },
                object : ReportCallback {
                    override fun onError(attributePath: ChipAttributePath?,
                        eventPath: ChipEventPath?, ex: Exception) {
                        Log.w(TAG, "Sensor subscription failed", ex)
                        terminate()
                    }
                    override fun onReport(nodeState: NodeState) {
                        runOnUiThread {
                            if (subscriptionEpochs[nodeId to "sensors"] !== token ||
                                pendingRemovals.contains(nodeId)) return@runOnUiThread
                            try {
                                val contacts = paths.filter { it.second == 0x0045L }.map { it.first }.toSet()
                                for ((endpoint, values) in decodeSensorMeasurements(nodeState, contacts)) {
                                    val supported = paths.filter { it.first == endpoint }.map { it.second }.toSet()
                                    val filtered = values.filterKeys { name ->
                                        SENSOR_ATTRIBUTES.any { it.third == name && it.first in supported }
                                    }
                                    if (filtered.isNotEmpty()) sensorEventSink?.success(mapOf(
                                        "nodeId" to nodeId, "endpoint" to endpoint, "values" to filtered))
                                }
                            } catch (error: Exception) {
                                Log.w(TAG, "Invalid sensor report", error)
                                markStale()
                            }
                        }
                    }
                }, devicePointer, paths.map { (endpoint, cluster, attribute) ->
                    ChipAttributePath.newInstance(endpoint, cluster, attribute)
                }, null, if (paths.any { it.second == 0x0406L || it.second == 0x0045L }) 1 else 5,
                60, true, false, 0,
            )
        } catch (error: Exception) {
            Log.w(TAG, "Sensor subscription setup failed", error)
            terminate()
        }
    }

    private fun decodeElectricalMeasurements(
        nodeState: NodeState,
    ): Map<Int, Map<String, Long?>> {
        fun nullableLong(tlv: ByteArray): Long? {
            val reader = TlvReader(tlv)
            return if (reader.isNull()) {
                reader.getNull(AnonymousTag)
                null
            } else {
                reader.getLong(AnonymousTag)
            }
        }

        fun nullableEnergy(tlv: ByteArray): Long? {
            val reader = TlvReader(tlv)
            if (reader.isNull()) {
                reader.getNull(AnonymousTag)
                return null
            }
            reader.enterStructure(AnonymousTag)
            return reader.getLong(ContextSpecificTag(0))
        }

        val measurements = mutableMapOf<Int, Map<String, Long?>>()
        for ((endpoint, state) in nodeState.endpointStates) {
            if (endpoint <= 0) continue
            val values = mutableMapOf<String, Long?>()
            for ((cluster, attribute, name) in ELECTRICAL_ATTRIBUTES) {
                val tlv = state.getClusterState(cluster)
                    ?.getAttributeState(attribute)?.tlv ?: continue
                values[name] = if (cluster == 0x0091L) {
                    nullableEnergy(tlv)
                } else {
                    nullableLong(tlv)
                }
            }
            if (values.isNotEmpty()) measurements[endpoint] = values
        }
        return measurements
    }

    private fun readElectricalMeasurements(nodeId: Long, result: MethodChannel.Result) {
        withConnectedDevice(nodeId, result) { devicePointer ->
            controller.readPath(
                object : ReportCallback {
                    override fun onError(
                        attributePath: ChipAttributePath?,
                        eventPath: ChipEventPath?,
                        ex: Exception,
                    ) {
                        result.error("matter_electrical_read_failed", ex.message, null)
                    }

                    override fun onReport(nodeState: NodeState) {
                        try {
                            val measurements = decodeElectricalMeasurements(nodeState)
                            result.success(measurements.mapKeys { it.key.toString() })
                            val paths = measurements.flatMap { (endpoint, values) ->
                                ELECTRICAL_ATTRIBUTES
                                    .filter { values.containsKey(it.third) }
                                    .map { Triple(endpoint, it.first, it.second) }
                            }.sortedWith(compareBy({ it.first }, { it.second }, { it.third }))
                            if (paths.isNotEmpty() &&
                                electricalSubscriptionPaths[nodeId] != paths) {
                                try {
                                    subscribeElectricalMeasurements(nodeId, devicePointer, paths)
                                } catch (error: Exception) {
                                    electricalSubscriptionPaths.remove(nodeId)
                                    Log.e(TAG, "Electrical subscription setup failed", error)
                                }
                            } else if (paths.isEmpty()) {
                                stopSubscription(nodeId, "electrical")
                                electricalSubscriptionPaths.remove(nodeId)
                            }
                        } catch (error: Exception) {
                            result.error(
                                "matter_electrical_read_failed",
                                error.message ?: "Invalid electrical measurement",
                                null,
                            )
                        }
                    }
                },
                devicePointer,
                ELECTRICAL_ATTRIBUTES.map { (cluster, attribute, _) ->
                    ChipAttributePath.newInstance(
                        ChipPathId.forWildcard(),
                        ChipPathId.forId(cluster),
                        ChipPathId.forId(attribute),
                    )
                },
                null,
                false,
                0,
            )
        }
    }

    private fun subscribeElectricalMeasurements(
        nodeId: Long,
        devicePointer: Long,
        paths: List<Triple<Int, Long, Long>>,
    ) {
        val token = startSubscription(nodeId, "electrical")
        electricalSubscriptionPaths[nodeId] = paths

        fun markStale() {
            runOnUiThread {
                if (subscriptionEpochs[nodeId to "electrical"] !== token) {
                    return@runOnUiThread
                }
                val byEndpoint = paths.groupBy { it.first }
                for ((endpoint, endpointPaths) in byEndpoint) {
                    val names = endpointPaths.mapNotNull { path ->
                        ELECTRICAL_ATTRIBUTES.firstOrNull {
                            it.first == path.second && it.second == path.third
                        }?.third
                    }
                    electricalEventSink?.success(
                        mapOf(
                            "nodeId" to nodeId,
                            "endpoint" to endpoint,
                            "staleMetrics" to names,
                        ),
                    )
                }
            }
        }

        controller.subscribeToPath(
            SubscriptionEstablishedCallback { id ->
                rememberSubscription(nodeId, "electrical", token, id)
            },
            ResubscriptionAttemptCallback { cause, delayMs ->
                Log.w(TAG, "Electrical resubscribe cause=$cause delayMs=$delayMs")
                markStale()
            },
            object : ReportCallback {
                override fun onError(
                    attributePath: ChipAttributePath?,
                    eventPath: ChipEventPath?,
                    ex: Exception,
                ) {
                    markStale()
                    runOnUiThread {
                        if (subscriptionEpochs[nodeId to "electrical"] === token) {
                            electricalSubscriptionPaths.remove(nodeId)
                            stopSubscription(nodeId, "electrical")
                        }
                    }
                    Log.e(TAG, "Electrical subscription failed", ex)
                }

                override fun onReport(nodeState: NodeState) {
                    try {
                        val measurements = decodeElectricalMeasurements(nodeState)
                        runOnUiThread {
                            if (subscriptionEpochs[nodeId to "electrical"] !== token ||
                                pendingRemovals.contains(nodeId)) return@runOnUiThread
                            for ((endpoint, values) in measurements) {
                                if (paths.none { it.first == endpoint }) continue
                                electricalEventSink?.success(
                                    mapOf(
                                        "nodeId" to nodeId,
                                        "endpoint" to endpoint,
                                        "values" to values,
                                    ),
                                )
                            }
                        }
                    } catch (error: Exception) {
                        Log.e(TAG, "Invalid electrical report", error)
                        markStale()
                    }
                }
            },
            devicePointer,
            paths.map { (endpoint, cluster, attribute) ->
                ChipAttributePath.newInstance(endpoint, cluster, attribute)
            },
            null,
            1,
            60,
            true,
            false,
            0,
        )
    }

    private fun invokeOnOff(
        nodeId: Long,
        endpoint: Int,
        command: OnOff.Command,
        result: MethodChannel.Result,
    ) {
        withConnectedDevice(nodeId, result) { devicePointer ->
            val writer = TlvWriter()
            writer.startStructure(AnonymousTag)
            writer.endStructure()
            val invoke = InvokeElement.newInstance(
                endpoint,
                OnOff.ID,
                command.id,
                writer.getEncoded(),
                null,
            )
            controller.invoke(
                object : InvokeCallback {
                    override fun onError(ex: Exception?) {
                        result.error(
                            "matter_invoke_failed",
                            ex?.message ?: "Matter command failed",
                            null,
                        )
                    }

                    override fun onResponse(invokeElement: InvokeElement?, successCode: Long) {
                        if (successCode == STATUS_OK) {
                            result.success(null)
                        } else {
                            result.error(
                                "matter_invoke_failed",
                                "Matter command returned error",
                                successCode,
                            )
                        }
                    }
                },
                devicePointer,
                invoke,
                0,
                0,
            )
        }
    }

    private fun subscribeOnOff(nodeId: Long, devicePointer: Long, endpoints: List<Int>) {
        if (onOffSubscriptionEndpoints[nodeId] == endpoints) return
        val token = startSubscription(nodeId, "onoff")
        val paths = endpoints.map { endpoint ->
            ChipAttributePath.newInstance(
                endpoint,
                OnOff.ID,
                OnOff.Attribute.OnOff.id,
            )
        }
        controller.subscribeToPath(
            SubscriptionEstablishedCallback { subscriptionId ->
                rememberSubscription(nodeId, "onoff", token, subscriptionId)
            },
            ResubscriptionAttemptCallback { cause, delayMs ->
                Log.w(TAG, "Matter resubscribe cause=$cause delayMs=$delayMs")
            },
            object : ReportCallback {
                override fun onError(
                    attributePath: ChipAttributePath?,
                    eventPath: ChipEventPath?,
                    ex: Exception,
                ) {
                    runOnUiThread {
                        if (subscriptionEpochs[nodeId to "onoff"] === token) {
                            onOffSubscriptionEndpoints.remove(nodeId)
                            stopSubscription(nodeId, "onoff")
                            eventSink?.error("matter_subscription_lost", "OnOff reports interrupted",
                                mapOf("nodeId" to nodeId, "kind" to "onoff"))
                        }
                    }
                    Log.e(TAG, "OnOff subscription failed", ex)
                }

                override fun onReport(nodeState: NodeState) {
                    for (endpoint in endpoints) {
                        val tlv = nodeState
                            .getEndpointState(endpoint)
                            ?.getClusterState(OnOff.ID)
                            ?.getAttributeState(OnOff.Attribute.OnOff.id)
                            ?.tlv
                            ?: continue
                        val value = TlvReader(tlv).getBool(AnonymousTag)
                        runOnUiThread {
                            if (subscriptionEpochs[nodeId to "onoff"] !== token) return@runOnUiThread
                            eventSink?.success(
                                mapOf(
                                    "nodeId" to nodeId,
                                    "endpoint" to endpoint,
                                    "value" to value,
                                ),
                            )
                        }
                    }
                }
            },
            devicePointer,
            paths,
            null,
            1,
            60,
            true, // Keep OnOff, LevelControl and ColorControl subscriptions together.
            false,
            0,
        )
        onOffSubscriptionEndpoints[nodeId] = endpoints
    }

    private fun subscribeLevels(nodeId: Long, devicePointer: Long, endpoints: List<Int>) {
        val token = startSubscription(nodeId, "level")
        val paths = endpoints.map { endpoint ->
            ChipAttributePath.newInstance(endpoint, 0x0008L, 0L)
        }
        controller.subscribeToPath(
            SubscriptionEstablishedCallback { subscriptionId ->
                rememberSubscription(nodeId, "level", token, subscriptionId)
            },
            ResubscriptionAttemptCallback { cause, delayMs ->
                Log.w(TAG, "LevelControl resubscribe cause=$cause delayMs=$delayMs")
            },
            object : ReportCallback {
                override fun onError(
                    attributePath: ChipAttributePath?,
                    eventPath: ChipEventPath?,
                    ex: Exception,
                ) {
                    runOnUiThread {
                        if (subscriptionEpochs[nodeId to "level"] === token) {
                            levelSubscriptionEndpoints.remove(nodeId)
                            stopSubscription(nodeId, "level")
                            levelEventSink?.error("matter_subscription_lost", "Level reports interrupted",
                                mapOf("nodeId" to nodeId, "kind" to "level"))
                        }
                    }
                    Log.e(TAG, "LevelControl subscription failed", ex)
                }

                override fun onReport(nodeState: NodeState) {
                    for (endpoint in endpoints) {
                        val tlv = nodeState.getEndpointState(endpoint)
                            ?.getClusterState(0x0008L)
                            ?.getAttributeState(0L)?.tlv ?: continue
                        try {
                            val reader = TlvReader(tlv)
                            val level = if (reader.isNull()) {
                                reader.getNull(AnonymousTag)
                                null
                            } else {
                                reader.getUByte(AnonymousTag).toInt()
                            }
                            runOnUiThread {
                                if (subscriptionEpochs[nodeId to "level"] !== token) return@runOnUiThread
                                levelEventSink?.success(mapOf(
                                    "nodeId" to nodeId,
                                    "endpoint" to endpoint,
                                    "level" to level,
                                ))
                            }
                        } catch (error: Exception) {
                            Log.e(TAG, "Invalid LevelControl report", error)
                        }
                    }
                }
            },
            devicePointer,
            paths,
            null,
            1,
            60,
            true, // Keep OnOff, LevelControl and ColorControl subscriptions together.
            false,
            0,
        )
    }

    private fun withConnectedDevice(
        nodeId: Long,
        result: MethodChannel.Result,
        action: (Long) -> Unit,
    ) {
        controller.getConnectedDevicePointer(
            nodeId,
            object : GetConnectedDeviceCallback {
                override fun onDeviceConnected(devicePointer: Long) {
                    action(devicePointer)
                }

                override fun onConnectionFailure(nodeId: Long, error: Exception) {
                    result.error("matter_connection_failed", error.message, nodeId)
                }
            },
        )
    }

    private fun withNodeId(
        call: MethodCall,
        result: MethodChannel.Result,
        action: (Long) -> Unit,
    ) {
        val nodeId = call.argument<Number>("nodeId")?.toLong()
        if (nodeId == null || nodeId <= 0) {
            result.error("invalid_args", "nodeId is required", null)
            return
        }
        action(nodeId)
    }

    private fun withNodeAndEndpoint(
        call: MethodCall,
        result: MethodChannel.Result,
        action: (Long, Int) -> Unit,
    ) {
        val nodeId = call.argument<Number>("nodeId")?.toLong()
        val endpoint = call.argument<Number>("endpoint")?.toInt()
        if (nodeId == null || nodeId <= 0 || endpoint == null || endpoint <= 0) {
            result.error("invalid_args", "nodeId and endpoint are required", null)
            return
        }
        action(nodeId, endpoint)
    }

    private fun nextNodeId(): Long {
        val preferences = getSharedPreferences("manisa_matter", Context.MODE_PRIVATE)
        val current = preferences.getLong("next_node_id", 1L).coerceAtLeast(1L)
        preferences.edit().putLong("next_node_id", current + 1L).apply()
        return current
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }
}

/** Test roots copied from the official CHIPTool v1.5.1.0 sample for M1 hardware validation. */
private class ManisaTestAttestationTrustStore : AttestationTrustStoreDelegate {
    private val paaCertificates = listOf(TEST_PAA_FFF1_CERT, TEST_PAA_NO_VID_CERT)

    override fun getProductAttestationAuthorityCert(skid: ByteArray): ByteArray? =
        paaCertificates
            .asSequence()
            .map { Base64.decode(it, Base64.DEFAULT) }
            .firstOrNull { certificate ->
                Arrays.equals(DeviceAttestation.extractSkidFromPaaCert(certificate), skid)
            }

    companion object {
        private const val TEST_PAA_FFF1_CERT =
            "MIIBvTCCAWSgAwIBAgIITqjoMYLUHBwwCgYIKoZIzj0EAwIwMDEYMBYGA1UEAwwP\n" +
                "TWF0dGVyIFRlc3QgUEFBMRQwEgYKKwYBBAGConwCAQwERkZGMTAgFw0yMTA2Mjgx\n" +
                "NDIzNDNaGA85OTk5MTIzMTIzNTk1OVowMDEYMBYGA1UEAwwPTWF0dGVyIFRlc3Qg\n" +
                "UEFBMRQwEgYKKwYBBAGConwCAQwERkZGMTBZMBMGByqGSM49AgEGCCqGSM49AwEH\n" +
                "A0IABLbLY3KIfyko9brIGqnZOuJDHK2p154kL2UXfvnO2TKijs0Duq9qj8oYShpQ\n" +
                "NUKWDUU/MD8fGUIddR6Pjxqam3WjZjBkMBIGA1UdEwEB/wQIMAYBAf8CAQEwDgYD\n" +
                "VR0PAQH/BAQDAgEGMB0GA1UdDgQWBBRq/SJ3H1Ef7L8WQZdnENzcMaFxfjAfBgNV\n" +
                "HSMEGDAWgBRq/SJ3H1Ef7L8WQZdnENzcMaFxfjAKBggqhkjOPQQDAgNHADBEAiBQ\n" +
                "qoAC9NkyqaAFOPZTaK0P/8jvu8m+t9pWmDXPmqdRDgIgI7rI/g8j51RFtlM5CBpH\n" +
                "mUkpxyqvChVI1A0DTVFLJd4="

        private const val TEST_PAA_NO_VID_CERT =
            "MIIBkTCCATegAwIBAgIHC4+6qN2G7jAKBggqhkjOPQQDAjAaMRgwFgYDVQQDDA9N\n" +
                "YXR0ZXIgVGVzdCBQQUEwIBcNMjEwNjI4MTQyMzQzWhgPOTk5OTEyMzEyMzU5NTla\n" +
                "MBoxGDAWBgNVBAMMD01hdHRlciBUZXN0IFBBQTBZMBMGByqGSM49AgEGCCqGSM49\n" +
                "AwEHA0IABBDvAqgah7aBIfuo0xl4+AejF+UKqKgoRGgokUuTPejt1KXDnJ/3Gkzj\n" +
                "ZH/X9iZTt9JJX8ukwPR/h2iAA54HIEqjZjBkMBIGA1UdEwEB/wQIMAYBAf8CAQEw\n" +
                "DgYDVR0PAQH/BAQDAgEGMB0GA1UdDgQWBBR4XOcFuGuPTm/Hk6pgy0PqaWiC1TAf\n" +
                "BgNVHSMEGDAWgBR4XOcFuGuPTm/Hk6pgy0PqaWiC1TAKBggqhkjOPQQDAgNIADBF\n" +
                "AiEAue/bPqBqUuwL8B5h2u0sLRVt22zwFBAdq3mPrAX6R+UCIGAGHT411g2dSw1E\n" +
                "ja12EvfoXFguP8MS3Bh5TdNzcV5d"
    }
}
