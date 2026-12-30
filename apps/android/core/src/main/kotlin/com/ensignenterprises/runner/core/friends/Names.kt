package com.ensignenterprises.runner.core.friends

import java.text.BreakIterator

const val LONGEST_NAME = 40

/**
 * Without control characters and spaces around it. Null when nothing is left.
 * [longest] counts like the server does, where some letters are two. The same as
 * the iPhone app's `HikeFile.cleaned`.
 */
fun cleaned(text: String, longest: Int = LONGEST_NAME): String? {
    val kept = StringBuilder()
    text.codePoints().filter { it == '\n'.code || !isControl(it) }.forEach { kept.appendCodePoint(it) }
    val whole = trimmed(kept.toString())
    if (whole.codePointCount(0, whole.length) <= longest) return whole.ifEmpty { null }
    // Never cuts a letter that is made of several.
    val letters = BreakIterator.getCharacterInstance().apply { setText(whole) }
    var end = 0
    while (true) {
        val next = letters.next()
        if (next == BreakIterator.DONE || whole.codePointCount(0, next) > longest) break
        end = next
    }
    return trimmed(whole.substring(0, end)).ifEmpty { null }
}

/** Half of a pair counts, too: it can't be written as UTF-8. */
private fun isControl(letter: Int) = when (Character.getType(letter).toByte()) {
    Character.CONTROL, Character.FORMAT, Character.SURROGATE -> true
    else -> false
}

private fun trimmed(text: String) = text.trim { Character.isSpaceChar(it) || it in '\u0009'..'\u000D' || it == '\u0085' }
