package com.ensignenterprises.runner.ui

import androidx.annotation.DrawableRes
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.PlainTooltip
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TooltipAnchorPosition
import androidx.compose.material3.TooltipBox
import androidx.compose.material3.TooltipDefaults
import androidx.compose.material3.rememberTooltipState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.ensignenterprises.runner.R
import com.ensignenterprises.runner.core.format.RunFormat
import kotlinx.coroutines.delay

@Composable
fun Glyph(@DrawableRes icon: Int, modifier: Modifier = Modifier, size: Dp = 24.dp, color: Color = Warm.ink) =
    Icon(painterResource(icon), contentDescription = null, modifier = modifier.size(size), tint = color)

/** An icon and a number. Screen readers hear what the icon means. */
@Composable
fun Figure(@DrawableRes icon: Int, label: String, value: String, modifier: Modifier = Modifier, style: TextStyle = Warm.figure) {
    Row(
        modifier.clearAndSetSemantics { contentDescription = "$label, $value" },
        horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        Glyph(icon, size = if (style.fontSize > 16.sp) 20.dp else 16.dp, color = Warm.muted)
        Text(value, style = style, maxLines = 1)
    }
}

/** Something to know before going on, in one short sentence. */
@Composable
fun NoteLine(@DrawableRes icon: Int, text: String) =
    Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, Arrangement.spacedBy(12.dp), Alignment.Top) {
        Glyph(icon, size = 20.dp, color = Warm.muted)
        Text(text, style = Warm.figure)
    }

/** The name of a button without words shows after a long press. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun Named(name: String, content: @Composable () -> Unit) = TooltipBox(
    positionProvider = TooltipDefaults.rememberTooltipPositionProvider(TooltipAnchorPosition.Above),
    tooltip = { PlainTooltip(containerColor = Warm.ink, contentColor = Warm.paper) { Text(name) } },
    state = rememberTooltipState(), content = content,
)

@Composable
fun RoundButton(@DrawableRes icon: Int, name: String, size: Dp = 48.dp, onClick: () -> Unit) = Named(name) {
    Box(
        Modifier.size(size).clip(CircleShape).background(Warm.paper).border(1.dp, Warm.lineStrong, CircleShape)
            .clickable(role = Role.Button, onClick = onClick).semantics { contentDescription = name },
        contentAlignment = Alignment.Center,
    ) { Glyph(icon) }
}

/** The one main action of a screen. */
@Composable
fun GoldButton(
    @DrawableRes icon: Int, name: String, modifier: Modifier = Modifier, shape: Shape = RoundedCornerShape(26.dp),
    isEnabled: Boolean = true, onClick: () -> Unit,
) = Named(name) {
    Box(
        modifier.clip(shape).background(if (isEnabled) Warm.gold else Warm.gold.copy(alpha = 0.35f))
            .clickable(enabled = isEnabled, role = Role.Button, onClick = onClick).semantics { contentDescription = name },
        contentAlignment = Alignment.Center,
    ) { Glyph(icon, color = Warm.onGold) }
}

/** Works only when held, so rain, sweat or a sleeve can't press it. */
@Composable
fun HoldButton(@DrawableRes icon: Int, name: String, size: Dp = 56.dp, onHeld: () -> Unit) {
    val progress = remember { Animatable(0f) }
    var isHeld by remember { mutableStateOf(false) }
    var showsHint by remember { mutableStateOf(false) }
    val act by rememberUpdatedState(onHeld)
    LaunchedEffect(isHeld) {
        if (!isHeld) return@LaunchedEffect progress.snapTo(0f)
        progress.animateTo(1f, tween(800, easing = LinearEasing))
        isHeld = false
        act()
    }
    LaunchedEffect(showsHint) {
        if (showsHint) delay(2000)
        showsHint = false
    }
    Box(contentAlignment = Alignment.Center) {
        Box(
            Modifier.size(size).clip(CircleShape).background(Warm.paper).border(1.dp, Warm.lineStrong, CircleShape)
                .drawWithContent {
                    drawContent()
                    drawArc(Warm.ink, -90f, 360 * progress.value, useCenter = false, style = Stroke(6.dp.toPx(), cap = StrokeCap.Round))
                }
                .pointerInput(Unit) {
                    detectTapGestures(onPress = {
                        isHeld = true
                        tryAwaitRelease()
                        // Letting go too early shows what was missing.
                        if (isHeld) showsHint = true
                        isHeld = false
                    })
                }
                .semantics {
                    contentDescription = name
                    role = Role.Button
                    onClick {
                        act()
                        true
                    }
                },
            contentAlignment = Alignment.Center,
        ) { if (showsHint) Text("Hold", style = Warm.figure) else Glyph(icon) }
    }
}

