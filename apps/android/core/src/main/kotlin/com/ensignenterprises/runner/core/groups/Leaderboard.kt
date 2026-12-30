package com.ensignenterprises.runner.core.groups

import com.ensignenterprises.runner.core.friends.SharedOuting
import com.ensignenterprises.runner.core.recording.Activity
import java.time.LocalDate
import java.util.Locale
import java.util.UUID

/** Who did the most in a month, a year or ever, worked out on the phone from what everybody sent. */
class Leaderboard(
    /** Outings of the owner must have the numbers that the others got, or everyone sees another ranking. */
    outings: List<SharedOuting>,
    /** Listed also when they did nothing. */
    members: List<UUID>,
    activity: Activity,
    kind: Kind,
    span: Span,
) {
    enum class Kind { DISTANCE, CLIMB }

    /** The beginning of the days in it. */
    @JvmInline
    value class Span private constructor(internal val start: String) {
        companion object {
            val ALL = Span("")

            fun month(day: LocalDate) = Span(String.format(Locale.ROOT, "%04d-%02d-", day.year, day.monthValue))

            fun year(day: LocalDate) = Span(String.format(Locale.ROOT, "%04d-", day.year))
        }
    }

    data class Place(
        val id: UUID,
        /** People with the same amount share a rank. */
        val rank: Int,
        /** Meters. */
        val amount: Double,
        /** From 0 to 1, of the first one's. */
        val share: Double,
    )

    val places: List<Place>

    init {
        val amounts = members.associateWithTo(mutableMapOf()) { 0.0 }
        for (outing in outings.distinctBy { it.key }) {
            val before = amounts[outing.by.id] ?: continue
            if (outing.activity != activity || !outing.day.startsWith(span.start)) continue
            amounts[outing.by.id] = before + ((if (kind == Kind.DISTANCE) outing.meters else outing.climb) ?: 0.0)
        }
        val most = amounts.values.maxOrNull() ?: 0.0
        places = amounts.entries.sortedWith(compareBy({ -it.value }, { it.key.toString() })).map { (id, amount) ->
            Place(id, 1 + amounts.values.count { it > amount }, amount, if (most > 0) amount / most else 0.0)
        }
    }

    fun rank(person: UUID) = places.firstOrNull { it.id == person }?.rank
}
