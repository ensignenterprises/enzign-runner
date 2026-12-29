package com.ensignenterprises.runner.core.analysis

import com.ensignenterprises.runner.core.recording.Activity
import kotlin.math.abs
import kotlin.math.max

/** Splits a run or hike into uphill, downhill and flat sections. */
internal class SectionFinder(activity: Activity) {
    // Hikes are longer and steeper, so they get fewer, bigger sections.

    /** Shorter pieces join a neighbor, so small bumps don't become sections. */
    private val shortest = if (activity == Activity.HIKE) 400.0 else 150.0

    /** A hill must rise or fall at least this many meters. */
    private val smallestHill = if (activity == Activity.HIKE) 15.0 else 4.0

    data class Piece(val terrain: Terrain, val start: Double, val end: Double, val climb: Double) {
        val length get() = end - start
        val grade get() = if (length > 0) climb / length else 0.0
    }

    fun pieces(elevation: Elevation): List<Piece> {
        var pieces = joined(
            elevation.grades.mapIndexed { index, grade ->
                Piece(
                    terrain(grade), elevation.positions[index], elevation.positions[index + 1],
                    elevation.heights[index + 1] - elevation.heights[index],
                )
            },
        )
        while (pieces.size > 1) {
            val index = pieces.indices.minBy { pieces[it].length }
            if (pieces[index].length >= shortest) break
            pieces = absorb(index, pieces)
        }
        val lowest = max(smallestHill, elevation.noise)
        return joined(pieces.map { it.copy(terrain = if (abs(it.climb) >= lowest) terrain(it.grade) else Terrain.FLAT) })
    }

    private fun terrain(grade: Double) = when {
        grade >= HILL_GRADE -> Terrain.UPHILL
        grade <= -HILL_GRADE -> Terrain.DOWNHILL
        else -> Terrain.FLAT
    }

    /** Gives a short piece to the neighbor with the most similar slope. */
    private fun absorb(index: Int, pieces: List<Piece>): List<Piece> {
        val keeper = listOfNotNull(pieces.getOrNull(index - 1), pieces.getOrNull(index + 1))
            .minBy { abs(it.grade - pieces[index].grade) }
        return joined(pieces.mapIndexed { at, piece -> if (at == index) piece.copy(terrain = keeper.terrain) else piece })
    }

    private fun joined(pieces: List<Piece>): List<Piece> = buildList {
        for (piece in pieces) {
            val last = lastOrNull()
            if (last?.terrain == piece.terrain) {
                this[lastIndex] = last.copy(end = piece.end, climb = last.climb + piece.climb)
            } else {
                add(piece)
            }
        }
    }

    private companion object {
        /** Slopes gentler than this are flat. */
        const val HILL_GRADE = 0.02
    }
}
