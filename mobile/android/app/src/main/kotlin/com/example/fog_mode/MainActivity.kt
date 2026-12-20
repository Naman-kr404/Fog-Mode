package com.example.fog_mode

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.example.fog_mode/sensors"
        private const val PREFS_NAME = "fog_mode_sensor_prefs"
        private const val KEY_LOCATION_ASKED = "location_permission_asked"
        private const val KEY_ANON_USER_ID = "anonymous_user_id"
        private const val REQUEST_CODE_LOCATION = 4102
    }

    private var pendingLocationPermissionResult: MethodChannel.Result? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    private var trackingActive = false
    private var trackingLocationListener: LocationListener? = null
    private var trackingSensorListener: SensorEventListener? = null
    private var latestTrackingLocation: Location? = null
    private var latestTrackingPressureHpa: Float? = null
    private var latestTrackingSensorName: String? = null
    private var latestTrackingBaroTimestampMs: Long = 0L

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getSensorCapabilities" -> result.success(getCapabilities())
                    "requestLocationPermission" -> handleRequestLocationPermission(result)
                    "requestBarometerPermission" -> handleRequestBarometerPermission(result)
                    "readGpsAndAltitude" -> handleReadGpsAndAltitude(result)
                    "readBarometer" -> handleReadBarometer(result)
                    "startTrackingSession" -> handleStartTrackingSession(result)
                    "stopTrackingSession" -> {
                        stopNativeTrackingSession()
                        result.success(true)
                    }
                    "readLatestSample" -> handleReadLatestSample(result)
                    "getOrCreateAnonymousUserId" -> result.success(getOrCreateAnonymousUserId())
                    "openAppSettings" -> {
                        val intent = Intent(
                            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                            Uri.fromParts("package", packageName, null)
                        )
                        startActivity(intent)
                        result.success(true)
                    }
                    "openLocationSettings" -> {
                        startActivity(Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS))
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun hasLocationPermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        val fine = checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED
        val coarse = checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED
        return fine || coarse
    }

    private fun getLocationPermissionStatus(): String {
        if (hasLocationPermission()) return "granted"
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return "granted"

        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val askedBefore = prefs.getBoolean(KEY_LOCATION_ASKED, false)
        val fineRationale =
            shouldShowRequestPermissionRationale(Manifest.permission.ACCESS_FINE_LOCATION)
        val coarseRationale =
            shouldShowRequestPermissionRationale(Manifest.permission.ACCESS_COARSE_LOCATION)

        return if (askedBefore && !fineRationale && !coarseRationale) {
            "deniedForever"
        } else {
            "denied"
        }
    }

    private fun getCapabilities(): Map<String, Any> {
        val locationManager = getSystemService(Context.LOCATION_SERVICE) as? LocationManager
        val gpsHardwarePresent = packageManager.hasSystemFeature(PackageManager.FEATURE_LOCATION_GPS) ||
            (locationManager?.allProviders?.contains(LocationManager.GPS_PROVIDER) == true)

        val locationServiceEnabled = if (locationManager == null) {
            false
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            locationManager.isLocationEnabled
        } else {
            locationManager.isProviderEnabled(LocationManager.GPS_PROVIDER) ||
                locationManager.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
        }

        val sensorManager = getSystemService(Context.SENSOR_SERVICE) as? SensorManager
        val pressureSensor = sensorManager?.getDefaultSensor(Sensor.TYPE_PRESSURE)
        val barometerPresent = pressureSensor != null

        return mapOf(
            "gpsHardwarePresent" to gpsHardwarePresent,
            "locationServiceEnabled" to locationServiceEnabled,
            "locationPermissionStatus" to getLocationPermissionStatus(),
            "barometerPresent" to barometerPresent,
            "barometerPermissionStatus" to if (barometerPresent) "granted" else "unavailable",
        )
    }

    private fun handleRequestLocationPermission(result: MethodChannel.Result) {
        if (hasLocationPermission()) {
            result.success("granted")
            return
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
            result.success("granted")
            return
        }
        if (pendingLocationPermissionResult != null) {
            result.error("BUSY", "A location permission request is already in progress.", null)
            return
        }

        getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(KEY_LOCATION_ASKED, true)
            .apply()

        pendingLocationPermissionResult = result
        requestPermissions(
            arrayOf(
                Manifest.permission.ACCESS_FINE_LOCATION,
                Manifest.permission.ACCESS_COARSE_LOCATION,
            ),
            REQUEST_CODE_LOCATION
        )
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQUEST_CODE_LOCATION) {
            val pending = pendingLocationPermissionResult
            pendingLocationPermissionResult = null
            pending?.success(getLocationPermissionStatus())
        }
    }

    private fun handleRequestBarometerPermission(result: MethodChannel.Result) {
        val sensorManager = getSystemService(Context.SENSOR_SERVICE) as? SensorManager
        val pressureSensor = sensorManager?.getDefaultSensor(Sensor.TYPE_PRESSURE)
        result.success(if (pressureSensor != null) "granted" else "unavailable")
    }

    @Suppress("MissingPermission")
    private fun handleReadGpsAndAltitude(result: MethodChannel.Result) {
        if (!hasLocationPermission()) {
            result.error("PERMISSION_DENIED", "Location permission has not been granted.", null)
            return
        }

        val locationManager = getSystemService(Context.LOCATION_SERVICE) as? LocationManager
        if (locationManager == null) {
            result.error("UNAVAILABLE", "LocationManager is unavailable on this device.", null)
            return
        }

        val gpsEnabled = locationManager.isProviderEnabled(LocationManager.GPS_PROVIDER)
        val networkEnabled = locationManager.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
        if (!gpsEnabled && !networkEnabled) {
            result.error(
                "LOCATION_DISABLED",
                "Device location services are turned off. Please enable GPS.",
                null
            )
            return
        }

        val completed = AtomicBoolean(false)
        var fallbackCandidate: Location? = null
        var networkGraceRunnable: Runnable? = null
        lateinit var timeoutRunnable: Runnable

        val listener = object : LocationListener {
            override fun onLocationChanged(location: Location) {
                if (completed.get()) return
                val isGps = location.provider == LocationManager.GPS_PROVIDER
                if (isGps || !gpsEnabled) {
                    finishSuccess(location)
                } else {
                    // Wait briefly for a GPS fix (which includes GPS altitude) before falling back to network.
                    fallbackCandidate = location
                    if (networkGraceRunnable == null) {
                        networkGraceRunnable = Runnable {
                            fallbackCandidate?.let { finishSuccess(it) }
                        }
                        mainHandler.postDelayed(networkGraceRunnable!!, 2500L)
                    }
                }
            }

            @Deprecated("Deprecated in Java")
            override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
            override fun onProviderEnabled(provider: String) {}
            override fun onProviderDisabled(provider: String) {}

            private fun finishSuccess(location: Location) {
                if (!completed.compareAndSet(false, true)) return
                mainHandler.removeCallbacks(timeoutRunnable)
                networkGraceRunnable?.let { mainHandler.removeCallbacks(it) }
                locationManager.removeUpdates(this)
                result.success(locationToMap(location))
            }
        }

        timeoutRunnable = Runnable {
            if (!completed.compareAndSet(false, true)) return@Runnable
            networkGraceRunnable?.let { mainHandler.removeCallbacks(it) }
            locationManager.removeUpdates(listener)

            val bestLastKnown = fallbackCandidate
                ?: (if (gpsEnabled) locationManager.getLastKnownLocation(LocationManager.GPS_PROVIDER) else null)
                ?: (if (networkEnabled) locationManager.getLastKnownLocation(LocationManager.NETWORK_PROVIDER) else null)

            if (bestLastKnown != null) {
                result.success(locationToMap(bestLastKnown))
            } else {
                result.error(
                    "LOCATION_TIMEOUT",
                    "Timed out waiting for a GPS fix. Move near an open window or outdoors and retry.",
                    null
                )
            }
        }

        if (gpsEnabled) {
            locationManager.requestLocationUpdates(
                LocationManager.GPS_PROVIDER,
                0L,
                0f,
                listener,
                Looper.getMainLooper()
            )
        }
        if (networkEnabled) {
            locationManager.requestLocationUpdates(
                LocationManager.NETWORK_PROVIDER,
                0L,
                0f,
                listener,
                Looper.getMainLooper()
            )
        }
        mainHandler.postDelayed(timeoutRunnable, 8000L)
    }

    private fun locationToMap(location: Location): Map<String, Any?> {
        val verticalAccuracy: Double? =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && location.hasVerticalAccuracy()) {
                location.verticalAccuracyMeters.toDouble()
            } else {
                null
            }

        return mapOf(
            "latitude" to location.latitude,
            "longitude" to location.longitude,
            "accuracyMeters" to if (location.hasAccuracy()) location.accuracy.toDouble() else null,
            "speedMps" to if (location.hasSpeed()) location.speed.toDouble() else null,
            "altitudeMeters" to if (location.hasAltitude()) location.altitude else null,
            "altitudeAccuracyMeters" to verticalAccuracy,
            "provider" to (location.provider ?: "unknown"),
            "timestampMs" to location.time,
        )
    }

    private fun getOrCreateAnonymousUserId(): String {
        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val existing = prefs.getString(KEY_ANON_USER_ID, null)
        if (!existing.isNullOrBlank()) return existing
        val created = UUID.randomUUID().toString()
        prefs.edit().putString(KEY_ANON_USER_ID, created).apply()
        return created
    }

    private fun handleReadBarometer(result: MethodChannel.Result) {
        val sensorManager = getSystemService(Context.SENSOR_SERVICE) as? SensorManager
        val pressureSensor = sensorManager?.getDefaultSensor(Sensor.TYPE_PRESSURE)
        if (sensorManager == null || pressureSensor == null) {
            result.success(mapOf("available" to false))
            return
        }

        val completed = AtomicBoolean(false)
        lateinit var timeoutRunnable: Runnable

        val listener = object : SensorEventListener {
            override fun onSensorChanged(event: SensorEvent) {
                if (event.values.isEmpty()) return
                if (!completed.compareAndSet(false, true)) return
                mainHandler.removeCallbacks(timeoutRunnable)
                sensorManager.unregisterListener(this)

                val pressureHpa = event.values[0]
                val altitudeMeters = SensorManager.getAltitude(
                    SensorManager.PRESSURE_STANDARD_ATMOSPHERE,
                    pressureHpa
                ).toDouble()

                result.success(
                    mapOf(
                        "available" to true,
                        "pressureHpa" to pressureHpa.toDouble(),
                        "altitudeMeters" to altitudeMeters,
                        "sensorName" to pressureSensor.name,
                        "timestampMs" to System.currentTimeMillis(),
                    )
                )
            }

            override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
        }

        timeoutRunnable = Runnable {
            if (!completed.compareAndSet(false, true)) return@Runnable
            sensorManager.unregisterListener(listener)
            result.error(
                "BAROMETER_TIMEOUT",
                "Barometer sensor did not provide a reading in time.",
                null
            )
        }

        val registered = sensorManager.registerListener(
            listener,
            pressureSensor,
            SensorManager.SENSOR_DELAY_UI,
            mainHandler
        )
        if (!registered) {
            result.error("UNAVAILABLE", "Could not register barometer sensor listener.", null)
            return
        }
        mainHandler.postDelayed(timeoutRunnable, 2500L)
    }

    @Suppress("MissingPermission")
    private fun handleStartTrackingSession(result: MethodChannel.Result) {
        if (!hasLocationPermission()) {
            result.error("PERMISSION_DENIED", "Location permission is required for station tracking.", null)
            return
        }
        if (trackingActive) {
            result.success(true)
            return
        }

        val locationManager = getSystemService(Context.LOCATION_SERVICE) as? LocationManager
        val gpsEnabled = locationManager?.isProviderEnabled(LocationManager.GPS_PROVIDER) == true
        val networkEnabled = locationManager?.isProviderEnabled(LocationManager.NETWORK_PROVIDER) == true
        if (locationManager == null || (!gpsEnabled && !networkEnabled)) {
            result.error("LOCATION_DISABLED", "Location services are turned off.", null)
            return
        }

        latestTrackingLocation =
            (if (gpsEnabled) locationManager.getLastKnownLocation(LocationManager.GPS_PROVIDER) else null)
                ?: (if (networkEnabled) locationManager.getLastKnownLocation(LocationManager.NETWORK_PROVIDER) else null)

        val locListener = object : LocationListener {
            override fun onLocationChanged(location: Location) {
                val prev = latestTrackingLocation
                if (prev == null ||
                    location.provider == LocationManager.GPS_PROVIDER ||
                    prev.provider != LocationManager.GPS_PROVIDER ||
                    (location.time - prev.time) > 5000L
                ) {
                    latestTrackingLocation = location
                }
            }

            @Deprecated("Deprecated in Java")
            override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
            override fun onProviderEnabled(provider: String) {}
            override fun onProviderDisabled(provider: String) {}
        }

        if (gpsEnabled) {
            locationManager.requestLocationUpdates(
                LocationManager.GPS_PROVIDER,
                1000L,
                0f,
                locListener,
                Looper.getMainLooper()
            )
        }
        if (networkEnabled) {
            locationManager.requestLocationUpdates(
                LocationManager.NETWORK_PROVIDER,
                1000L,
                0f,
                locListener,
                Looper.getMainLooper()
            )
        }
        trackingLocationListener = locListener

        val sensorManager = getSystemService(Context.SENSOR_SERVICE) as? SensorManager
        val pressureSensor = sensorManager?.getDefaultSensor(Sensor.TYPE_PRESSURE)
        if (sensorManager != null && pressureSensor != null) {
            latestTrackingSensorName = pressureSensor.name
            val baroListener = object : SensorEventListener {
                override fun onSensorChanged(event: SensorEvent) {
                    if (event.values.isNotEmpty()) {
                        latestTrackingPressureHpa = event.values[0]
                        latestTrackingBaroTimestampMs = System.currentTimeMillis()
                    }
                }

                override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
            }
            sensorManager.registerListener(
                baroListener,
                pressureSensor,
                SensorManager.SENSOR_DELAY_NORMAL,
                mainHandler
            )
            trackingSensorListener = baroListener
        }

        trackingActive = true
        result.success(true)
    }

    private fun stopNativeTrackingSession() {
        trackingActive = false
        trackingLocationListener?.let { listener ->
            (getSystemService(Context.LOCATION_SERVICE) as? LocationManager)?.removeUpdates(listener)
        }
        trackingLocationListener = null

        trackingSensorListener?.let { listener ->
            (getSystemService(Context.SENSOR_SERVICE) as? SensorManager)?.unregisterListener(listener)
        }
        trackingSensorListener = null
    }

    private fun handleReadLatestSample(result: MethodChannel.Result) {
        val gpsMap = latestTrackingLocation?.let { locationToMap(it) }
        val sensorManager = getSystemService(Context.SENSOR_SERVICE) as? SensorManager
        val pressureSensor = sensorManager?.getDefaultSensor(Sensor.TYPE_PRESSURE)
        val baroMap: Map<String, Any?> = if (pressureSensor != null && latestTrackingPressureHpa != null) {
            val p = latestTrackingPressureHpa!!
            val alt = SensorManager.getAltitude(SensorManager.PRESSURE_STANDARD_ATMOSPHERE, p).toDouble()
            mapOf(
                "available" to true,
                "pressureHpa" to p.toDouble(),
                "altitudeMeters" to alt,
                "sensorName" to (latestTrackingSensorName ?: pressureSensor.name),
                "timestampMs" to latestTrackingBaroTimestampMs,
            )
        } else {
            mapOf("available" to (pressureSensor != null))
        }

        result.success(
            mapOf(
                "gps" to gpsMap,
                "barometer" to baroMap,
            )
        )
    }

    override fun onDestroy() {
        stopNativeTrackingSession()
        super.onDestroy()
    }
}
