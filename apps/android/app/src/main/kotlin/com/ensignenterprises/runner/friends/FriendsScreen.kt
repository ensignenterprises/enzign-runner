package com.ensignenterprises.runner.friends

import android.content.Context
import android.net.Uri
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.dp
import com.ensignenterprises.runner.R
import com.ensignenterprises.runner.core.friends.SharedOuting
import com.ensignenterprises.runner.core.groups.GroupsModel
import com.ensignenterprises.runner.core.groups.GroupsView
import com.ensignenterprises.runner.core.map.Place
import com.ensignenterprises.runner.groups.OutingRow
import com.ensignenterprises.runner.groups.PageBar
import com.ensignenterprises.runner.groups.Title
import com.ensignenterprises.runner.ui.Problem
import com.ensignenterprises.runner.ui.Warm
import com.ensignenterprises.runner.ui.currentFormat
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.IOException
import kotlin.math.PI
import kotlin.math.cos

/** Everything friends sent as a file, newest first. */
@Composable
fun FriendsScreen(view: GroupsView, onBack: () -> Unit, onOpen: (SharedOuting) -> Unit) {
    val format = remember { currentFormat() }
    Column(Modifier.fillMaxSize().safeDrawingPadding()) {
        PageBar(onBack)
        if (view.isLoaded && view.friends.isEmpty()) return Problem(R.drawable.ic_users, "Nothing yet")
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(20.dp, 8.dp, 20.dp, 24.dp)) {
            item { Title("Friends") }
            items(view.friends, key = { "${it.key}" }) { outing -> OutingRow(outing, format) { onOpen(outing) } }
        }
    }
}

val GroupsModel.FileProblem.text
    get() = when (this) {
        GroupsModel.FileProblem.UNREADABLE -> "This isn't a run or hike, or the app is too old for it"
        GroupsModel.FileProblem.OWN -> "This one is yours"
        GroupsModel.FileProblem.STORAGE -> "Can't save on this phone"
    }

/** What is in a file that someone opened with this app. Null when it can't be read, or is far too large. */
suspend fun Context.readShared(file: Uri): String? = withContext(Dispatchers.IO) {
    try {
        val bytes = contentResolver.openInputStream(file)?.use { stream ->
            // Not all of a film that someone opened by mistake.
            val most = SharedOuting.LARGEST + 1
            val bytes = ByteArray(most)
            var size = 0
            while (size < most) {
                val read = stream.read(bytes, size, most - size)
                if (read < 0) break
                size += read
            }
            bytes.copyOf(size)
        }
        bytes?.takeIf { it.size <= SharedOuting.LARGEST }?.decodeToString()
    } catch (_: IOException) {
        null
    } catch (_: RuntimeException) {
        // The other app's fault, such as a link that isn't good or allowed anymore.
        null
    }
}

/** The shape of a route without a map, so nobody else sees where it is. */
@Composable
fun Outline(lines: List<List<Place>>, modifier: Modifier = Modifier) = Canvas(modifier.clearAndSetSemantics {}) {
    val all = lines.flatten()
    if (all.size < 2) return@Canvas
    val west = all.minOf { it.longitude }
    val north = all.maxOf { it.latitude }
    // A degree of longitude is shorter away from the equator.
    val squeeze = cos(north * PI / 180)
    val width = (all.maxOf { it.longitude } - west) * squeeze
    val height = north - all.minOf { it.latitude }
    val edge = 3.dp.toPx()
    val scale = minOf((size.width - 2 * edge) / width, (size.height - 2 * edge) / height)
    if (!scale.isFinite()) return@Canvas
    fun at(place: Place) = Offset(
        (size.width / 2 + ((place.longitude - west) * squeeze - width / 2) * scale).toFloat(),
        (size.height / 2 + (north - place.latitude - height / 2) * scale).toFloat(),
    )
    for (line in lines) {
        val path = Path()
        line.forEachIndexed { index, place -> at(place).let { if (index == 0) path.moveTo(it.x, it.y) else path.lineTo(it.x, it.y) } }
        drawPath(path, Warm.ink, style = Stroke(2.5.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
    }
}
