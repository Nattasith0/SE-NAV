package com.senav.se_nav_ar

import android.content.Context
import android.graphics.Color
import android.text.Html
import android.text.method.LinkMovementMethod
import android.view.View
import android.widget.ScrollView
import android.widget.TextView
import com.google.android.gms.maps.model.LatLng
import com.google.android.libraries.places.api.Places
import com.google.android.libraries.places.api.model.AutocompleteSessionToken
import com.google.android.libraries.places.api.model.CircularBounds
import com.google.android.libraries.places.api.model.Place
import com.google.android.libraries.places.api.net.FetchPlaceRequest
import com.google.android.libraries.places.api.net.FindAutocompletePredictionsRequest
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

/** Screen-owned Places sessions with an independent MethodChannel. */
class CampusPlacesBridge(context: Context, messenger: BinaryMessenger) {
    private val appContext = context.applicationContext
    private val channel = MethodChannel(messenger, "se_nav_ar/places")
    private var sessionId: String? = null
    private var token: AutocompleteSessionToken? = null
    private val pending = mutableSetOf<MethodChannel.Result>()

    init {
        channel.setMethodCallHandler { call, result ->
            try {
                handle(call, result)
            } catch (_: Exception) {
                pending.remove(result)
                result.error("PLACES_FAILED", "Places request could not be completed.", null)
            }
        }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("sessionId")
        if (call.method == "endSession") {
            if (id == sessionId) { sessionId = null; token = null }
            result.success(null)
            return
        }
        if (call.method != "searchAutocomplete" && call.method != "fetchPlace") {
            result.notImplemented()
            return
        }
        val query = call.argument<String>("query")?.trim().orEmpty()
        if (call.method == "searchAutocomplete" && query.codePointCount(0, query.length) < 3) {
            result.success(emptyList<Any>())
            return
        }
        if (id.isNullOrBlank()) {
            result.error("INVALID_SESSION", "A search session is required.", null)
            return
        }
        if (!Places.isInitialized()) {
            result.error("PLACES_UNAVAILABLE", "Places is not initialized.", null)
            return
        }
        val client = Places.createClient(appContext)
        if (call.method == "searchAutocomplete") {
            if (id != sessionId || token == null) {
                sessionId = id
                token = AutocompleteSessionToken.newInstance()
            }
            val builder = FindAutocompletePredictionsRequest.builder()
                .setQuery(query)
                .setSessionToken(token)
                .setRegionCode("TH")
            val lat = call.argument<Number>("latitude")?.toDouble()
            val lng = call.argument<Number>("longitude")?.toDouble()
            if (lat != null && lng != null && lat.isFinite() && lng.isFinite() &&
                lat in -90.0..90.0 && lng in -180.0..180.0) {
                builder.setLocationBias(CircularBounds.newInstance(LatLng(lat, lng), 5000.0))
            }
            pending.add(result)
            client.findAutocompletePredictions(builder.build())
                .addOnSuccessListener { response ->
                    if (pending.remove(result)) {
                        result.success(response.autocompletePredictions.map {
                            mapOf(
                                "placeId" to it.placeId,
                                "primaryText" to it.getPrimaryText(null).toString(),
                                "secondaryText" to it.getSecondaryText(null).toString(),
                                "fullText" to it.getFullText(null).toString(),
                            )
                        })
                    }
                }
                .addOnFailureListener { fail(result) }
        } else {
            val placeId = call.argument<String>("placeId")?.trim()
            if (placeId.isNullOrBlank()) {
                result.error("INVALID_PLACE", "A place ID is required.", null)
                return
            }
            val activeToken = token
            if (sessionId != id || activeToken == null) {
                result.error("INVALID_SESSION", "Search again before selecting a place.", null)
                return
            }
            val request = FetchPlaceRequest.builder(placeId, listOf(
                Place.Field.ID, Place.Field.DISPLAY_NAME,
                Place.Field.FORMATTED_ADDRESS, Place.Field.LOCATION,
            )).setSessionToken(activeToken).build()
            pending.add(result)
            client.fetchPlace(request)
                .addOnSuccessListener { response ->
                    // A completed Details request ends this token even if LOCATION is absent.
                    if (sessionId == id && token === activeToken) { sessionId = null; token = null }
                    if (pending.remove(result)) {
                        val place = response.place
                        val location = place.location
                        if (location == null) {
                            result.error("PLACE_NO_LOCATION", "Place has no location.", null)
                        } else {
                            result.success(mapOf(
                                "placeId" to (place.id ?: placeId),
                                "name" to place.displayName.orEmpty(),
                                "formattedAddress" to place.formattedAddress.orEmpty(),
                                "latitude" to location.latitude,
                                "longitude" to location.longitude,
                                "attributions" to (place.attributions ?: emptyList<String>()),
                            ))
                        }
                    }
                }
                .addOnFailureListener { fail(result) }
        }
    }

    private fun fail(result: MethodChannel.Result) {
        if (pending.remove(result)) {
            // Do not forward SDK exception messages, keys, or configuration.
            result.error("PLACES_FAILED", "Places request failed. Please retry.", null)
        }
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        sessionId = null
        token = null
        val outstanding = pending.toList()
        pending.clear()
        outstanding.forEach { it.error("PLACES_UNAVAILABLE", "Places bridge closed.", null) }
    }
}

/** Preserve returned attribution HTML and clickable links without a new Flutter dependency. */
class PlacesAttributionViewFactory : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        val html = (args as? Map<*, *>)?.get("html") as? String ?: ""
        val text = TextView(context).apply {
            this.text = Html.fromHtml(html, Html.FROM_HTML_MODE_LEGACY)
            setTextColor(Color.WHITE)
            setLinkTextColor(Color.CYAN)
            textSize = 12f
            movementMethod = LinkMovementMethod.getInstance()
        }
        val scroll = ScrollView(context).apply { addView(text) }
        return object : PlatformView {
            override fun getView(): View = scroll
            override fun dispose() { scroll.removeAllViews() }
        }
    }
}
