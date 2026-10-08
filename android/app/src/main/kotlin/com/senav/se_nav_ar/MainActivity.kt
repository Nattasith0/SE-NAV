package com.senav.se_nav_ar

import android.os.Bundle
import android.util.Log
import com.google.android.libraries.places.api.Places
import com.google.ar.core.ArCoreApk
import com.google.ar.core.Config
import com.google.ar.core.Session
import com.google.ar.core.exceptions.UnavailableDeviceNotCompatibleException
import com.google.ar.core.exceptions.UnavailableUserDeclinedInstallationException
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var placesBridge: CampusPlacesBridge? = null
    private var arCoreChannel: MethodChannel? = null
    private var arCoreLiveViewFactory: CampusArCoreLiveViewFactory? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Initialize once per Flutter app process, including Activity recreation.
        if (!Places.isInitialized()) {
            Places.initializeWithNewPlacesApiEnabled(
                applicationContext,
                BuildConfig.PLACES_API_KEY,
            )
        }
    }

    override fun onResume() {
        super.onResume()
        arCoreLiveViewFactory?.onResume()
    }

    override fun onPause() {
        arCoreLiveViewFactory?.onPause()
        super.onPause()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        placesBridge?.dispose()
        placesBridge = CampusPlacesBridge(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "se_nav_ar/places-attribution", PlacesAttributionViewFactory(),
        )

        arCoreLiveViewFactory = CampusArCoreLiveViewFactory(
            activity = this,
            messenger = flutterEngine.dartExecutor.binaryMessenger,
        )
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "se_nav_ar/arcore-live",
            arCoreLiveViewFactory!!,
        )

        arCoreChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "se_nav_ar/arcore",
        )
        arCoreChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "checkAvailability" -> {
                    ArCoreApk.getInstance().checkAvailabilityAsync(applicationContext) { availability ->
                        result.success(arCoreAvailabilityPayload(availability))
                    }
                }
                "checkGeospatialSupport" -> {
                    var session: Session? = null
                    try {
                        session = Session(this)
                        val supported = session.isGeospatialModeSupported(
                            Config.GeospatialMode.ENABLED,
                        )
                        result.success(
                            mapOf(
                                "supported" to supported,
                                "mode" to "enabled",
                            ),
                        )
                    } catch (error: Exception) {
                        Log.e(
                            "SE_NAV_ARCORE",
                            "Geospatial support check failed.",
                            error,
                        )
                        result.error(
                            "ARCORE_GEOSPATIAL_CHECK_FAILED",
                            error.message ?: error.javaClass.simpleName,
                            null,
                        )
                    } finally {
                        session?.close()
                    }
                }
                "validateGeospatialSession" -> {
                    var session: Session? = null
                    try {
                        session = Session(this)

                        val supported = session.isGeospatialModeSupported(
                            Config.GeospatialMode.ENABLED,
                        )

                        if (!supported) {
                            result.error(
                                "ARCORE_GEOSPATIAL_UNSUPPORTED",
                                "Geospatial mode is not supported on this device.",
                                null,
                            )
                        } else {
                            val config = Config(session).apply {
                                geospatialMode = Config.GeospatialMode.ENABLED
                            }

                            session.configure(config)

                            result.success(
                                mapOf(
                                    "status" to "configured",
                                    "configured" to true,
                                    "geospatialMode" to "enabled",
                                ),
                            )
                        }
                    } catch (error: SecurityException) {
                        Log.e(
                            "SE_NAV_ARCORE",
                            "Geospatial session validation needs permission.",
                            error,
                        )
                        result.error(
                            "ARCORE_GEOSPATIAL_PERMISSION_REQUIRED",
                            error.message ?: "Required permission is missing.",
                            null,
                        )
                    } catch (error: Exception) {
                        Log.e(
                            "SE_NAV_ARCORE",
                            "Geospatial session validation failed.",
                            error,
                        )
                        result.error(
                            "ARCORE_GEOSPATIAL_SESSION_FAILED",
                            error.message ?: error.javaClass.simpleName,
                            null,
                        )
                    } finally {
                        session?.close()
                    }
                }
                "requestInstall" -> {
                    val userRequestedInstall =
                        call.argument<Boolean>("userRequestedInstall") ?: true
                    val availability =
                        ArCoreApk.getInstance().checkAvailability(applicationContext)

                    if (availability.isTransient) {
                        result.error(
                            "ARCORE_AVAILABILITY_PENDING",
                            "ARCore availability is still being checked.",
                            arCoreAvailabilityPayload(availability),
                        )
                    } else if (!availability.isSupported) {
                        result.error(
                            "ARCORE_UNSUPPORTED",
                            "ARCore is not supported on this device.",
                            arCoreAvailabilityPayload(availability),
                        )
                    } else {
                        try {
                            when (
                                ArCoreApk.getInstance().requestInstall(
                                    this,
                                    userRequestedInstall,
                                )
                            ) {
                                ArCoreApk.InstallStatus.INSTALLED -> {
                                    result.success(
                                        mapOf(
                                            "status" to "installed",
                                            "ready" to true,
                                            "installRequested" to false,
                                        ),
                                    )
                                }
                                ArCoreApk.InstallStatus.INSTALL_REQUESTED -> {
                                    result.success(
                                        mapOf(
                                            "status" to "install_requested",
                                            "ready" to false,
                                            "installRequested" to true,
                                        ),
                                    )
                                }
                            }
                        } catch (error: UnavailableUserDeclinedInstallationException) {
                            result.error(
                                "ARCORE_INSTALL_DECLINED",
                                "The user declined Google Play Services for AR installation.",
                                null,
                            )
                        } catch (error: UnavailableDeviceNotCompatibleException) {
                            result.error(
                                "ARCORE_UNSUPPORTED",
                                "ARCore is not supported on this device.",
                                null,
                            )
                        } catch (error: Exception) {
                            Log.e("SE_NAV_ARCORE", "ARCore install check failed.", error)
                            result.error(
                                "ARCORE_INSTALL_FAILED",
                                error.message ?: error.javaClass.simpleName,
                                null,
                            )
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }

    }

    private fun arCoreAvailabilityPayload(
        availability: ArCoreApk.Availability,
    ): Map<String, Any> {
        return mapOf(
            "status" to availability.name.lowercase(),
            "supported" to availability.isSupported,
            "transient" to availability.isTransient,
            "installed" to
                (availability == ArCoreApk.Availability.SUPPORTED_INSTALLED),
            "needsInstallOrUpdate" to
                (
                    availability == ArCoreApk.Availability.SUPPORTED_NOT_INSTALLED ||
                        availability == ArCoreApk.Availability.SUPPORTED_APK_TOO_OLD
                ),
            "ready" to
                (availability == ArCoreApk.Availability.SUPPORTED_INSTALLED),
        )
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        placesBridge?.dispose()
        placesBridge = null
        arCoreChannel?.setMethodCallHandler(null)
        arCoreChannel = null
        arCoreLiveViewFactory?.disposeAll()
        arCoreLiveViewFactory = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
