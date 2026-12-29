package com.ensignenterprises.runner.ui

import android.graphics.Color
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.ensignenterprises.runner.core.map.Place
import org.maplibre.android.MapLibre
import org.maplibre.android.camera.CameraUpdateFactory
import org.maplibre.android.geometry.LatLng
import org.maplibre.android.geometry.LatLngBounds
import org.maplibre.android.maps.MapLibreMap
import org.maplibre.android.maps.MapLibreMapOptions
import org.maplibre.android.maps.MapView
import org.maplibre.android.maps.Style
import org.maplibre.android.style.layers.CircleLayer
import org.maplibre.android.style.layers.LineLayer
import org.maplibre.android.style.layers.Property
import org.maplibre.android.style.layers.PropertyFactory.circleColor
import org.maplibre.android.style.layers.PropertyFactory.circleRadius
import org.maplibre.android.style.layers.PropertyFactory.circleStrokeColor
import org.maplibre.android.style.layers.PropertyFactory.circleStrokeWidth
import org.maplibre.android.style.layers.PropertyFactory.lineCap
import org.maplibre.android.style.layers.PropertyFactory.lineColor
import org.maplibre.android.style.layers.PropertyFactory.lineJoin
import org.maplibre.android.style.layers.PropertyFactory.lineWidth
import org.maplibre.android.style.sources.GeoJsonSource
import org.maplibre.geojson.FeatureCollection
import org.maplibre.geojson.Feature
import org.maplibre.geojson.LineString
import org.maplibre.geojson.MultiLineString
import org.maplibre.geojson.Point

/**
 * The map under a run, from OpenFreeMap. Loading it shows OpenFreeMap which
 * area is on screen, but never the route: the line is drawn on the phone.
 * So use it only on a screen that is about a map, and never in a list.
 */
@Composable
fun RunMap(
    /** Pieces of the way. Only the last one may still grow. */
    lines: List<List<Place>>,
    modifier: Modifier = Modifier,
    /** Drawn bright, with the rest dimmed. */
    highlight: List<List<Place>> = emptyList(),
    /** Where the runner is, as latitude and longitude. */
    me: Pair<Double, Double>? = null,
    /** Keeps the runner in the middle. Otherwise the map shows all the lines. */
    isFollowing: Boolean = false,
    onMove: () -> Unit = {},
) {
    val context = LocalContext.current
    val moved by rememberUpdatedState(onMove)
    var map by remember { mutableStateOf<MapLibreMap?>(null) }
    var style by remember { mutableStateOf<Style?>(null) }
    val view = remember {
        MapLibre.getInstance(context)
        val options = MapLibreMapOptions.createFromAttributes(context)
            // The credit is written below, and the compass has nothing to say on a map that can't turn.
            .attributionEnabled(false).logoEnabled(false).compassEnabled(false)
            .rotateGesturesEnabled(false).tiltGesturesEnabled(false)
            .foregroundLoadColor(Color.rgb(0x1A, 0x1A, 0x1B))
            // A normal map surface shows through the screens that slide over it.
            .textureMode(true)
        MapView(context, options).apply {
            onCreate(null)
            getMapAsync { ready ->
                ready.addOnCameraMoveStartedListener { reason ->
                    if (reason == MapLibreMap.OnCameraMoveStartedListener.REASON_API_GESTURE) moved()
                }
                ready.setStyle(Style.Builder().fromJson(context.assets.open("run-map.json").bufferedReader().readText())) {
                    it.addRun()
                    style = it
                }
                map = ready
            }
        }
    }
    MapLifecycle(view)

    LaunchedEffect(style, lines.size) { style?.set("done", lines.dropLast(1)) }
    LaunchedEffect(style, lines.lastOrNull()) { style?.set("end", lines.takeLast(1)) }
    LaunchedEffect(style, highlight) {
        val style = style ?: return@LaunchedEffect
        style.set("highlight", highlight)
        val color = lineColor(if (highlight.isEmpty()) INK else DIM)
        for (id in listOf("done", "end")) style.getLayer(id)?.setProperties(color)
    }
    LaunchedEffect(style, me) {
        val point = me?.let { Feature.fromGeometry(Point.fromLngLat(it.second, it.first)) }
        style?.getSourceAs<GeoJsonSource>("me")?.setGeoJson(FeatureCollection.fromFeatures(listOfNotNull(point)))
    }
    LaunchedEffect(map, me, isFollowing) {
        val map = map ?: return@LaunchedEffect
        if (!isFollowing || me == null) return@LaunchedEffect
        val place = LatLng(me.first, me.second)
        // Jumps the first time, then glides from second to second.
        if (map.cameraPosition.zoom < 12) {
            map.moveCamera(CameraUpdateFactory.newLatLngZoom(place, 15.5))
        } else {
            map.easeCamera(CameraUpdateFactory.newLatLng(place), 900, false)
        }
    }
    val margin = with(LocalDensity.current) { 48.dp.roundToPx() }
    if (!isFollowing && me == null) {
        LaunchedEffect(map, lines) {
            val places = lines.flatten().map { LatLng(it.latitude, it.longitude) }
            if (places.size < 2) return@LaunchedEffect
            val bounds = LatLngBounds.Builder().includes(places).build()
            view.post { map?.moveCamera(CameraUpdateFactory.newLatLngBounds(bounds, margin, margin * 2, margin, margin)) }
        }
    }

    Box(modifier) {
        AndroidView({ view }, Modifier.fillMaxSize().clearAndSetSemantics {})
        Credit(Modifier.align(Alignment.BottomEnd).padding(8.dp))
    }
}

