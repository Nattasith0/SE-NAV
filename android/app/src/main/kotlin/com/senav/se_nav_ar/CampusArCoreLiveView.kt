package com.senav.se_nav_ar

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.location.GnssStatus
import android.location.LocationManager
import android.opengl.GLES11Ext
import android.opengl.GLES20
import android.opengl.GLSurfaceView
import android.opengl.Matrix
import android.view.Surface
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.view.View
import com.google.ar.core.Anchor
import com.google.ar.core.Config
import com.google.ar.core.Coordinates2d
import com.google.ar.core.exceptions.NotYetAvailableException
import com.google.ar.core.ResolveAnchorOnTerrainFuture
import com.google.ar.core.Session
import com.google.ar.core.TrackingState
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.platform.PlatformView
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import kotlin.math.cos
import kotlin.math.sin
import javax.microedition.khronos.egl.EGLConfig
import javax.microedition.khronos.opengles.GL10

class CampusArCoreLiveView(
    private val activity: Activity,
    context: Context,
    messenger: BinaryMessenger,
    viewId: Int,
    private val onDisposed: (CampusArCoreLiveView) -> Unit,
) : PlatformView, GLSurfaceView.Renderer {

    private val surfaceView = GLSurfaceView(context)
    private val channel = MethodChannel(
        messenger,
        "se_nav_ar/arcore_live/$viewId",
    )

    private val locationManager =
        context.getSystemService(Context.LOCATION_SERVICE) as LocationManager
    private val gnssHandler = Handler(Looper.getMainLooper())

    @Volatile
    private var gnssStatusAvailable = false

    @Volatile
    private var gnssSatellitesVisible = 0

    @Volatile
    private var gnssSatellitesUsedInFix = 0

    @Volatile
    private var gnssStrongSatellitesUsedInFix = 0

    @Volatile
    private var gnssAverageUsedCn0DbHz = 0.0

    private var gnssStatusRegistered = false

    private val gnssStatusCallback =
        object : GnssStatus.Callback() {
            override fun onStarted() {
                gnssStatusAvailable = true
            }

            override fun onStopped() {
                resetGnssStatus()
            }

            override fun onSatelliteStatusChanged(status: GnssStatus) {
                gnssStatusAvailable = true
                gnssSatellitesVisible = status.satelliteCount

                var usedInFix = 0
                var strongUsedInFix = 0
                var usedCn0Total = 0.0

                for (index in 0 until status.satelliteCount) {
                    if (!status.usedInFix(index)) continue

                    usedInFix += 1
                    val cn0 = status.getCn0DbHz(index).toDouble()
                    usedCn0Total += cn0

                    if (cn0 >= GNSS_STRONG_CN0_DB_HZ) {
                        strongUsedInFix += 1
                    }
                }

                gnssSatellitesUsedInFix = usedInFix
                gnssStrongSatellitesUsedInFix = strongUsedInFix
                gnssAverageUsedCn0DbHz =
                    if (usedInFix > 0) {
                        usedCn0Total / usedInFix
                    } else {
                        0.0
                    }
            }
        }

    private var session: Session? = null
    private var textureId = 0
    private var cameraProgram = 0
    private var positionAttribute = -1
    private var texCoordAttribute = -1
    private var textureUniform = -1

    private var arrowProgram = 0
    private var arrowPositionAttribute = -1
    private var arrowMvpUniform = -1
    private var arrowModelViewUniform = -1
    private var arrowColorUniform = -1
    private var arrowDepthTextureUniform = -1
    private var arrowDepthUvTransformUniform = -1
    private var arrowDepthTexelSizeUniform = -1
    private var arrowUseDepthOcclusionUniform = -1

    private var viewportWidth = 0
    private var viewportHeight = 0

    // Reused every frame to avoid GC pressure in the GL render loop.
    private val modelMatrix = FloatArray(16)
    private val viewMatrix = FloatArray(16)
    private val projectionMatrix = FloatArray(16)
    private val viewModelMatrix = FloatArray(16)
    private val mvpMatrix = FloatArray(16)

    private var cameraUvInitialized = false

    private var sessionResumed = false
    private var surfaceReady = false
    private var disposed = false
    private var lastPoseDispatchMs = 0L

    private data class GuidanceTargetSpec(
        val id: Long,
        val latitude: Double,
        val longitude: Double,
        val bearingDegrees: Double,
        val scale: Float,
        val opacity: Float,
        val order: Int,
    )

    private class GuidanceTargetRuntime(
        var spec: GuidanceTargetSpec,
    ) {
        var revision = 1L
        var anchor: Anchor? = null
        var resolveFuture: ResolveAnchorOnTerrainFuture? = null
        var resolveToken = 0L
        var retryAfterMs = 0L
        var terrainState = "none"
    }

    // Mutated only on the GLSurfaceView render thread.
    private val guidanceTargets =
        LinkedHashMap<Long, GuidanceTargetRuntime>()

    private var primaryGuidanceTargetId: Long? = null

    @Volatile
    private var acceptedGuidanceUpdates = 0L

    @Volatile
    private var suppressedGuidanceUpdates = 0L

    @Volatile
    private var terrainAnchorState = "none"

    @Volatile
    private var worldAnchorType = "none"

    @Volatile
    private var depthSupported = false

    @Volatile
    private var depthEnabled = false

    @Volatile
    private var depthAvailable = false

    @Volatile
    private var depthWidth = 0

    @Volatile
    private var depthHeight = 0

    @Volatile
    private var depthLastSampleAgeMs = -1L

    private var lastDepthSampleElapsedMs = 0L

    private var depthTextureId = 0
    private var depthTextureAllocatedWidth = 0
    private var depthTextureAllocatedHeight = 0
    private var depthTextureHasData = false
    private var depthUploadBuffer: ByteBuffer? = null

    @Volatile
    private var depthOcclusionActive = false

    private var depthUvTransformInitialized = false
    private val depthNdcBasis = floatArrayOf(
        0f, 0f,
        1f, 0f,
        0f, 1f,
    )
    private val depthFrameTransform = FloatArray(6)
    private val depthUvTransform = FloatArray(9)

    private val quadVertices: FloatBuffer =
        createFloatBuffer(
            floatArrayOf(
                -1f, -1f,
                1f, -1f,
                -1f, 1f,
                1f, 1f,
            ),
        )

    private val transformedTexCoords: FloatBuffer =
        createFloatBuffer(FloatArray(8))

    // Local anchor coordinates are meters. The arrow lies on the local X-Z plane
    // and points toward +Z. The anchor quaternion rotates +Z into the route bearing.
    private val arrowVertices: FloatBuffer =
        createFloatBuffer(
            floatArrayOf(
                // Arrow head.
                0.00f, 0.03f, 1.20f,
                -0.65f, 0.03f, 0.15f,
                0.65f, 0.03f, 0.15f,

                // Shaft triangle 1.
                -0.24f, 0.03f, 0.15f,
                0.24f, 0.03f, 0.15f,
                -0.24f, 0.03f, -0.95f,

                // Shaft triangle 2.
                0.24f, 0.03f, 0.15f,
                0.24f, 0.03f, -0.95f,
                -0.24f, 0.03f, -0.95f,
            ),
        )

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "setGuidanceTargets" -> {
                    val rawTargets = call.argument<List<*>>("targets")

                    if (rawTargets == null || rawTargets.size > MAX_WORLD_ARROWS) {
                        result.error(
                            "ARCORE_GUIDANCE_TARGET_INVALID",
                            "Guidance target list is invalid.",
                            null,
                        )
                    } else {
                        val parsed = parseGuidanceTargets(rawTargets)

                        if (parsed == null) {
                            result.error(
                                "ARCORE_GUIDANCE_TARGET_INVALID",
                                "One or more guidance targets are invalid.",
                                null,
                            )
                        } else {
                            surfaceView.queueEvent {
                                applyGuidanceTargets(parsed)
                            }
                            result.success(null)
                        }
                    }
                }

                // Backward-compatible single-target bridge.
                "setGuidanceTarget" -> {
                    val latitude = call.argument<Double>("latitude")
                    val longitude = call.argument<Double>("longitude")
                    val routeBearingDegrees =
                        call.argument<Double>("routeBearingDegrees")

                    if (
                        latitude == null ||
                        longitude == null ||
                        routeBearingDegrees == null ||
                        latitude !in -90.0..90.0 ||
                        longitude !in -180.0..180.0 ||
                        !routeBearingDegrees.isFinite()
                    ) {
                        result.error(
                            "ARCORE_GUIDANCE_TARGET_INVALID",
                            "Guidance target coordinates or bearing are invalid.",
                            null,
                        )
                    } else {
                        val spec =
                            GuidanceTargetSpec(
                                id = 0L,
                                latitude = latitude,
                                longitude = longitude,
                                bearingDegrees =
                                    normalizeDegrees(routeBearingDegrees),
                                scale = 1.0f,
                                opacity = 0.92f,
                                order = 0,
                            )

                        surfaceView.queueEvent {
                            applyGuidanceTargets(listOf(spec))
                        }
                        result.success(null)
                    }
                }

                "clearGuidanceTargets",
                "clearGuidanceTarget" -> {
                    surfaceView.queueEvent {
                        applyGuidanceTargets(emptyList())
                    }
                    result.success(null)
                }

                else -> result.notImplemented()
            }
        }

        surfaceView.setEGLContextClientVersion(2)
        surfaceView.preserveEGLContextOnPause = true
        surfaceView.setRenderer(this)
        surfaceView.renderMode = GLSurfaceView.RENDERMODE_CONTINUOUSLY
    }

    override fun getView(): View = surfaceView

    fun resume() {
        if (disposed) return

        try {
            ensurePermissions()
            ensureSession()
            registerGnssStatus()

            if (!sessionResumed) {
                session?.resume()
                sessionResumed = true
            }

            surfaceView.onResume()
            dispatchState(
                mapOf(
                    "status" to "session_resumed",
                    "geospatialMode" to "enabled",
                ),
            )
        } catch (error: Exception) {
            Log.e(TAG, "Unable to resume live ARCore session.", error)
            dispatchError(
                code = "ARCORE_LIVE_RESUME_FAILED",
                message = error.message ?: error.javaClass.simpleName,
            )
        }
    }

    fun pause() {
        if (disposed) return

        unregisterGnssStatus()

        try {
            if (sessionResumed) {
                session?.pause()
                sessionResumed = false
            }
        } catch (error: Exception) {
            Log.w(TAG, "Unable to pause live ARCore session cleanly.", error)
        } finally {
            surfaceView.onPause()
        }
    }

    private fun ensurePermissions() {
        if (
            activity.checkSelfPermission(Manifest.permission.CAMERA) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            throw SecurityException("Camera permission is required for ARCore.")
        }

        if (
            activity.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            throw SecurityException(
                "Precise location permission is required for ARCore Geospatial.",
            )
        }
    }

    @Suppress("DEPRECATION")
    private fun registerGnssStatus() {
        if (gnssStatusRegistered) return

        try {
            gnssStatusRegistered =
                locationManager.registerGnssStatusCallback(
                    gnssStatusCallback,
                    gnssHandler,
                )
        } catch (error: SecurityException) {
            Log.w(TAG, "GNSS status permission unavailable.", error)
            gnssStatusRegistered = false
            resetGnssStatus()
        } catch (error: Exception) {
            Log.w(TAG, "Unable to register GNSS status callback.", error)
            gnssStatusRegistered = false
            resetGnssStatus()
        }
    }

    private fun unregisterGnssStatus() {
        if (!gnssStatusRegistered) {
            resetGnssStatus()
            return
        }

        try {
            locationManager.unregisterGnssStatusCallback(gnssStatusCallback)
        } catch (error: Exception) {
            Log.w(TAG, "Unable to unregister GNSS status callback.", error)
        } finally {
            gnssStatusRegistered = false
            resetGnssStatus()
        }
    }

    private fun resetGnssStatus() {
        gnssStatusAvailable = false
        gnssSatellitesVisible = 0
        gnssSatellitesUsedInFix = 0
        gnssStrongSatellitesUsedInFix = 0
        gnssAverageUsedCn0DbHz = 0.0
    }

    private fun ensureSession() {
        if (session != null) return

        val newSession = Session(activity)
        val supported = newSession.isGeospatialModeSupported(
            Config.GeospatialMode.ENABLED,
        )

        if (!supported) {
            newSession.close()
            throw IllegalStateException(
                "Geospatial mode is not supported on this device.",
            )
        }

        depthSupported =
            newSession.isDepthModeSupported(Config.DepthMode.AUTOMATIC)

        val config = Config(newSession).apply {
            geospatialMode = Config.GeospatialMode.ENABLED

            // Terrain anchors do not require local plane detection. Keeping this
            // disabled removes continuous plane-tracking work from the AR session.
            planeFindingMode = Config.PlaneFindingMode.DISABLED

            // The current renderer uses a flat cyan material and does not consume
            // ARCore light estimates, so do not spend frame time producing them.
            lightEstimationMode = Config.LightEstimationMode.DISABLED

            // D8A only enables ARCore depth generation on supported devices.
            // Actual world-arrow occlusion is wired in the next D8 renderer step.
            depthMode =
                if (depthSupported) {
                    Config.DepthMode.AUTOMATIC
                } else {
                    Config.DepthMode.DISABLED
                }
        }

        newSession.configure(config)
        depthEnabled = depthSupported
        session = newSession

        if (surfaceReady && textureId != 0) {
            newSession.setCameraTextureName(textureId)
        }

        updateDisplayGeometry(newSession)

        dispatchState(
            mapOf(
                "status" to "session_configured",
                "geospatialMode" to "enabled",
                "depthSupported" to depthSupported,
                "depthEnabled" to depthEnabled,
            ),
        )
    }

    override fun onSurfaceCreated(gl: GL10?, config: EGLConfig?) {
        textureId = createExternalCameraTexture()
        depthTextureId = createDepthTexture()
        createCameraBackgroundProgram()
        createWorldArrowProgram()

        cameraUvInitialized = false
        depthUvTransformInitialized = false
        depthTextureAllocatedWidth = 0
        depthTextureAllocatedHeight = 0
        depthTextureHasData = false
        depthOcclusionActive = false

        surfaceReady = true

        try {
            session?.setCameraTextureName(textureId)
        } catch (error: Exception) {
            Log.e(TAG, "Unable to attach ARCore camera texture.", error)
            dispatchError(
                code = "ARCORE_CAMERA_TEXTURE_FAILED",
                message = error.message ?: error.javaClass.simpleName,
            )
        }
    }

    override fun onSurfaceChanged(gl: GL10?, width: Int, height: Int) {
        viewportWidth = width
        viewportHeight = height
        cameraUvInitialized = false
        depthUvTransformInitialized = false
        GLES20.glViewport(0, 0, width, height)
        session?.let(::updateDisplayGeometry)
    }

    override fun onDrawFrame(gl: GL10?) {
        GLES20.glClearColor(0f, 0f, 0f, 1f)
        GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT or GLES20.GL_DEPTH_BUFFER_BIT)

        if (!sessionResumed || !surfaceReady || textureId == 0) return

        val currentSession = session ?: return

        try {
            val frame = currentSession.update()
            drawCameraBackground(frame)

            val earth = currentSession.earth
            val earthTracking = earth?.trackingState
            val earthState = earth?.earthState
            val cameraTracking = frame.camera.trackingState

            val trackingReady =
                earth != null &&
                    earthTracking == TrackingState.TRACKING &&
                    cameraTracking == TrackingState.TRACKING

            val now = SystemClock.elapsedRealtime()

            if (trackingReady) {
                // Camera + world rendering stay at display-frame rate.
                syncWorldAnchors(earth!!)

                val worldArrowTracking =
                    guidanceTargets.values.any {
                        it.anchor?.trackingState == TrackingState.TRACKING
                    }

                updateDepthForFrame(
                    frame = frame,
                    cameraTracking = cameraTracking,
                    nowElapsedMs = now,
                    realtimeForOcclusion = worldArrowTracking,
                )

                drawWorldArrows(frame.camera)
            } else {
                depthOcclusionActive = false

                // Keep low-frequency diagnostics alive even when no world arrow is
                // visible. This preserves the D8A device-capability HUD.
                updateDepthForFrame(
                    frame = frame,
                    cameraTracking = cameraTracking,
                    nowElapsedMs = now,
                    realtimeForOcclusion = false,
                )

                if (earthTracking != TrackingState.TRACKING) {
                    detachResolvedWorldAnchors()
                }
            }

            // Flutter only needs navigation/diagnostic state a few times per second.
            // Keep all GL work above this throttle so the camera remains smooth.
            if (now - lastPoseDispatchMs < POSE_DISPATCH_INTERVAL_MS) return
            lastPoseDispatchMs = now

            val pose =
                if (trackingReady) {
                    earth!!.cameraGeospatialPose
                } else {
                    null
                }

            if (pose != null) {
                dispatchState(
                    mapOf(
                        "status" to "tracking",
                        "earthTrackingState" to
                            (earthTracking?.name?.lowercase() ?: "unavailable"),
                        "earthState" to
                            (earthState?.name?.lowercase() ?: "unavailable"),
                        "cameraTrackingState" to cameraTracking.name.lowercase(),
                        "latitude" to pose.latitude,
                        "longitude" to pose.longitude,
                        "altitude" to pose.altitude,
                        "horizontalAccuracy" to pose.horizontalAccuracy,
                        "verticalAccuracy" to pose.verticalAccuracy,
                        "gnssStatusAvailable" to gnssStatusAvailable,
                        "gnssSatellitesVisible" to gnssSatellitesVisible,
                        "gnssSatellitesUsedInFix" to gnssSatellitesUsedInFix,
                        "gnssStrongSatellitesUsedInFix" to
                            gnssStrongSatellitesUsedInFix,
                        "gnssAverageUsedCn0DbHz" to gnssAverageUsedCn0DbHz,
                        "depthSupported" to depthSupported,
                        "depthEnabled" to depthEnabled,
                        "depthAvailable" to depthAvailable,
                        "depthWidth" to depthWidth,
                        "depthHeight" to depthHeight,
                        "depthLastSampleAgeMs" to depthLastSampleAgeMs,
                        "depthOcclusionActive" to depthOcclusionActive,
                        "guidanceTargetCount" to guidanceTargets.size,
                        "worldAnchorTrackingCount" to
                            guidanceTargets.values.count {
                                it.anchor?.trackingState == TrackingState.TRACKING
                            },
                        "worldAnchorTrackingState" to
                            primaryWorldAnchorTrackingState(),
                        "worldAnchorType" to worldAnchorType,
                        "terrainAnchorState" to terrainAnchorState,
                        "acceptedGuidanceUpdates" to acceptedGuidanceUpdates,
                        "suppressedGuidanceUpdates" to suppressedGuidanceUpdates,
                    ),
                )
            } else {
                dispatchState(
                    mapOf(
                        "status" to "waiting_for_tracking",
                        "earthTrackingState" to
                            (earthTracking?.name?.lowercase() ?: "unavailable"),
                        "earthState" to
                            (earthState?.name?.lowercase() ?: "unavailable"),
                        "cameraTrackingState" to cameraTracking.name.lowercase(),
                        "gnssStatusAvailable" to gnssStatusAvailable,
                        "gnssSatellitesVisible" to gnssSatellitesVisible,
                        "gnssSatellitesUsedInFix" to gnssSatellitesUsedInFix,
                        "gnssStrongSatellitesUsedInFix" to
                            gnssStrongSatellitesUsedInFix,
                        "gnssAverageUsedCn0DbHz" to gnssAverageUsedCn0DbHz,
                        "depthSupported" to depthSupported,
                        "depthEnabled" to depthEnabled,
                        "depthAvailable" to depthAvailable,
                        "depthWidth" to depthWidth,
                        "depthHeight" to depthHeight,
                        "depthLastSampleAgeMs" to depthLastSampleAgeMs,
                        "depthOcclusionActive" to depthOcclusionActive,
                        "guidanceTargetCount" to guidanceTargets.size,
                        "worldAnchorTrackingCount" to
                            guidanceTargets.values.count {
                                it.anchor?.trackingState == TrackingState.TRACKING
                            },
                        "worldAnchorTrackingState" to
                            primaryWorldAnchorTrackingState(),
                        "worldAnchorType" to worldAnchorType,
                        "terrainAnchorState" to terrainAnchorState,
                    ),
                )
            }
        } catch (error: Exception) {
            Log.e(TAG, "Live ARCore frame update failed.", error)
            dispatchError(
                code = "ARCORE_LIVE_UPDATE_FAILED",
                message = error.message ?: error.javaClass.simpleName,
            )
        }
    }

    override fun dispose() {
        if (disposed) return
        disposed = true

        try {
            if (sessionResumed) {
                session?.pause()
                sessionResumed = false
            }
        } catch (error: Exception) {
            Log.w(TAG, "Unable to pause ARCore session while disposing.", error)
        }

        unregisterGnssStatus()

        try {
            session?.close()
        } catch (error: Exception) {
            Log.w(TAG, "Unable to close ARCore session cleanly.", error)
        }

        clearAllGuidanceTargets()
        session = null
        surfaceReady = false
        cameraUvInitialized = false
        depthAvailable = false
        depthWidth = 0
        depthHeight = 0
        depthLastSampleAgeMs = -1L
        lastDepthSampleElapsedMs = 0L
        depthOcclusionActive = false
        depthTextureId = 0
        depthTextureAllocatedWidth = 0
        depthTextureAllocatedHeight = 0
        depthTextureHasData = false
        depthUploadBuffer = null
        depthUvTransformInitialized = false
        textureId = 0
        cameraProgram = 0
        positionAttribute = -1
        texCoordAttribute = -1
        textureUniform = -1
        arrowProgram = 0
        arrowPositionAttribute = -1
        arrowMvpUniform = -1
        arrowModelViewUniform = -1
        arrowColorUniform = -1
        arrowDepthTextureUniform = -1
        arrowDepthUvTransformUniform = -1
        arrowDepthTexelSizeUniform = -1
        arrowUseDepthOcclusionUniform = -1
        channel.setMethodCallHandler(null)
        onDisposed(this)
    }

    private fun updateDisplayGeometry(currentSession: Session) {
        if (viewportWidth <= 0 || viewportHeight <= 0) return

        val rotation = surfaceView.display?.rotation ?: Surface.ROTATION_0
        currentSession.setDisplayGeometry(
            rotation,
            viewportWidth,
            viewportHeight,
        )
    }

    private fun createCameraBackgroundProgram() {
        val vertexShader = compileShader(
            GLES20.GL_VERTEX_SHADER,
            VERTEX_SHADER,
        )
        val fragmentShader = compileShader(
            GLES20.GL_FRAGMENT_SHADER,
            FRAGMENT_SHADER,
        )

        cameraProgram = GLES20.glCreateProgram()
        GLES20.glAttachShader(cameraProgram, vertexShader)
        GLES20.glAttachShader(cameraProgram, fragmentShader)
        GLES20.glLinkProgram(cameraProgram)

        val linkStatus = IntArray(1)
        GLES20.glGetProgramiv(
            cameraProgram,
            GLES20.GL_LINK_STATUS,
            linkStatus,
            0,
        )
        if (linkStatus[0] == 0) {
            val info = GLES20.glGetProgramInfoLog(cameraProgram)
            GLES20.glDeleteProgram(cameraProgram)
            cameraProgram = 0
            throw IllegalStateException(
                "Unable to link ARCore camera shader: $info",
            )
        }

        positionAttribute =
            GLES20.glGetAttribLocation(cameraProgram, "a_Position")
        texCoordAttribute =
            GLES20.glGetAttribLocation(cameraProgram, "a_TexCoord")
        textureUniform =
            GLES20.glGetUniformLocation(cameraProgram, "u_Texture")

        GLES20.glDeleteShader(vertexShader)
        GLES20.glDeleteShader(fragmentShader)
    }

    private fun compileShader(type: Int, source: String): Int {
        val shader = GLES20.glCreateShader(type)
        GLES20.glShaderSource(shader, source)
        GLES20.glCompileShader(shader)

        val compileStatus = IntArray(1)
        GLES20.glGetShaderiv(
            shader,
            GLES20.GL_COMPILE_STATUS,
            compileStatus,
            0,
        )

        if (compileStatus[0] == 0) {
            val info = GLES20.glGetShaderInfoLog(shader)
            GLES20.glDeleteShader(shader)
            throw IllegalStateException(
                "Unable to compile ARCore camera shader: $info",
            )
        }

        return shader
    }

    private fun drawCameraBackground(frame: com.google.ar.core.Frame) {
        if (cameraProgram == 0 || textureId == 0) return
        if (frame.timestamp == 0L) return

        if (!cameraUvInitialized || frame.hasDisplayGeometryChanged()) {
            transformedTexCoords.position(0)
            quadVertices.position(0)

            frame.transformCoordinates2d(
                Coordinates2d.OPENGL_NORMALIZED_DEVICE_COORDINATES,
                quadVertices,
                Coordinates2d.TEXTURE_NORMALIZED,
                transformedTexCoords,
            )

            cameraUvInitialized = true
        }

        quadVertices.position(0)
        transformedTexCoords.position(0)

        GLES20.glDisable(GLES20.GL_DEPTH_TEST)
        GLES20.glDepthMask(false)
        GLES20.glUseProgram(cameraProgram)

        GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
        GLES20.glBindTexture(
            GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
            textureId,
        )
        GLES20.glUniform1i(textureUniform, 0)

        GLES20.glEnableVertexAttribArray(positionAttribute)
        GLES20.glVertexAttribPointer(
            positionAttribute,
            2,
            GLES20.GL_FLOAT,
            false,
            0,
            quadVertices,
        )

        GLES20.glEnableVertexAttribArray(texCoordAttribute)
        GLES20.glVertexAttribPointer(
            texCoordAttribute,
            2,
            GLES20.GL_FLOAT,
            false,
            0,
            transformedTexCoords,
        )

        GLES20.glDrawArrays(
            GLES20.GL_TRIANGLE_STRIP,
            0,
            4,
        )

        GLES20.glDisableVertexAttribArray(positionAttribute)
        GLES20.glDisableVertexAttribArray(texCoordAttribute)
        GLES20.glBindTexture(
            GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
            0,
        )
        GLES20.glUseProgram(0)
        GLES20.glDepthMask(true)
    }

    private fun createFloatBuffer(values: FloatArray): FloatBuffer {
        return ByteBuffer
            .allocateDirect(values.size * Float.SIZE_BYTES)
            .order(ByteOrder.nativeOrder())
            .asFloatBuffer()
            .apply {
                put(values)
                position(0)
            }
    }

    private fun createExternalCameraTexture(): Int {
        val textures = IntArray(1)
        GLES20.glGenTextures(1, textures, 0)

        val id = textures[0]
        GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, id)
        GLES20.glTexParameteri(
            GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
            GLES20.GL_TEXTURE_MIN_FILTER,
            GLES20.GL_LINEAR,
        )
        GLES20.glTexParameteri(
            GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
            GLES20.GL_TEXTURE_MAG_FILTER,
            GLES20.GL_LINEAR,
        )
        GLES20.glTexParameteri(
            GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
            GLES20.GL_TEXTURE_WRAP_S,
            GLES20.GL_CLAMP_TO_EDGE,
        )
        GLES20.glTexParameteri(
            GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
            GLES20.GL_TEXTURE_WRAP_T,
            GLES20.GL_CLAMP_TO_EDGE,
        )
        GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, 0)

        return id
    }

    private fun createDepthTexture(): Int {
        val textures = IntArray(1)
        GLES20.glGenTextures(1, textures, 0)

        val id = textures[0]
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, id)
        GLES20.glTexParameteri(
            GLES20.GL_TEXTURE_2D,
            GLES20.GL_TEXTURE_MIN_FILTER,
            GLES20.GL_LINEAR,
        )
        GLES20.glTexParameteri(
            GLES20.GL_TEXTURE_2D,
            GLES20.GL_TEXTURE_MAG_FILTER,
            GLES20.GL_LINEAR,
        )
        GLES20.glTexParameteri(
            GLES20.GL_TEXTURE_2D,
            GLES20.GL_TEXTURE_WRAP_S,
            GLES20.GL_CLAMP_TO_EDGE,
        )
        GLES20.glTexParameteri(
            GLES20.GL_TEXTURE_2D,
            GLES20.GL_TEXTURE_WRAP_T,
            GLES20.GL_CLAMP_TO_EDGE,
        )
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, 0)

        return id
    }

    private fun parseGuidanceTargets(
        rawTargets: List<*>,
    ): List<GuidanceTargetSpec>? {
        val result = ArrayList<GuidanceTargetSpec>(rawTargets.size)
        val ids = HashSet<Long>()

        for ((index, raw) in rawTargets.withIndex()) {
            val map = raw as? Map<*, *> ?: return null
            val id = (map["id"] as? Number)?.toLong() ?: return null
            val latitude =
                (map["latitude"] as? Number)?.toDouble() ?: return null
            val longitude =
                (map["longitude"] as? Number)?.toDouble() ?: return null
            val bearing =
                (map["routeBearingDegrees"] as? Number)?.toDouble()
                    ?: return null
            val scale =
                ((map["scale"] as? Number)?.toFloat() ?: 1.0f)
            val opacity =
                ((map["opacity"] as? Number)?.toFloat() ?: 0.92f)
            val order =
                (map["order"] as? Number)?.toInt() ?: index

            if (
                id < 0L ||
                !ids.add(id) ||
                latitude !in -90.0..90.0 ||
                longitude !in -180.0..180.0 ||
                !bearing.isFinite() ||
                !scale.isFinite() ||
                scale !in 0.25f..2.0f ||
                !opacity.isFinite() ||
                opacity !in 0.05f..1.0f
            ) {
                return null
            }

            result.add(
                GuidanceTargetSpec(
                    id = id,
                    latitude = latitude,
                    longitude = longitude,
                    bearingDegrees = normalizeDegrees(bearing),
                    scale = scale,
                    opacity = opacity,
                    order = order,
                ),
            )
        }

        return result.sortedBy { it.order }
    }

    private fun applyGuidanceTargets(
        specs: List<GuidanceTargetSpec>,
    ) {
        if (disposed) return

        val limitedSpecs =
            specs
                .sortedBy { it.order }
                .take(MAX_WORLD_ARROWS)

        val desiredIds =
            limitedSpecs.mapTo(HashSet<Long>()) { it.id }

        val staleIds =
            guidanceTargets.keys
                .filter { it !in desiredIds }

        for (id in staleIds) {
            guidanceTargets.remove(id)?.let(::disposeTargetRuntime)
        }

        var changed = staleIds.isNotEmpty()

        val reordered =
            LinkedHashMap<Long, GuidanceTargetRuntime>()

        for (spec in limitedSpecs) {
            val existing = guidanceTargets[spec.id]

            if (existing == null) {
                reordered[spec.id] = GuidanceTargetRuntime(spec)
                changed = true
                continue
            }

            val spatiallyChanged =
                haversineMeters(
                    existing.spec.latitude,
                    existing.spec.longitude,
                    spec.latitude,
                    spec.longitude,
                ) >= MULTI_TARGET_MOVE_THRESHOLD_METERS ||
                    angularDifferenceDegrees(
                        existing.spec.bearingDegrees,
                        spec.bearingDegrees,
                    ) >= MULTI_TARGET_BEARING_THRESHOLD_DEGREES

            if (spatiallyChanged) {
                invalidateTargetRuntime(existing)
                existing.revision += 1L
                changed = true
            }

            // Scale/opacity/order can change without recreating the Terrain anchor.
            existing.spec = spec
            reordered[spec.id] = existing
        }

        guidanceTargets.clear()
        guidanceTargets.putAll(reordered)
        primaryGuidanceTargetId = limitedSpecs.firstOrNull()?.id

        if (guidanceTargets.isEmpty()) {
            terrainAnchorState = "none"
            worldAnchorType = "none"
        } else {
            worldAnchorType = "terrain"
            refreshPrimaryTerrainState()
        }

        if (changed) {
            acceptedGuidanceUpdates += 1L
        } else {
            suppressedGuidanceUpdates += 1L
        }
    }

    private fun syncWorldAnchors(
        earth: com.google.ar.core.Earth,
    ) {
        for (runtime in guidanceTargets.values) {
            syncTargetAnchor(
                earth = earth,
                runtime = runtime,
            )
        }

        refreshPrimaryTerrainState()
    }

    private fun syncTargetAnchor(
        earth: com.google.ar.core.Earth,
        runtime: GuidanceTargetRuntime,
    ) {
        if (
            runtime.anchor?.trackingState != TrackingState.STOPPED &&
            runtime.anchor != null
        ) {
            return
        }

        if (runtime.resolveFuture != null) return

        val now = SystemClock.elapsedRealtime()
        if (now < runtime.retryAfterMs) return

        val spec = runtime.spec
        val runtimeRevision = runtime.revision
        val requestToken = ++runtime.resolveToken

        val yawRadians =
            Math.toRadians(180.0 - spec.bearingDegrees)
        val qy = sin(yawRadians / 2.0).toFloat()
        val qw = cos(yawRadians / 2.0).toFloat()

        runtime.terrainState = "resolving"
        refreshPrimaryTerrainState()

        try {
            runtime.resolveFuture =
                earth.resolveAnchorOnTerrainAsync(
                    spec.latitude,
                    spec.longitude,
                    TERRAIN_ARROW_HEIGHT_METERS,
                    0f,
                    qy,
                    0f,
                    qw,
                ) { resolvedAnchor, state ->
                    surfaceView.queueEvent {
                        val current =
                            guidanceTargets[spec.id]

                        if (
                            disposed ||
                            current !== runtime ||
                            requestToken != runtime.resolveToken ||
                            runtimeRevision != runtime.revision
                        ) {
                            try {
                                resolvedAnchor?.detach()
                            } catch (_: Exception) {
                            }
                            return@queueEvent
                        }

                        runtime.resolveFuture = null
                        runtime.terrainState =
                            state.name.lowercase()

                        if (
                            state == Anchor.TerrainAnchorState.SUCCESS &&
                            resolvedAnchor != null
                        ) {
                            try {
                                runtime.anchor?.detach()
                            } catch (_: Exception) {
                            }

                            runtime.anchor = resolvedAnchor
                            runtime.retryAfterMs = 0L
                        } else {
                            try {
                                resolvedAnchor?.detach()
                            } catch (_: Exception) {
                            }

                            runtime.anchor = null
                            runtime.retryAfterMs =
                                SystemClock.elapsedRealtime() +
                                    when (state) {
                                        Anchor.TerrainAnchorState.ERROR_INTERNAL ->
                                            TERRAIN_RETRY_INTERNAL_MS
                                        Anchor.TerrainAnchorState.ERROR_UNSUPPORTED_LOCATION,
                                        Anchor.TerrainAnchorState.ERROR_NOT_AUTHORIZED ->
                                            TERRAIN_RETRY_LONG_MS
                                        else -> TERRAIN_RETRY_INTERNAL_MS
                                    }
                        }

                        refreshPrimaryTerrainState()
                    }
                }
        } catch (error: Exception) {
            Log.w(
                TAG,
                "Unable to resolve multi-waypoint Terrain anchor.",
                error,
            )
            runtime.resolveFuture = null
            runtime.anchor = null
            runtime.terrainState = "error_exception"
            runtime.retryAfterMs =
                SystemClock.elapsedRealtime() +
                    TERRAIN_RETRY_INTERNAL_MS
            refreshPrimaryTerrainState()
        }
    }

    private fun invalidateTargetRuntime(
        runtime: GuidanceTargetRuntime,
    ) {
        runtime.resolveToken += 1L

        try {
            runtime.resolveFuture?.cancel()
        } catch (error: Exception) {
            Log.w(TAG, "Unable to cancel Terrain anchor resolve.", error)
        } finally {
            runtime.resolveFuture = null
        }

        try {
            runtime.anchor?.detach()
        } catch (error: Exception) {
            Log.w(TAG, "Unable to detach guidance Terrain anchor.", error)
        } finally {
            runtime.anchor = null
        }

        runtime.terrainState = "none"
        runtime.retryAfterMs = 0L
    }

    private fun disposeTargetRuntime(
        runtime: GuidanceTargetRuntime,
    ) {
        invalidateTargetRuntime(runtime)
    }

    private fun detachResolvedWorldAnchors() {
        for (runtime in guidanceTargets.values) {
            invalidateTargetRuntime(runtime)
        }
        refreshPrimaryTerrainState()
    }

    private fun clearAllGuidanceTargets() {
        for (runtime in guidanceTargets.values) {
            disposeTargetRuntime(runtime)
        }

        guidanceTargets.clear()
        primaryGuidanceTargetId = null
        terrainAnchorState = "none"
        worldAnchorType = "none"
    }

    private fun refreshPrimaryTerrainState() {
        val primary =
            primaryGuidanceTargetId
                ?.let(guidanceTargets::get)

        terrainAnchorState =
            primary?.terrainState ?: "none"

        worldAnchorType =
            if (primary != null) "terrain" else "none"
    }

    private fun primaryWorldAnchorTrackingState(): String {
        val primary =
            primaryGuidanceTargetId
                ?.let(guidanceTargets::get)

        return primary
            ?.anchor
            ?.trackingState
            ?.name
            ?.lowercase()
            ?: "none"
    }

    private fun updateDepthForFrame(
        frame: com.google.ar.core.Frame,
        cameraTracking: TrackingState,
        nowElapsedMs: Long,
        realtimeForOcclusion: Boolean,
    ) {
        if (
            !depthEnabled ||
            depthTextureId == 0 ||
            cameraTracking != TrackingState.TRACKING
        ) {
            depthAvailable = false
            depthOcclusionActive = false
            depthLastSampleAgeMs = -1L
            return
        }

        updateDepthUvTransform(frame)

        val shouldAcquire =
            realtimeForOcclusion ||
                nowElapsedMs - lastDepthSampleElapsedMs >=
                DEPTH_DIAGNOSTIC_SAMPLE_INTERVAL_MS

        if (!shouldAcquire) {
            depthLastSampleAgeMs =
                if (lastDepthSampleElapsedMs > 0L) {
                    nowElapsedMs - lastDepthSampleElapsedMs
                } else {
                    -1L
                }
            depthOcclusionActive = false
            return
        }

        try {
            frame.acquireDepthImage16Bits().use { depthImage ->
                depthWidth = depthImage.width
                depthHeight = depthImage.height

                if (realtimeForOcclusion) {
                    uploadDepthImage(depthImage)
                }

                depthAvailable = true
                lastDepthSampleElapsedMs = nowElapsedMs
                depthLastSampleAgeMs = 0L
                depthOcclusionActive =
                    realtimeForOcclusion &&
                        depthTextureHasData &&
                        depthUvTransformInitialized
            }
        } catch (_: NotYetAvailableException) {
            val age =
                if (lastDepthSampleElapsedMs > 0L) {
                    nowElapsedMs - lastDepthSampleElapsedMs
                } else {
                    -1L
                }

            depthLastSampleAgeMs = age
            depthAvailable =
                age in 0..DEPTH_RECENT_SAMPLE_MAX_AGE_MS

            // A single missed depth frame is normal. Reuse the latest GPU depth
            // texture for a very short period so occlusion does not flicker.
            depthOcclusionActive =
                realtimeForOcclusion &&
                    depthTextureHasData &&
                    depthUvTransformInitialized &&
                    age in 0..DEPTH_OCCLUSION_MAX_STALE_MS
        } catch (error: Exception) {
            depthAvailable = false
            depthOcclusionActive = false
            Log.w(TAG, "Unable to update ARCore depth texture.", error)
        }
    }

    private fun updateDepthUvTransform(frame: com.google.ar.core.Frame) {
        if (
            depthUvTransformInitialized &&
            !frame.hasDisplayGeometryChanged()
        ) {
            return
        }

        frame.transformCoordinates2d(
            Coordinates2d.OPENGL_NORMALIZED_DEVICE_COORDINATES,
            depthNdcBasis,
            Coordinates2d.TEXTURE_NORMALIZED,
            depthFrameTransform,
        )

        val originX = depthFrameTransform[0]
        val originY = depthFrameTransform[1]

        // Column-major affine transform matching the ARCore Depth sample.
        depthUvTransform[0] = depthFrameTransform[2] - originX
        depthUvTransform[1] = depthFrameTransform[3] - originY
        depthUvTransform[2] = 0f

        depthUvTransform[3] = depthFrameTransform[4] - originX
        depthUvTransform[4] = depthFrameTransform[5] - originY
        depthUvTransform[5] = 0f

        depthUvTransform[6] = originX
        depthUvTransform[7] = originY
        depthUvTransform[8] = 1f

        depthUvTransformInitialized = true
    }

    private fun uploadDepthImage(depthImage: android.media.Image) {
        val plane = depthImage.planes[0]
        val source = plane.buffer
        val width = depthImage.width
        val height = depthImage.height

        val uploadBuffer =
            if (
                plane.pixelStride == DEPTH_BYTES_PER_PIXEL &&
                plane.rowStride == width * DEPTH_BYTES_PER_PIXEL
            ) {
                source.position(0)
                source
            } else {
                repackDepthPlane(
                    source = source,
                    width = width,
                    height = height,
                    rowStride = plane.rowStride,
                    pixelStride = plane.pixelStride,
                )
            }

        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, depthTextureId)
        GLES20.glPixelStorei(GLES20.GL_UNPACK_ALIGNMENT, 1)

        if (
            depthTextureAllocatedWidth != width ||
            depthTextureAllocatedHeight != height
        ) {
            GLES20.glTexImage2D(
                GLES20.GL_TEXTURE_2D,
                0,
                GLES20.GL_LUMINANCE_ALPHA,
                width,
                height,
                0,
                GLES20.GL_LUMINANCE_ALPHA,
                GLES20.GL_UNSIGNED_BYTE,
                uploadBuffer,
            )
            depthTextureAllocatedWidth = width
            depthTextureAllocatedHeight = height
        } else {
            GLES20.glTexSubImage2D(
                GLES20.GL_TEXTURE_2D,
                0,
                0,
                0,
                width,
                height,
                GLES20.GL_LUMINANCE_ALPHA,
                GLES20.GL_UNSIGNED_BYTE,
                uploadBuffer,
            )
        }

        GLES20.glPixelStorei(GLES20.GL_UNPACK_ALIGNMENT, 4)
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, 0)
        depthTextureHasData = true
    }

    private fun repackDepthPlane(
        source: ByteBuffer,
        width: Int,
        height: Int,
        rowStride: Int,
        pixelStride: Int,
    ): ByteBuffer {
        val requiredBytes = width * height * DEPTH_BYTES_PER_PIXEL
        var target = depthUploadBuffer

        if (target == null || target.capacity() < requiredBytes) {
            target =
                ByteBuffer
                    .allocateDirect(requiredBytes)
                    .order(ByteOrder.nativeOrder())
            depthUploadBuffer = target
        }

        target.clear()

        for (y in 0 until height) {
            val rowStart = y * rowStride

            for (x in 0 until width) {
                val sourceIndex = rowStart + x * pixelStride
                target.put(source.get(sourceIndex))
                target.put(source.get(sourceIndex + 1))
            }
        }

        target.flip()
        return target
    }

    private fun createWorldArrowProgram() {
        val vertexShader = compileShader(
            GLES20.GL_VERTEX_SHADER,
            ARROW_VERTEX_SHADER,
        )
        val fragmentShader = compileShader(
            GLES20.GL_FRAGMENT_SHADER,
            ARROW_FRAGMENT_SHADER,
        )

        arrowProgram = GLES20.glCreateProgram()
        GLES20.glAttachShader(arrowProgram, vertexShader)
        GLES20.glAttachShader(arrowProgram, fragmentShader)
        GLES20.glLinkProgram(arrowProgram)

        val linkStatus = IntArray(1)
        GLES20.glGetProgramiv(
            arrowProgram,
            GLES20.GL_LINK_STATUS,
            linkStatus,
            0,
        )

        if (linkStatus[0] == 0) {
            val info = GLES20.glGetProgramInfoLog(arrowProgram)
            GLES20.glDeleteProgram(arrowProgram)
            arrowProgram = 0
            throw IllegalStateException(
                "Unable to link ARCore world-arrow shader: $info",
            )
        }

        arrowPositionAttribute =
            GLES20.glGetAttribLocation(arrowProgram, "a_Position")
        arrowMvpUniform =
            GLES20.glGetUniformLocation(arrowProgram, "u_Mvp")
        arrowModelViewUniform =
            GLES20.glGetUniformLocation(arrowProgram, "u_ModelView")
        arrowColorUniform =
            GLES20.glGetUniformLocation(arrowProgram, "u_Color")
        arrowDepthTextureUniform =
            GLES20.glGetUniformLocation(arrowProgram, "u_DepthTexture")
        arrowDepthUvTransformUniform =
            GLES20.glGetUniformLocation(arrowProgram, "u_DepthUvTransform")
        arrowDepthTexelSizeUniform =
            GLES20.glGetUniformLocation(arrowProgram, "u_DepthTexelSize")
        arrowUseDepthOcclusionUniform =
            GLES20.glGetUniformLocation(arrowProgram, "u_UseDepthOcclusion")

        GLES20.glDeleteShader(vertexShader)
        GLES20.glDeleteShader(fragmentShader)
    }

    private fun drawWorldArrows(
        camera: com.google.ar.core.Camera,
    ) {
        if (arrowProgram == 0) return

        var hasTrackingTarget = false

        for (runtime in guidanceTargets.values) {
            if (runtime.anchor?.trackingState == TrackingState.TRACKING) {
                hasTrackingTarget = true
                break
            }
        }

        if (!hasTrackingTarget) return

        camera.getViewMatrix(viewMatrix, 0)
        camera.getProjectionMatrix(
            projectionMatrix,
            0,
            0.1f,
            100.0f,
        )

        GLES20.glEnable(GLES20.GL_BLEND)
        GLES20.glBlendFunc(
            GLES20.GL_SRC_ALPHA,
            GLES20.GL_ONE_MINUS_SRC_ALPHA,
        )
        GLES20.glEnable(GLES20.GL_DEPTH_TEST)
        GLES20.glDepthMask(true)
        GLES20.glUseProgram(arrowProgram)

        val useDepthOcclusion =
            depthOcclusionActive &&
                depthTextureId != 0 &&
                depthTextureHasData &&
                depthWidth > 0 &&
                depthHeight > 0

        GLES20.glUniform1f(
            arrowUseDepthOcclusionUniform,
            if (useDepthOcclusion) 1.0f else 0.0f,
        )

        if (useDepthOcclusion) {
            GLES20.glActiveTexture(GLES20.GL_TEXTURE1)
            GLES20.glBindTexture(
                GLES20.GL_TEXTURE_2D,
                depthTextureId,
            )
            GLES20.glUniform1i(
                arrowDepthTextureUniform,
                1,
            )
            GLES20.glUniformMatrix3fv(
                arrowDepthUvTransformUniform,
                1,
                false,
                depthUvTransform,
                0,
            )
            GLES20.glUniform2f(
                arrowDepthTexelSizeUniform,
                1.0f / depthWidth.toFloat(),
                1.0f / depthHeight.toFloat(),
            )
        }

        arrowVertices.position(0)
        GLES20.glEnableVertexAttribArray(arrowPositionAttribute)
        GLES20.glVertexAttribPointer(
            arrowPositionAttribute,
            3,
            GLES20.GL_FLOAT,
            false,
            0,
            arrowVertices,
        )

        for (runtime in guidanceTargets.values) {
            val anchor = runtime.anchor ?: continue

            if (anchor.trackingState != TrackingState.TRACKING) {
                continue
            }
            val spec = runtime.spec

            anchor.pose.toMatrix(modelMatrix, 0)
            Matrix.scaleM(
                modelMatrix,
                0,
                spec.scale,
                spec.scale,
                spec.scale,
            )

            Matrix.multiplyMM(
                viewModelMatrix,
                0,
                viewMatrix,
                0,
                modelMatrix,
                0,
            )
            Matrix.multiplyMM(
                mvpMatrix,
                0,
                projectionMatrix,
                0,
                viewModelMatrix,
                0,
            )

            GLES20.glUniformMatrix4fv(
                arrowMvpUniform,
                1,
                false,
                mvpMatrix,
                0,
            )
            GLES20.glUniformMatrix4fv(
                arrowModelViewUniform,
                1,
                false,
                viewModelMatrix,
                0,
            )
            GLES20.glUniform4f(
                arrowColorUniform,
                0.0f,
                0.82f,
                1.0f,
                spec.opacity,
            )

            GLES20.glDrawArrays(
                GLES20.GL_TRIANGLES,
                0,
                ARROW_VERTEX_COUNT,
            )
        }

        GLES20.glDisableVertexAttribArray(arrowPositionAttribute)

        if (useDepthOcclusion) {
            GLES20.glActiveTexture(GLES20.GL_TEXTURE1)
            GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, 0)
            GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
        }

        GLES20.glUseProgram(0)
        GLES20.glDisable(GLES20.GL_BLEND)
    }


    private fun haversineMeters(
        latitudeA: Double,
        longitudeA: Double,
        latitudeB: Double,
        longitudeB: Double,
    ): Double {
        val earthRadiusMeters = 6_371_000.0
        val lat1 = Math.toRadians(latitudeA)
        val lat2 = Math.toRadians(latitudeB)
        val deltaLat = Math.toRadians(latitudeB - latitudeA)
        val deltaLon = Math.toRadians(longitudeB - longitudeA)

        val sinLat = kotlin.math.sin(deltaLat / 2.0)
        val sinLon = kotlin.math.sin(deltaLon / 2.0)

        val a =
            sinLat * sinLat +
                kotlin.math.cos(lat1) *
                    kotlin.math.cos(lat2) *
                    sinLon *
                    sinLon

        val c =
            2.0 *
                kotlin.math.atan2(
                    kotlin.math.sqrt(a),
                    kotlin.math.sqrt(1.0 - a),
                )

        return earthRadiusMeters * c
    }

    private fun angularDifferenceDegrees(
        angleA: Double,
        angleB: Double,
    ): Double {
        var delta =
            kotlin.math.abs(
                normalizeDegrees(angleA) - normalizeDegrees(angleB),
            )

        if (delta > 180.0) {
            delta = 360.0 - delta
        }

        return delta
    }

    private fun normalizeDegrees(value: Double): Double {
        val normalized = value % 360.0
        return if (normalized < 0.0) normalized + 360.0 else normalized
    }

    private fun dispatchState(payload: Map<String, Any?>) {
        activity.runOnUiThread {
            if (!disposed) {
                channel.invokeMethod("onState", payload)
            }
        }
    }

    private fun dispatchError(code: String, message: String) {
        dispatchState(
            mapOf(
                "status" to "error",
                "errorCode" to code,
                "message" to message,
            ),
        )
    }

    companion object {
        private const val TAG = "SE_NAV_ARCORE_LIVE"
        // Native rendering remains continuous; only Flutter HUD / route-selection
        // state is sent at 2 Hz to avoid rebuilding over the AndroidView too often.
        private const val POSE_DISPATCH_INTERVAL_MS = 500L

        // C/N0 is used only as one signal in the conservative outdoor gate.
        private const val GNSS_STRONG_CN0_DB_HZ = 28.0
        private const val DEPTH_DIAGNOSTIC_SAMPLE_INTERVAL_MS = 500L
        private const val DEPTH_RECENT_SAMPLE_MAX_AGE_MS = 1_000L
        private const val DEPTH_OCCLUSION_MAX_STALE_MS = 250L
        private const val DEPTH_BYTES_PER_PIXEL = 2

        // Small route/GPS changes should not recreate the Earth anchor.
        private const val GUIDANCE_TARGET_MOVE_THRESHOLD_METERS = 2.5
        private const val GUIDANCE_BEARING_CHANGE_THRESHOLD_DEGREES = 8.0

        private const val MAX_WORLD_ARROWS = 3
        private const val MULTI_TARGET_MOVE_THRESHOLD_METERS = 0.75
        private const val MULTI_TARGET_BEARING_THRESHOLD_DEGREES = 3.0

        // Place the arrow just above resolved terrain to avoid z-fighting.
        private const val TERRAIN_ARROW_HEIGHT_METERS = 0.06
        private const val TERRAIN_RETRY_INTERNAL_MS = 5_000L
        private const val TERRAIN_RETRY_LONG_MS = 30_000L

        private const val ARROW_VERTEX_COUNT = 9

        private const val VERTEX_SHADER = """
            attribute vec4 a_Position;
            attribute vec2 a_TexCoord;
            varying vec2 v_TexCoord;

            void main() {
                gl_Position = a_Position;
                v_TexCoord = a_TexCoord;
            }
        """

        private const val FRAGMENT_SHADER = """
            #extension GL_OES_EGL_image_external : require
            precision mediump float;

            uniform samplerExternalOES u_Texture;
            varying vec2 v_TexCoord;

            void main() {
                gl_FragColor = texture2D(u_Texture, v_TexCoord);
            }
        """

        private const val ARROW_VERTEX_SHADER = """
            uniform mat4 u_Mvp;
            uniform mat4 u_ModelView;
            attribute vec3 a_Position;

            varying vec3 v_ViewPosition;
            varying vec3 v_ScreenSpacePosition;

            void main() {
                vec4 localPosition = vec4(a_Position, 1.0);
                vec4 clipPosition = u_Mvp * localPosition;

                gl_Position = clipPosition;
                v_ViewPosition = (u_ModelView * localPosition).xyz;
                v_ScreenSpacePosition =
                    clipPosition.xyz / clipPosition.w;
            }
        """

        private const val ARROW_FRAGMENT_SHADER = """
            precision mediump float;

            uniform vec4 u_Color;
            uniform sampler2D u_DepthTexture;
            uniform mat3 u_DepthUvTransform;
            uniform vec2 u_DepthTexelSize;
            uniform float u_UseDepthOcclusion;

            varying vec3 v_ViewPosition;
            varying vec3 v_ScreenSpacePosition;

            float DepthGetMillimeters(
                in sampler2D depthTexture,
                in vec2 depthUv
            ) {
                // GLES2 LUMINANCE_ALPHA stores the little-endian DEPTH16
                // low byte in .r and high byte in .a.
                vec4 packedDepth = texture2D(depthTexture, depthUv);
                return
                    packedDepth.r * 255.0 +
                    packedDepth.a * (256.0 * 255.0);
            }

            float DepthInverseLerp(
                in float value,
                in float minBound,
                in float maxBound
            ) {
                return clamp(
                    (value - minBound) / (maxBound - minBound),
                    0.0,
                    1.0
                );
            }

            float DepthGetVisibility(
                in sampler2D depthTexture,
                in vec2 depthUv,
                in float assetDepthMm
            ) {
                if (
                    depthUv.x < 0.0 ||
                    depthUv.x > 1.0 ||
                    depthUv.y < 0.0 ||
                    depthUv.y > 1.0
                ) {
                    return 1.0;
                }

                float depthMm =
                    DepthGetMillimeters(depthTexture, depthUv);

                const float kDepthTolerancePerMm = 0.015;

                float visibilityOcclusion = clamp(
                    0.5 * (depthMm - assetDepthMm) /
                        (kDepthTolerancePerMm * assetDepthMm) +
                        0.5,
                    0.0,
                    1.0
                );

                // Zero / very-near depth is commonly invalid.
                float visibilityDepthNear =
                    1.0 -
                    DepthInverseLerp(
                        depthMm,
                        150.0,
                        200.0
                    );

                // Very-far depth is noisier; avoid false occlusion.
                float visibilityDepthFar =
                    DepthInverseLerp(
                        depthMm,
                        7500.0,
                        8000.0
                    );

                return max(
                    visibilityOcclusion,
                    max(
                        visibilityDepthNear,
                        visibilityDepthFar
                    )
                );
            }

            float DepthGetStableVisibility(
                in vec2 depthUv,
                in float assetDepthMm
            ) {
                // Lightweight cross filter. The official sample uses a much
                // larger blur kernel; the arrow is small, so five samples
                // provide edge stability without undoing the performance pass.
                vec2 texel = u_DepthTexelSize;

                float center =
                    DepthGetVisibility(
                        u_DepthTexture,
                        depthUv,
                        assetDepthMm
                    ) * 4.0;

                float neighbors =
                    DepthGetVisibility(
                        u_DepthTexture,
                        depthUv + vec2(texel.x, 0.0),
                        assetDepthMm
                    ) +
                    DepthGetVisibility(
                        u_DepthTexture,
                        depthUv - vec2(texel.x, 0.0),
                        assetDepthMm
                    ) +
                    DepthGetVisibility(
                        u_DepthTexture,
                        depthUv + vec2(0.0, texel.y),
                        assetDepthMm
                    ) +
                    DepthGetVisibility(
                        u_DepthTexture,
                        depthUv - vec2(0.0, texel.y),
                        assetDepthMm
                    );

                return (center + neighbors) / 8.0;
            }

            void main() {
                vec4 color = u_Color;

                if (u_UseDepthOcclusion > 0.5) {
                    float assetDepthMm =
                        -v_ViewPosition.z * 1000.0;

                    if (assetDepthMm > 0.0) {
                        vec2 depthUv =
                            (
                                u_DepthUvTransform *
                                vec3(
                                    v_ScreenSpacePosition.xy,
                                    1.0
                                )
                            ).xy;

                        color.a *=
                            DepthGetStableVisibility(
                                depthUv,
                                assetDepthMm
                            );
                    }
                }

                if (color.a <= 0.01) {
                    discard;
                }

                gl_FragColor = color;
            }
        """
    }
}
