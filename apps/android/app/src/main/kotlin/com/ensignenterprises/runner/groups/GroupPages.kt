package com.ensignenterprises.runner.groups

import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberCoroutineScope
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.navigation.NavBackStackEntry
import androidx.navigation.NavGraphBuilder
import androidx.navigation.NavHostController
import androidx.navigation.compose.composable
import com.ensignenterprises.runner.core.friends.SharedOuting
import com.ensignenterprises.runner.core.groups.GroupsModel
import com.ensignenterprises.runner.core.groups.outingsBy
import com.ensignenterprises.runner.core.recording.Activity
import com.ensignenterprises.runner.friends.FriendsScreen
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import java.util.UUID

private fun NavBackStackEntry.id(name: String) = UUID.fromString(arguments?.getString(name))

/** Everything about groups. */
fun NavGraphBuilder.groupPages(pages: NavHostController, groups: GroupsModel, invite: MutableStateFlow<String?>) {
    val back: () -> Unit = { pages.popBackStack() }
    fun open(page: String) = pages.navigate(page) { launchSingleTop = true }
    composable("join") {
        val view by groups.view.collectAsStateWithLifecycle()
        JoinScreen(groups, view, invite, back)
    }
    composable("group/{id}/{activity}") { entry ->
        val view by groups.view.collectAsStateWithLifecycle()
        val id = entry.id("id")
        GroupScreen(
            id, Activity.valueOf(entry.arguments?.getString("activity") ?: "RUN"), groups, view, back,
            onMember = { person, activity -> open("member/$id/$person/$activity") },
            onPeople = { open("people/$id") }, onShare = { open("share/$id") }, onOpen = { open("outing/$id/${it.by.id}/${it.id}") },
        )
    }
    composable("member/{id}/{person}/{activity}") { entry ->
        val view by groups.view.collectAsStateWithLifecycle()
        val id = entry.id("id")
        MemberScreen(id, entry.id("person"), Activity.valueOf(entry.arguments?.getString("activity") ?: "RUN"), view, back) {
            open("outing/$id/${it.by.id}/${it.id}")
        }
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
        val key = SharedOuting.Key(entry.id("person"), entry.id("outing"))
        // The same one can have come from another group with more or less in it.
        OutingScreen(view.group(entry.id("id"))?.outingsBy(entry.id("person"), view.sent)?.firstOrNull { it.key == key }, view.isLoaded, back)
    }
    composable("friends") {
        val view by groups.view.collectAsStateWithLifecycle()
        FriendsScreen(view, back) { open("friend/${it.by.id}/${it.id}") }
    }
    composable("friend/{person}/{outing}") { entry ->
        val view by groups.view.collectAsStateWithLifecycle()
        val key = SharedOuting.Key(entry.id("person"), entry.id("outing"))
        val scope = rememberCoroutineScope()
        OutingScreen(view.friends.firstOrNull { it.key == key }, view.isLoaded, back) {
            scope.launch {
                groups.removeFriends(key)
                back()
            }
        }
    }
}
