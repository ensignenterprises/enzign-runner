package com.ensignenterprises.runner.groups

import androidx.compose.runtime.getValue
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.navigation.NavBackStackEntry
import androidx.navigation.NavGraphBuilder
import androidx.navigation.NavHostController
import androidx.navigation.compose.composable
import com.ensignenterprises.runner.core.friends.SharedOuting
import com.ensignenterprises.runner.core.groups.GroupsModel
import com.ensignenterprises.runner.core.recording.Activity
import kotlinx.coroutines.flow.MutableStateFlow
import java.util.UUID

private fun NavBackStackEntry.id(name: String) = UUID.fromString(arguments?.getString(name))

/** Everything about groups. */
fun NavGraphBuilder.groupPages(pages: NavHostController, groups: GroupsModel, invite: MutableStateFlow<String?>) {
    val back: () -> Unit = { pages.popBackStack() }
    fun open(page: String) = pages.navigate(page) { launchSingleTop = true }
    composable("join") {
        val view by groups.view.collectAsStateWithLifecycle()
        JoinScreen(groups, view, invite, back) { id -> pages.navigate("group/$id/${Activity.RUN}") { popUpTo("home") } }
    }
    composable("group/{id}/{activity}") { entry ->
        val view by groups.view.collectAsStateWithLifecycle()
        val id = entry.id("id")
        GroupScreen(
            id, Activity.valueOf(entry.arguments?.getString("activity") ?: "RUN"), groups, view, back,
            onPeople = { open("people/$id") }, onShare = { open("share/$id") }, onOpen = { open("outing/$id/${it.by.id}/${it.id}") },
        )
    }
    composable("people/{id}") { entry ->
        val view by groups.view.collectAsStateWithLifecycle()
        PeopleScreen(entry.id("id"), groups, view, back) { pages.popBackStack("home", inclusive = false) }
    }
    composable("share/{id}") { entry ->
        val view by groups.view.collectAsStateWithLifecycle()
        ShareScreen(entry.id("id"), groups, view, back)
    }
    composable("outing/{id}/{person}/{outing}") { entry ->
        val view by groups.view.collectAsStateWithLifecycle()
        OutingScreen(entry.id("id"), SharedOuting.Key(entry.id("person"), entry.id("outing")), view, back)
    }
}
