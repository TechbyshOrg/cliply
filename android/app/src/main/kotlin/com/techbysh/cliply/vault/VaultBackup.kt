package com.techbysh.cliply.vault

/**
 * The `.cliplyvault` file. Described in docs/vault-backup-format.md, so that it can be opened
 * without Cliply.
 *
 * Header (readable, authenticated): magic, format, Argon2id settings, salt.
 * Body: every item, sealed as one block under a key made from the backup password alone.
 * Footer: SHA-256 of everything before it, which tells a damaged file from a wrong password.
 */
internal object VaultBackup {
    const val MAX_BYTES = 24 * 1024 * 1024
    private val MAGIC = "CLIPLYVAULT".toByteArray(Charsets.US_ASCII)
    private const val FORMAT = 1
    private const val HEADER_BYTES = 11 + 1 + 4 + 4 + 1 + VaultCrypto.SALT_BYTES
    private const val DIGEST_BYTES = 32

    /** The latest date that Flutter can show, in milliseconds. */
    private const val LAST_DATE = 8_640_000_000_000_000L

    /** Lets another kind of file be refused before the rest of it is read. */
    fun startsLike(bytes: ByteArray) = bytes.size >= MAGIC.size && bytes.copyOf(MAGIC.size).contentEquals(MAGIC)

    class Content(val created: Long, val items: List<VaultItem>) {
        fun wipe() = items.forEach(VaultItem::wipe)
    }

    fun create(items: Sequence<VaultItem>, password: ByteArray, now: Long, params: KdfParams = KdfParams.BACKUP): ByteArray {
        val salt = VaultCrypto.random(VaultCrypto.SALT_BYTES)
        val header = Writer().run {
            raw(MAGIC)
            u8(FORMAT)
            i32(params.memoryKiB)
            i32(params.iterations)
            u8(params.lanes)
            raw(salt)
            finish()
        }
        val body = Writer()
        var count = 0
        for (item in items) {
            body.raw(VaultCrypto.fromHex(item.id))
            item.encode(body)
            item.wipe()
            count++
            if (body.size > MAX_BYTES) fail(VaultError.TOO_LARGE)
        }
        val list = body.finish()
        val plain = Writer().run {
            i64(now)
            i32(count)
            raw(list)
            finish()
        }
        list.fill(0)
        val key = VaultCrypto.deriveKey(password, salt, params)
        try {
            val sealed = VaultCrypto.seal(key, plain, header)
            // Proves the file opens before the person is told anything.
            val check = VaultCrypto.open(key, sealed, header)
            if (check == null || !check.contentEquals(plain)) fail(VaultError.STORAGE)
            check.fill(0)
            val file = header + sealed
            if (file.size + DIGEST_BYTES > MAX_BYTES) fail(VaultError.TOO_LARGE)
            return file + VaultCrypto.sha256(file)
        } finally {
            key.fill(0)
            plain.fill(0)
        }
    }

    /** Checks everything that can be checked without the password. */
    fun inspect(file: ByteArray): KdfParams {
        if (file.size < MAGIC.size + 1 || !startsLike(file)) {
            fail(VaultError.NOT_A_BACKUP)
        }
        val format = file[MAGIC.size].toInt() and 0xff
        if (format > FORMAT) fail(VaultError.BACKUP_NEWER)
        if (format != FORMAT || file.size > MAX_BYTES || file.size < HEADER_BYTES + DIGEST_BYTES) {
            fail(VaultError.BACKUP_DAMAGED)
        }
        val digest = file.copyOfRange(file.size - DIGEST_BYTES, file.size)
        if (!VaultCrypto.sha256(file.copyOf(file.size - DIGEST_BYTES)).contentEquals(digest)) {
            fail(VaultError.BACKUP_DAMAGED)
        }
        val reader = Reader(file, MAGIC.size + 1)
        val params = KdfParams(reader.i32(), reader.i32(), reader.u8())
        if (!params.isAcceptable) fail(VaultError.BACKUP_DAMAGED)
        return params
    }

    fun read(file: ByteArray, password: ByteArray): Content {
        val params = inspect(file)
        val header = file.copyOf(HEADER_BYTES)
        val salt = file.copyOfRange(HEADER_BYTES - VaultCrypto.SALT_BYTES, HEADER_BYTES)
        val key = VaultCrypto.deriveKey(password, salt, params)
        val plain = try {
            VaultCrypto.open(key, file.copyOfRange(HEADER_BYTES, file.size - DIGEST_BYTES), header)
                ?: fail(VaultError.BACKUP_AUTH)
        } finally {
            key.fill(0)
        }
        val items = mutableListOf<VaultItem>()
        try {
            val reader = Reader(plain)
            val created = reader.i64()
            if (created !in 0..LAST_DATE) fail(VaultError.BACKUP_DAMAGED)
            val count = reader.i32()
            if (count !in 0..VaultEngine.MAX_ITEMS) fail(VaultError.BACKUP_DAMAGED)
            val seen = hashSetOf<String>()
            repeat(count) {
                val id = VaultCrypto.toHex(reader.raw(VaultCrypto.ID_BYTES))
                if (!seen.add(id)) fail(VaultError.BACKUP_DAMAGED)
                items += VaultItem.decode(id, reader)
            }
            reader.end()
            return Content(created, items)
        } catch (e: VaultException) {
            items.forEach(VaultItem::wipe)
            fail(if (e.error == VaultError.DAMAGED) VaultError.BACKUP_DAMAGED else e.error)
        } finally {
            plain.fill(0)
        }
    }
}
