package com.ensignenterprises.runner.core.analysis

import com.ensignenterprises.runner.core.recording.Activity
import com.ensignenterprises.runner.core.recording.RunRecording

/**
 * Everything the app shows about one run or hike. [bodyMass], in kilograms, is
 * used only to estimate calories when the recording has none.
 */
class RunAnalysis(recording: RunRecording, bodyMass: Double? = null) {
    enum class EnergySource {
        RECORDED,

        /** Worked out from distance, grade and body weight. */
        ESTIMATED,
    }

    internal val tracks = Tracks(recording, bodyMass)
    val activity: Activity = recording.activity
    val isIndoor: Boolean = recording.isIndoor
    val total: Stretch = tracks.stretch(0.0, tracks.distance.last)

    /** In running order. Empty when the run has no elevation, such as a treadmill run. */
    val sections: List<Section> = tracks.elevation?.let { elevation ->
        SectionFinder(activity).pieces(elevation).map { Section(it.terrain, tracks.stretch(it.start, it.end)) }
    }.orEmpty()

    /** All uphill, downhill and flat running added up, in that order. */
    val terrain: List<TerrainTotal> = Terrain.entries.mapNotNull { kind ->
        TerrainTotal.of(kind, sections.filter { it.terrain == kind }.map { it.stretch })
    }

    /** Empty when only the total distance is known. */
    val points: List<ChartPoint> = tracks.distance.last.let { length ->
        if (length > 0 && tracks.canPlaceDistance) {
            (steps(0.0, length, Elevation.STEP) + length).map { tracks.chartPoint(it) }.toList()
        } else {
            emptyList()
        }
    }

    /** Null when there are no calories to show. */
    val energySource: EnergySource? = tracks.energySource

    /** Null when nothing measured the distance, such as some treadmill runs. */
    val knownDistance: Double? get() = total.distance.takeIf { it > 0 }

    /** Meters above the sea at the highest point. Null when the height isn't known. */
    val highest: Double? get() = tracks.elevation?.highest

    /**
     * Even splits, such as every mile. A last piece under 1% of a split is
     * counted with the one before it. Empty when only the total distance is known.
     */
    fun splits(length: Double): List<Split> = buildList {
        if (!(length > 0) || total.distance <= 0 || !tracks.canPlaceDistance) return@buildList
        var start = 0.0
        while (start < total.end) {
            var end = start + length
            val isFull = end <= total.end + 0.01
            if (total.end - end < length * 0.01) end = total.end
            add(Split(size + 1, isFull, tracks.stretch(start, end)))
            start = end
        }
    }
}

enum class Terrain { UPHILL, DOWNHILL, FLAT }

/** The numbers for one continuous part of a run. */
data class Stretch(
    /** Meters from the start of the run. */
    val start: Double,
    val end: Double,
    /** Seconds, pauses left out. */
    val time: Double,
    /** For hikes this also leaves out rests. For runs it equals [time]. */
    val movingTime: Double,
    val averageHeartRate: Double?,
    val maxHeartRate: Double?,
    /** Kilocalories. */
    val energy: Double?,
    /** Meters climbed and descended. */
    val gain: Double?,
    val loss: Double?,
    /** Average slope: 0.05 is 5% uphill. */
    val grade: Double?,
    /** The flat distance that takes the same effort, in meters. */
    val flatDistance: Double?,
) {
    val distance get() = end - start

    /** Meters per second while moving. */
    val speed get() = if (movingTime > 0) distance / movingTime else 0.0

    /** The speed on flat ground that takes the same effort. An estimate. */
    val flatSpeed get() = if (flatDistance != null && movingTime > 0) flatDistance / movingTime else null
}

data class Section(val terrain: Terrain, val stretch: Stretch)

data class Split(
    /** 1 for the first mile or kilometer. */
    val number: Int,
    /** False for a shorter last split. */
    val isFull: Boolean,
    val stretch: Stretch,
)

data class TerrainTotal(
    val terrain: Terrain,
    val distance: Double,
    val time: Double,
    val movingTime: Double,
    val averageHeartRate: Double?,
    val energy: Double?,
) {
    val speed get() = if (movingTime > 0) distance / movingTime else 0.0

    internal companion object {
        fun of(terrain: Terrain, stretches: List<Stretch>): TerrainTotal? {
            if (stretches.isEmpty()) return null
            val time = stretches.sumOf { it.time }
            val energies = stretches.mapNotNull { it.energy }
            // Longer sections count for more.
            val timed = stretches.filter { it.averageHeartRate != null && it.time > 0 }
            val seconds = timed.sumOf { it.time }
            return TerrainTotal(
                terrain = terrain,
                distance = stretches.sumOf { it.distance },
                time = time,
                movingTime = stretches.sumOf { it.movingTime },
                averageHeartRate = if (seconds > 0 && seconds >= time / 2) {
                    timed.sumOf { (it.averageHeartRate ?: 0.0) * it.time } / seconds
                } else {
                    null
                },
                energy = if (energies.size < stretches.size) null else energies.sum(),
            )
        }
    }
}

/** One position on the charts. */
data class ChartPoint(
    val distance: Double,
    val time: Double,
    val speed: Double,
    val altitude: Double?,
    val grade: Double?,
    val heartRate: Double?,
    /** Kilocalories per minute. */
    val energyRate: Double?,
)
