package com.techbysh.cliply.vault

/** One encrypted row. [id] and [revision] are readable but bound into the encryption. */
class StoredItem(val id: String, val revision: Long, val sealed: ByteArray)

/** An open vault file. Holds ciphertext and a few non-secret values, never plaintext. */
interface VaultDb {
    fun meta(key: String): ByteArray?
    fun putMeta(key: String, value: ByteArray?)

    fun index(): ByteArray?
    fun putIndex(sealed: ByteArray)

    /** Every row's id and revision, without its content. */
    fun revisions(): Map<String, Long>

    /** Total size of the encrypted items. */
    fun itemBytes(): Long
    fun item(id: String): StoredItem?
    fun putItem(item: StoredItem)
    fun deleteItem(id: String)

    /** All or nothing. An exception from [block] undoes everything it did. */
    fun <T> transaction(block: () -> T): T
}

interface VaultStorage {
    fun exists(): Boolean

    /** Fails with [VaultError.DAMAGED], [VaultError.NEWER] or [VaultError.STORAGE]; never repairs or deletes. */
    fun open(): VaultDb

    /**
     * Builds a complete vault beside the current one, lets [write] fill and check it, and only
     * then puts it in place in one step. Until that step, any failure leaves the old vault as it was.
     */
    fun replace(write: (VaultDb) -> Unit)

    fun destroy()
}

interface VaultClock {
    /** Milliseconds since the phone started. Not affected by changing the clock. */
    fun elapsed(): Long

    /** Counts restarts, which reset [elapsed]. */
    fun boot(): Long
    fun wall(): Long
}
