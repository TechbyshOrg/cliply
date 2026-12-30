package com.techbysh.cliply.vault

/** What is remembered about a copy, also after Cliply was closed. Says nothing about its content. */
data class ClipNote(
    val tag: String,
    val total: Long,
    /** In time since the phone started, so that changing the clock has no effect. */
    val expires: Long,
    val boot: Long,
    /** Android let Cliply see this copy, so finding nothing later means that it is gone. */
    val seen: Boolean,
) {
    fun encode() = listOf(tag, total, expires, boot, if (seen) 1 else 0).joinToString(" ")

    companion object {
        /** A copy whose time can't be known, such as one from before a restart, has expired. */
        fun decode(text: String, now: Long, boot: Long): ClipNote? {
            val parts = text.trim().split(" ")
            val tag = parts[0].ifEmpty { return null }
            val (total, expires, madeIn) = List(3) { parts.getOrNull(it + 1)?.toLongOrNull() ?: 0 }
            val known = madeIn == boot && total > 0 && expires - now <= total
            return ClipNote(tag, total, if (known) expires else now, boot, parts.getOrNull(4) == "1")
        }
    }
}

/**
 * Decides when to clear one copied secret, and what may be said about it. Free of Android classes
 * so that it can be tested alone.
 *
 * Looks before every attempt and again after it. What can't be seen is never reported as cleared.
 */
class ClipTracker(note: ClipNote, private val board: Board) {
    /** [EMPTY] only if Android would have shown a copy. [UNKNOWN] is everything it won't show. */
    enum class Holds { OURS, OTHER, EMPTY, UNKNOWN }

    interface Board {
        fun look(note: ClipNote): Holds

        /** Asks for it. Whether it worked shows only in the next [look]. */
        fun clear()
    }

    /** After [UNKNOWN] and [FAILED] the copy is still followed. [NONE] means none was. */
    enum class Outcome {
        CLEARED, REPLACED, UNKNOWN, FAILED, NONE;

        val isFinal get() = this == CLEARED || this == REPLACED
    }

    /** [again] is when to look next, or null to wait until Cliply comes back to the front. */
    class Step(val outcome: Outcome?, val again: Long?)

    var note = note
        private set
    private var tries = 0

    /** Cliply came to the front, where Android may allow what it refused before. */
    fun returned() {
        tries = 0
    }

    /** Called when the time may be up, and whenever the clipboard changed. */
    fun check(now: Long): Step {
        val left = note.expires - now
        val held = look()
        if (left > 0 && (held == Holds.OURS || held == Holds.UNKNOWN)) return Step(null, left)
        if (held != Holds.OURS) return Step(outcomeOf(held), null)
        if (tries >= MAX_TRIES) return Step(Outcome.FAILED, null)
        tries++
        val outcome = clear()
        return Step(outcome, if (outcome.isFinal) null else RETRY_MS)
    }

    /** At the person's request, whether the time is up or not. */
    fun clearNow(): Outcome = look().let { if (it == Holds.OURS) clear() else outcomeOf(it) }

    private fun clear(): Outcome {
        runCatching { board.clear() }
        return outcomeOf(look())
    }

    private fun look() = board.look(note).also { if (it == Holds.OURS && !note.seen) note = note.copy(seen = true) }

    private fun outcomeOf(held: Holds) = when (held) {
        Holds.OURS -> Outcome.FAILED
        Holds.OTHER -> Outcome.REPLACED
        Holds.EMPTY -> Outcome.CLEARED
        Holds.UNKNOWN -> Outcome.UNKNOWN
    }

    companion object {
        /** Then only a return to Cliply, a change of the clipboard or "Clear now" tries again. */
        const val MAX_TRIES = 3
        const val RETRY_MS = 2_000L
    }
}