/** OpenStreetMap's license and the tiles' both ask for this. */
@Composable
private fun Credit(modifier: Modifier) {
    val links = LocalUriHandler.current
    Text(
        "OpenFreeMap © OpenMapTiles © OpenStreetMap",
        modifier.background(Warm.paper.copy(alpha = 0.8f), RoundedCornerShape(6.dp))
            .clickable { links.openUri("https://www.openstreetmap.org/copyright") }.padding(horizontal = 6.dp, vertical = 2.dp),
        Warm.muted, fontSize = 11.sp, lineHeight = 16.sp,
    )
}

@Composable
private fun MapLifecycle(view: MapView) {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    DisposableEffect(lifecycle, view) {
        // A new observer first gets the events up to now.
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_START -> view.onStart()
                Lifecycle.Event.ON_RESUME -> view.onResume()
                Lifecycle.Event.ON_PAUSE -> view.onPause()
                Lifecycle.Event.ON_STOP -> view.onStop()
                else -> Unit
            }
        }
        lifecycle.addObserver(observer)
        onDispose {
            lifecycle.removeObserver(observer)
            // The screen can be left while the app stays open.
            if (lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) view.onPause()
            if (lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) view.onStop()
            view.onDestroy()
        }
    }
}

private val INK = Color.rgb(0xF1, 0xEB, 0xE1)
private val DIM = Color.rgb(0x6E, 0x65, 0x57)
private val PAPER = Color.rgb(0x12, 0x10, 0x0D)

private fun Style.addRun() {
    for (id in listOf("done", "end", "highlight", "me")) addSource(GeoJsonSource(id))
    fun line(id: String, source: String, color: Int, width: Float) = addLayer(
        LineLayer(id, source).withProperties(
            lineColor(color), lineWidth(width), lineCap(Property.LINE_CAP_ROUND), lineJoin(Property.LINE_JOIN_ROUND),
        ),
    )
    // A dark edge keeps the line apart from bright roads.
    line("done-edge", "done", PAPER, 9f)
    line("end-edge", "end", PAPER, 9f)
    line("done", "done", INK, 5f)
    line("end", "end", INK, 5f)
    line("highlight", "highlight", INK, 7f)
    addLayer(
        CircleLayer("me", "me").withProperties(circleColor(INK), circleRadius(7f), circleStrokeColor(PAPER), circleStrokeWidth(3f)),
    )
}

private fun Style.set(id: String, lines: List<List<Place>>) {
    val shapes = lines.filter { it.size > 1 }.map { line -> LineString.fromLngLats(line.map { Point.fromLngLat(it.longitude, it.latitude) }) }
    getSourceAs<GeoJsonSource>(id)?.setGeoJson(Feature.fromGeometry(MultiLineString.fromLineStrings(shapes)))
}
