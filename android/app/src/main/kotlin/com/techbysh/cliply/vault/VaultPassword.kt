package com.techbysh.cliply.vault

/**
 * Rules for master and backup passwords, and the generator for item passwords.
 *
 * Length is what matters: at least [MIN_CHARS] characters, any characters, no required symbols.
 * Passwords that are long but easy to guess are refused, using rules and a list of common
 * passwords that ships with the app. Nothing is sent anywhere.
 */
class VaultPassword(private val commonHashes: ByteArray) {
    enum class Problem { SHORT, LONG, COMMON, PATTERN }

    /** [score] runs from 1 (weak) to 4 (strong) and only guides the person. */
    class Verdict(val length: Int, val problem: Problem?, val score: Int)

    fun check(password: ByteArray): Verdict {
        val normal = VaultCrypto.normalise(password)
        val text = String(normal, Charsets.UTF_8).lowercase()
        normal.fill(0)
        val points = text.codePoints().toArray()
        val effort = effort(points)
        val problem = when {
            points.size < MIN_CHARS -> Problem.SHORT
            points.size > MAX_CHARS -> Problem.LONG
            isCommon(text) -> Problem.COMMON
            effort < MIN_EFFORT -> Problem.PATTERN
            else -> null
        }
        val score = when {
            problem != null -> 1
            effort < 13 -> 2
            effort < 18 -> 3
            else -> 4
        }
        return Verdict(points.size, problem, score)
    }

    private fun isCommon(text: String): Boolean {
        val hash = VaultCrypto.sha256(text.toByteArray())
        var low = 0
        var high = commonHashes.size / HASH_BYTES - 1
        while (low <= high) {
            val middle = (low + high) ushr 1
            var order = 0
            for (i in 0 until HASH_BYTES) {
                order = (commonHashes[middle * HASH_BYTES + i].toInt() and 0xff) - (hash[i].toInt() and 0xff)
                if (order != 0) break
            }
            when {
                order == 0 -> return true
                order < 0 -> low = middle + 1
                else -> high = middle - 1
            }
        }
        return false
    }

    /**
     * Roughly how many characters a guesser would have to find: well-known words count as two,
     * and repeats, runs such as "12345" or "qwerty", and copies of an earlier part count as one.
     */
    private fun effort(points: IntArray): Int {
        val text = String(points, 0, points.size)
        var at = 0
        var total = 0
        while (at < text.length) {
            val word = WORDS.filter { text.startsWith(it, at) }.maxByOrNull { it.length }
            val run = runLength(text, at)
            val copy = copyLength(text, at)
            val longest = maxOf(word?.length ?: 0, run, copy)
            when {
                longest < 3 -> { total++; at++ }
                longest == word?.length -> { total += 2; at += longest }
                else -> { total++; at += longest }
            }
        }
        return total
    }

    private fun runLength(text: String, at: Int): Int {
        if (at + 1 >= text.length) return 1
        val step = text[at + 1] - text[at]
        var end = at + 1
        if (step in -1..1) {
            while (end + 1 < text.length && text[end + 1] - text[end] == step) end++
        }
        var best = end - at + 1
        for (row in ROWS) {
            val start = row.indexOf(text[at])
            if (start < 0) continue
            var n = 1
            while (at + n < text.length && start + n < row.length && row[start + n] == text[at + n]) n++
            best = maxOf(best, n)
        }
        return best
    }

    private fun copyLength(text: String, at: Int): Int {
        var best = 0
        for (from in 0 until at) {
            var n = 0
            while (at + n < text.length && text[from + n] == text[at + n]) n++
            best = maxOf(best, n)
        }
        return best
    }

    companion object {
        const val MIN_CHARS = 15
        const val MAX_CHARS = 256
        const val HASH_BYTES = 5
        private const val MIN_EFFORT = 11
        private val ROWS = listOf(
            "qwertyuiop", "asdfghjkl", "zxcvbnm", "poiuytrewq", "lkjhgfdsa", "mnbvcxz",
            "1q2w3e4r5t6y7u8i9o0p", "1qaz2wsx3edc4rfv5tgb6yhn7ujm",
        )
        private val WORDS = listOf(
            "password", "passwort", "passw0rd", "p@ssword", "p@ssw0rd", "passphrase", "master",
            "cliply", "vault", "private", "secret", "welcome", "letmein", "iloveyou", "admin",
            "login", "account", "android", "samsung", "google", "monkey", "dragon", "football",
            "baseball", "superman", "sunshine", "princess", "correcthorsebatterystaple",
        )

        private const val LOWER = "abcdefghijklmnopqrstuvwxyz"
        private const val UPPER = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
        private const val DIGITS = "0123456789"
        private const val SYMBOLS = "!@#$%^&*()-_=+[]{};:,.?/"
        private const val AMBIGUOUS = "Il1O0o"
        val LENGTHS = 8..64

        /** Every character is an even, independent draw from Android's secure random source. */
        fun generate(
            length: Int,
            upper: Boolean,
            lower: Boolean,
            digits: Boolean,
            symbols: Boolean,
            avoidAmbiguous: Boolean,
        ): ByteArray {
            val sets = listOfNotNull(
                UPPER.takeIf { upper },
                LOWER.takeIf { lower },
                DIGITS.takeIf { digits },
                SYMBOLS.takeIf { symbols },
            ).map { set -> if (avoidAmbiguous) set.filter { it !in AMBIGUOUS } else set }
            if (sets.isEmpty() || length !in LENGTHS) fail(VaultError.INVALID)
            val all = sets.joinToString("")
            while (true) {
                val result = ByteArray(length) { all[VaultCrypto.nextInt(all.length)].code.toByte() }
                // Redrawn as a whole, so no position is more predictable than another.
                if (sets.all { set -> result.any { it.toInt().toChar() in set } }) return result
                result.fill(0)
            }
        }
    }
}
