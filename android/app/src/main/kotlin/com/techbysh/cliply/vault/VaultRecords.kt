package com.techbysh.cliply.vault

/** What an item stores. [id] is written to disk: never change or reuse one. */
enum class Field(val id: Int, val secret: Boolean, val maxChars: Int) {
    TITLE(1, false, 200),
    USERNAME(2, false, 500),
    PASSWORD(3, true, 1_000),
    WEBSITE(4, false, 2_000),
    NOTE(5, true, 20_000),
    NETWORK(6, false, 200),
    SECURITY(7, false, 50),
    TEXT(8, true, 100_000);

    companion object {
        fun of(id: Int) = entries.find { it.id == id } ?: fail(VaultError.DAMAGED)
        fun named(name: String) = entries.find { it.name.lowercase() == name } ?: fail(VaultError.INVALID)
    }
}

enum class ItemType(val id: Int, val fields: Set<Field>) {
    LOGIN(1, setOf(Field.TITLE, Field.USERNAME, Field.PASSWORD, Field.WEBSITE, Field.NOTE)),
    WIFI(2, setOf(Field.TITLE, Field.NETWORK, Field.PASSWORD, Field.SECURITY)),
    TEXT(3, setOf(Field.TITLE, Field.TEXT));

    companion object {
        fun of(id: Int) = entries.find { it.id == id } ?: fail(VaultError.DAMAGED)
        fun named(name: String) = entries.find { it.name.lowercase() == name } ?: fail(VaultError.INVALID)
    }
}

/** A decrypted item. Values are UTF-8 bytes rather than strings, so that [wipe] can erase them. */
class VaultItem(
    val id: String,
    val type: ItemType,
    val created: Long,
    val updated: Long,
    val fields: Map<Field, ByteArray>,
) {
    operator fun get(field: Field): ByteArray? = fields[field]

    fun wipe() = fields.values.forEach { it.fill(0) }

    fun copy(id: String = this.id) =
        VaultItem(id, type, created, updated, fields.mapValues { it.value.copyOf() })

    /** Same type and values; dates and identity are ignored. */
    fun sameContent(other: VaultItem) = type == other.type && fields.keys == other.fields.keys &&
        fields.all { (field, value) -> value.contentEquals(other.fields[field]) }

    fun encode(out: Writer) {
        out.u8(type.id)
        out.i64(created)
        out.i64(updated)
        out.u8(fields.size)
        for ((field, value) in fields.toSortedMap()) {
            out.u8(field.id)
            out.bytes(value)
        }
    }

    companion object {
        fun decode(id: String, reader: Reader): VaultItem {
            val type = ItemType.of(reader.u8())
            val created = reader.i64()
            val updated = reader.i64()
            val fields = linkedMapOf<Field, ByteArray>()
            repeat(reader.u8()) {
                val field = Field.of(reader.u8())
                val value = reader.bytes(field.maxChars * 4)
                if (field !in type.fields || fields.put(field, value) != null) fail(VaultError.DAMAGED)
            }
            if (Field.TITLE !in fields) fail(VaultError.DAMAGED)
            return VaultItem(id, type, created, updated, fields)
        }

        /** Checks what the app is about to store. Empty values are left out. */
        fun validated(id: String, type: ItemType, created: Long, updated: Long, input: Map<Field, ByteArray>): VaultItem {
            val fields = input.filterValues { it.isNotEmpty() }
            if (!type.fields.containsAll(fields.keys) || Field.TITLE !in fields) fail(VaultError.INVALID)
            for ((field, value) in fields) {
                // Counts characters: every byte that does not continue the previous one.
                if (value.count { it.toInt() and 0xC0 != 0x80 } > field.maxChars) fail(VaultError.TOO_LARGE)
            }
            return VaultItem(id, type, created, updated, fields)
        }
    }
}

/** What the list shows. Everything the vault needs to know without decrypting an item. */
class IndexEntry(
    val id: String,
    val revision: Long,
    val type: ItemType,
    val updated: Long,
    val title: String,
    /** The username or network name. */
    val detail: String,
    val website: String,
    /** Which fields have a value. */
    val present: Set<Field>,
) {
    fun encode(out: Writer) {
        out.raw(VaultCrypto.fromHex(id))
        out.i64(revision)
        out.u8(type.id)
        out.i64(updated)
        out.bytes(title.toByteArray())
        out.bytes(detail.toByteArray())
        out.bytes(website.toByteArray())
        out.i32(present.sumOf { 1 shl it.id })
    }

    companion object {
        fun of(item: VaultItem, revision: Long) = IndexEntry(
            id = item.id,
            revision = revision,
            type = item.type,
            updated = item.updated,
            title = item.text(Field.TITLE),
            detail = item.text(if (item.type == ItemType.WIFI) Field.NETWORK else Field.USERNAME),
            website = item.text(Field.WEBSITE),
            present = item.fields.keys.toSet(),
        )

        private fun VaultItem.text(field: Field) = this[field]?.toString(Charsets.UTF_8).orEmpty()

        fun decode(reader: Reader) = IndexEntry(
            id = VaultCrypto.toHex(reader.raw(VaultCrypto.ID_BYTES)),
            revision = reader.i64(),
            type = ItemType.of(reader.u8()),
            updated = reader.i64(),
            title = reader.bytes().toString(Charsets.UTF_8),
            detail = reader.bytes().toString(Charsets.UTF_8),
            website = reader.bytes().toString(Charsets.UTF_8),
            present = reader.i32().let { mask -> Field.entries.filter { mask and (1 shl it.id) != 0 }.toSet() },
        )
    }
}

