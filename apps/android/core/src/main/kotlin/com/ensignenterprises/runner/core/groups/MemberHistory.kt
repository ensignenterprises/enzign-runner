package com.ensignenterprises.runner.core.groups

import com.ensignenterprises.runner.core.friends.ShareChoice
import com.ensignenterprises.runner.core.friends.SharedOuting
import com.ensignenterprises.runner.core.recording.Activity
import java.util.UUID

/** All days shared in this group, independent of the leaderboard period. */
class MemberHistory(group: GroupState, member: UUID, activity: Activity, mine: Collection<SharedOuting>) {
    val outings = group.outingsBy(member, mine).filter { it.activity == activity }.distinctBy { it.key }.sortedByDescending { it.day }
    val days = outings.map { it.day }.toSet().size
    val seconds = outings.sumOf { it.seconds }
    private val lengths = outings.mapNotNull { it.meters }
    private val gains = outings.mapNotNull { it.climb }

    // Never present a partial sum as a total.
    val distance = lengths.total()
    val longest = lengths.maxOrNull()
    val climb = gains.total()
    val biggestClimb = gains.maxOrNull()

    private fun List<Double>.total() = if (isNotEmpty() && size == outings.size) sum() else null
}

fun GroupState.outingsBy(person: UUID, mine: Collection<SharedOuting>): List<SharedOuting> {
    if (!isIn || member(person) == null) return emptyList()
    if (person != me) return outings.filter { it.by.id == person }
    // Recipients can have different permissions. Only numbers are common to everyone who got it.
    return shared(mine).filter { it.by.id == person }.map { it.showing(ShareChoice()) }
}
