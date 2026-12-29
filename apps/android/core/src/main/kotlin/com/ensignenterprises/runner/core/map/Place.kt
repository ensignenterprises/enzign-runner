package com.ensignenterprises.runner.core.map

/** A real position on a run, for the owner's own map. Never put it in anything shared. */
data class Place(
    val latitude: Double,
    val longitude: Double,
    /** Meters from the start of the run. */
    val distance: Double,
    /** Running seconds, pauses left out. */
    val time: Double,
)