/** Throws a run away for good, so it always asks first. */
@Composable
fun DiscardButton(name: String = "Discard", size: Dp = 56.dp, onDiscard: () -> Unit) {
    var isAsking by remember { mutableStateOf(false) }
    RoundButton(R.drawable.ic_trash_2, name, size) { isAsking = true }
    if (!isAsking) return
    AlertDialog(
        onDismissRequest = { isAsking = false },
        title = { Text("$name this recording?", style = Warm.serif.copy(fontSize = 22.sp, lineHeight = 28.sp)) },
        confirmButton = {
            TextButton(onClick = {
                isAsking = false
                onDiscard()
            }) { Text(name) }
        },
        dismissButton = { TextButton(onClick = { isAsking = false }) { Text("Keep") } },
        containerColor = Warm.surface,
    )
}

class Choice(@param:DrawableRes val icon: Int?, val name: String)

/** Two or more choices, one of them on. */
@Composable
fun Choices(choices: List<Choice>, selected: Int, modifier: Modifier = Modifier, onSelect: (Int) -> Unit) {
    val shape = RoundedCornerShape(24.dp)
    Row(modifier.fillMaxWidth().clip(shape).border(BorderStroke(1.dp, Warm.lineStrong), shape).selectableGroup()) {
        choices.forEachIndexed { index, choice ->
            val isOn = index == selected
            Row(
                Modifier.weight(1f).background(if (isOn) Warm.line else Color.Transparent)
                    .selectable(isOn, role = Role.RadioButton) { onSelect(index) }.heightIn(min = 48.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                choice.icon?.let { Glyph(it, size = 18.dp, color = if (isOn) Warm.ink else Warm.muted) }
                Text(choice.name, color = if (isOn) Warm.ink else Warm.muted, maxLines = 1)
            }
        }
    }
}

/** The big number of a screen. It shrinks before it would wrap. */
@Composable
fun BigDistance(meters: Double, format: RunFormat, size: Int, modifier: Modifier = Modifier, color: Color = Warm.ink) {
    Row(modifier.clearAndSetSemantics { contentDescription = format.spokenDistance(meters) }) {
        BasicText(
            format.distanceNumber(meters), Modifier.weight(1f, fill = false).alignByBaseline(), style = Warm.serif.copy(color = color),
            maxLines = 1, autoSize = TextAutoSize.StepBased(24.sp, size.sp, 2.sp),
        )
        Text(
            " ${format.units.symbol}", Modifier.alignByBaseline(), Warm.muted, style = Warm.serif, fontSize = 22.sp,
        )
    }
}

/** Something is wrong or missing, and what to do about it. */
@Composable
fun Problem(@DrawableRes icon: Int, text: String, modifier: Modifier = Modifier, action: String? = null, onAction: () -> Unit = {}) {
    Column(
        modifier.fillMaxSize(), Arrangement.spacedBy(16.dp, Alignment.CenterVertically), Alignment.CenterHorizontally,
    ) {
        Glyph(icon, size = 48.dp, color = Warm.muted)
        Text(text, color = Warm.muted)
        if (action != null) {
            TextButton(onAction, border = BorderStroke(1.dp, Warm.lineStrong)) { Text(action) }
        }
    }
}

/** A map with controls below it, or beside it on a wide screen. */
@Composable
fun MapAnd(map: @Composable () -> Unit, controls: @Composable (Modifier) -> Unit) = BoxWithConstraints(Modifier.fillMaxSize()) {
    if (maxWidth > maxHeight) {
        Row {
            Box(Modifier.weight(1f).fillMaxHeight()) { map() }
            controls(Modifier.weight(1f).fillMaxHeight().safeDrawingPadding().verticalScroll(rememberScrollState()))
        }
    } else {
        Column {
            Box(Modifier.weight(1f).fillMaxWidth()) { map() }
            controls(Modifier.fillMaxWidth())
        }
    }
}

/** Four numbers in a row under each other. */
@Composable
fun RowScope.Cell(text: String, color: Color = Warm.ink) =
    Text(text, Modifier.weight(1f), color, style = Warm.figure, maxLines = 1, textAlign = TextAlign.End)
