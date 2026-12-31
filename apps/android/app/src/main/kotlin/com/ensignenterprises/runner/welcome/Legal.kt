package com.ensignenterprises.runner.welcome

/**
 * The pages about privacy and terms, and which terms count. Only here.
 *
 * A release build fails while an address ends in `.invalid`, see build.gradle.kts.
 */
object Legal {
    const val PRIVACY = "https://privacy-page.invalid/"
    const val TERMS = "https://terms-page.invalid/"

    /** A higher one asks everybody again. */
    const val TERMS_VERSION = 1
}
