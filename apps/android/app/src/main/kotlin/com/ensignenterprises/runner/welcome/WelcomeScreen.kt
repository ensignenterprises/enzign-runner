package com.ensignenterprises.runner.welcome

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.ensignenterprises.runner.R
import com.ensignenterprises.runner.groups.Title
import com.ensignenterprises.runner.ui.Glyph
import com.ensignenterprises.runner.ui.NoteLine
import com.ensignenterprises.runner.ui.Warm

/** Shows once before anything else, and again when the terms change. */
@Composable
fun WelcomeScreen(onAgree: () -> Unit) = Column(Modifier.fillMaxSize().safeDrawingPadding(), horizontalAlignment = Alignment.CenterHorizontally) {
    Column(
        Modifier.weight(1f).widthIn(max = 640.dp).fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 40.dp),
        Arrangement.spacedBy(16.dp),
    ) {
        Title("Before you start", Modifier.padding(bottom = 8.dp))
        NoteLine(R.drawable.ic_mountain, "Running and hiking carry risk")
        NoteLine(R.drawable.ic_triangle_alert, "The app can be wrong, so don't rely on it alone")
        NoteLine(R.drawable.ic_smartphone, "It can't call for help")
        NoteLine(R.drawable.ic_users, "Under 18? A parent has to agree for you")
        NoteLine(R.drawable.ic_scale, "To go on, agree to the terms")
        Column {
            PageLink("Terms", Legal.TERMS, Modifier.fillMaxWidth())
            PageLink("Privacy policy", Legal.PRIVACY, Modifier.fillMaxWidth())
        }
    }
    Box(
        Modifier.padding(12.dp).clip(CircleShape).background(Warm.gold).clickable(role = Role.Button, onClick = onAgree)
            .heightIn(min = 52.dp).padding(horizontal = 32.dp),
        Alignment.Center,
    ) { Text("I agree", color = Warm.onGold, fontWeight = FontWeight.Medium) }
}

/** Both pages, small, for the first screen. */
@Composable
fun PageLinks() = FlowRow(Modifier.fillMaxWidth().padding(horizontal = 12.dp), Arrangement.spacedBy(24.dp)) {
    PageLink("Privacy policy", Legal.PRIVACY)
    PageLink("Terms", Legal.TERMS)
}

/** Opens a page in the browser. */
@Composable
private fun PageLink(name: String, address: String, modifier: Modifier = Modifier) {
    val links = LocalUriHandler.current
    Row(
        modifier.clickable(role = Role.Button) {
            try {
                links.openUri(address)
            } catch (_: IllegalArgumentException) {
                // A phone without a browser.
            }
        }.heightIn(min = 48.dp),
        Arrangement.spacedBy(8.dp), Alignment.CenterVertically,
    ) {
        Text(name, color = Warm.muted, style = Warm.figure)
        Glyph(R.drawable.ic_external_link, size = 16.dp, color = Warm.muted)
    }
}