/** Choices that apply only while the vault is open. Stored encrypted, so they can't be edited outside. */
data class VaultSettings(
    val autoLockSeconds: Int = 60,
    /** 0 means never. */
    val clearSeconds: Int = 30,
    val lockAfterCopy: Boolean = false,
    val hideDetails: Boolean = false,
    val tapToReveal: Boolean = false,
) {
    /** True if going from [old] to this would leave secrets exposed for longer. */
    fun isWeakerThan(old: VaultSettings): Boolean {
        fun span(seconds: Int) = if (seconds == 0) Int.MAX_VALUE else seconds
        return autoLockSeconds > old.autoLockSeconds || span(clearSeconds) > span(old.clearSeconds) ||
            (old.lockAfterCopy && !lockAfterCopy) || (tapToReveal && !old.tapToReveal)
    }

    fun encode() = Writer().run {
        u8(1)
        i32(autoLockSeconds)
        i32(clearSeconds)
        u8(if (lockAfterCopy) 1 else 0)
        u8(if (hideDetails) 1 else 0)
        u8(if (tapToReveal) 1 else 0)
        finish()
    }

    companion object {
        val AUTO_LOCK = setOf(30, 60, 120, 300)
        val CLEAR = setOf(15, 30, 60, 0)

        fun decode(bytes: ByteArray): VaultSettings = Reader(bytes).run {
            if (u8() != 1) fail(VaultError.DAMAGED)
            VaultSettings(i32(), i32(), u8() == 1, u8() == 1, u8() == 1).also { it.validate(VaultError.DAMAGED) }
        }
    }

    fun validate(error: VaultError = VaultError.INVALID) {
        if (autoLockSeconds !in AUTO_LOCK || clearSeconds !in CLEAR) fail(error)
    }
}

/** Builds a record in memory and erases every buffer it outgrows. */
class Writer {
    private var buffer = ByteArray(256)
    var size = 0
        private set

    private fun reserve(extra: Int) {
        if (size + extra <= buffer.size) return
        val old = buffer
        buffer = old.copyOf(maxOf(old.size * 2, size + extra))
        old.fill(0)
    }

    fun raw(bytes: ByteArray) {
        reserve(bytes.size)
        bytes.copyInto(buffer, size)
        size += bytes.size
    }

    private fun number(value: Long, bytes: Int) {
        reserve(bytes)
        for (i in bytes - 1 downTo 0) buffer[size++] = (value ushr (8 * i)).toByte()
    }

    fun u8(value: Int) = number(value.toLong(), 1)
    fun i32(value: Int) = number(value.toLong(), 4)
    fun i64(value: Long) = number(value, 8)

    fun bytes(value: ByteArray) {
        i32(value.size)
        raw(value)
    }

    /** Returns the content and erases the working copy. */
    fun finish(): ByteArray = buffer.copyOf(size).also { buffer.fill(0) }
}

/** Strict counterpart of [Writer]. Anything unexpected is damage, never a crash. */
class Reader(private val source: ByteArray, private var at: Int = 0) {
    val remaining get() = source.size - at

    fun raw(size: Int): ByteArray {
        if (size < 0 || size > remaining) fail(VaultError.DAMAGED)
        return source.copyOfRange(at, at + size).also { at += size }
    }

    private fun number(bytes: Int): Long {
        if (bytes > remaining) fail(VaultError.DAMAGED)
        var value = 0L
        repeat(bytes) { value = (value shl 8) or (source[at++].toLong() and 0xff) }
        return value
    }

    fun u8() = number(1).toInt()
    fun i32() = number(4).toInt()
    fun i64() = number(8)

    fun bytes(max: Int = Int.MAX_VALUE): ByteArray {
        val size = i32()
        if (size > max) fail(VaultError.DAMAGED)
        return raw(size)
    }

    fun end() {
        if (remaining != 0) fail(VaultError.DAMAGED)
    }
}
