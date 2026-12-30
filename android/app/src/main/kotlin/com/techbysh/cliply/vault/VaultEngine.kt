package com.techbysh.cliply.vault

import javax.crypto.Cipher

/**
 * The vault itself: keys, session, items. Free of Android classes so that it can be tested alone.
 *
 * Every call that needs an open vault passes a ticket taken when the person asked for it. [lock]
 * makes all earlier tickets worthless at once, from any thread, so a slow or late operation can
 * neither use the vault after it was locked nor open it again. All other calls come from one
 * worker thread.
 */
class VaultEngine(
    private val storage: VaultStorage,
    private val clock: VaultClock,
    private val passwords: VaultPassword,
    private val kdf: KdfParams = KdfParams.VAULT,
    private val backupKdf: KdfParams = KdfParams.BACKUP,
) {
    private class Session(val vaultId: ByteArray, val key: ByteArray) {
        @Volatile
        var entries: Map<String, IndexEntry> = emptyMap()

        /** Rows that exist but can't be read. */
        var damaged: Set<String> = emptySet()

        /** What [check] still has to read, or null before it began. */
        var unchecked: ArrayDeque<String>? = null

        /** The index was unreadable. Without it, a missing or older row can't be noticed. */
        var rebuilt = false
        var settings = VaultSettings()
        var deadline = 0L
    }

    /** One operation's private copy of what it needs. The key copy is erased when it ends. */
    private inner class Scope(val ticket: Long, val session: Session, val key: ByteArray, val db: VaultDb) {
        val vaultId get() = session.vaultId

        fun seal(kind: Kind, plain: ByteArray, id: String? = null, revision: Long = 0) =
            VaultCrypto.seal(key, plain, aad(kind, vaultId, id, revision))

        fun unseal(kind: Kind, sealed: ByteArray, id: String? = null, revision: Long = 0) =
            VaultCrypto.open(key, sealed, aad(kind, vaultId, id, revision))
    }

    /** [id] is bound into every record: never change or reuse one. */
    private enum class Kind(val id: Int) {
        PASSWORD_SLOT(0), BIOMETRIC_SLOT(1), INDEX(2), ITEM(3), SETTINGS(4), DRAFT(5)
    }

    /** A draft that is already encrypted, or null to remove it. [era] tells which vault key it needs. */
    private class HeldDraft(val sealed: ByteArray?, val era: Int)

    private class Pending(val file: ByteArray) {
        var content: VaultBackup.Content? = null

        /** An opened backup is as private as an open vault, so it closes when left alone too. */
        var deadline = 0L
    }

    class Status(
        val exists: Boolean,
        val unlocked: Boolean,
        val waitMs: Long,
        val biometrics: Boolean,
        /** Android cancelled the biometric key, and the person hasn't been told yet. */
        val biometricsReset: Boolean,
        val passwordDue: Boolean,
    )

    class RestorePlan(val created: Long, val total: Int, val added: Int, val identical: Int, val conflicts: Int)

    class Draft(val id: String?, val type: ItemType, val fields: Map<Field, ByteArray>)

    private val monitor = Any()
    private var epoch = 0L
    private var session: Session? = null
    private var grant = -1L
    private var pending: Pending? = null
    private var heldDraft: HeldDraft? = null
    private var era = 0

    // Session

    fun ticket(): Long = synchronized(monitor) { epoch }

    val isUnlocked get() = synchronized(monitor) { session != null }

    /** An open vault, or an opened backup without one. */
    val holdsSecrets get() = synchronized(monitor) { session != null || pending?.content != null }

    /** Safe from any thread and never waits for a running operation. */
    fun lock(): Boolean = synchronized(monitor) {
        val wasOpen = session != null
        epoch++
        grant = -1
        session?.key?.fill(0)
        session = null
        pending?.run {
            content?.wipe()
            content = null
        }
        wasOpen
    }

    /** Postpones the inactivity lock. */
    fun touch(): Unit = synchronized(monitor) {
        if (remaining() == null) return
        session?.extend()
        pending?.extend()
        Unit
    }

    /**
     * Time left before everything readable is closed by itself, or null if nothing is open. Locks
     * when it is up.
     */
    fun remaining(): Long? = synchronized(monitor) {
        val deadline = session?.deadline ?: pending?.takeIf { it.content != null }?.deadline ?: return null
        val left = deadline - clock.elapsed()
        if (left > 0) left else null.also { lock() }
    }

    private fun Session.extend() {
        deadline = clock.elapsed() + settings.autoLockSeconds * 1000L
    }

    private fun Pending.extend() {
        deadline = clock.elapsed() + VaultSettings().autoLockSeconds * 1000L
    }

    private fun isCurrent(ticket: Long) = synchronized(monitor) { ticket == epoch }

    private fun ensure(ticket: Long) {
        if (!isCurrent(ticket)) fail(VaultError.LOCKED)
    }

    /** The open session and a copy of its key, which the caller erases. */
    private fun current(ticket: Long): Pair<Session, ByteArray> = synchronized(monitor) {
        if (ticket != epoch || remaining() == null) fail(VaultError.LOCKED)
        (session ?: fail(VaultError.LOCKED)).let { it to it.key.copyOf() }
    }

    private inline fun <T> open(ticket: Long, block: Scope.() -> T): T {
        val (session, key) = current(ticket)
        try {
            return Scope(ticket, session, key, storage.open()).block()
        } finally {
            key.fill(0)
        }
    }

    /** Runs [change] so that it is saved completely or not at all, and not at all once locked. */
    private inline fun Scope.commit(crossinline change: () -> Unit) = db.transaction {
        change()
        ensure(ticket)
    }

    // Creating and unlocking

    fun status(): Status {
        if (!storage.exists()) return Status(false, false, 0, false, false, false)
        val db = storage.open()
        return Status(
            exists = true,
            unlocked = remaining() != null && isUnlocked,
            waitMs = waitMs(db),
            biometrics = db.meta(BIOMETRIC_SLOT) != null,
            biometricsReset = db.meta(BIOMETRIC_RESET) != null,
            passwordDue = passwordDue(db),
        )
    }

    /** Sets up an empty vault. Fails if there already is one, readable or not. */
    fun create(ticket: Long, password: ByteArray) {
        if (storage.exists()) fail(VaultError.INVALID)
        build(ticket, password, emptyList())
    }

    private fun build(ticket: Long, password: ByteArray, items: List<VaultItem>) {
        requireStrong(password)
        val vaultId = VaultCrypto.random(VaultCrypto.ID_BYTES)
        val key = VaultCrypto.random(VaultCrypto.KEY_BYTES)
        val fresh = Session(vaultId, key)
        try {
            val slot = passwordSlot(vaultId, key, password)
            ensure(ticket)
            storage.replace { db ->
                Scope(ticket, fresh, key, db).commit {
                    db.putMeta(PASSWORD_SLOT, slot)
                    passwordEntered(db)
                    val scope = Scope(ticket, fresh, key, db)
                    fresh.entries = items.withIndex().associate { (i, item) ->
                        item.id to scope.write(item, i + 1L)
                    }
                    scope.writeIndex(fresh.entries)
                    scope.writeSettings(fresh.settings)
                }
                val scope = Scope(ticket, fresh, key, db)
                for (item in items) {
                    val stored = scope.read(item.id) ?: fail(VaultError.STORAGE)
                    val same = stored.sameContent(item)
                    stored.wipe()
                    if (!same) fail(VaultError.STORAGE)
                }
                ensure(ticket)
            }
        } catch (e: Throwable) {
            key.fill(0)
            throw e
        }
        newEra()
        begin(ticket, fresh)
    }

    /** Opens [fresh], unless the vault was locked while it was being prepared. */
    private fun begin(ticket: Long, fresh: Session) = synchronized(monitor) {
        if (ticket != epoch) {
            fresh.key.fill(0)
            fail(VaultError.LOCKED)
        }
        session?.key?.fill(0)
        session = fresh.apply { extend() }
    }

    fun unlock(ticket: Long, password: ByteArray) {
        val db = storage.open()
        val (vaultId, key) = tryPassword(db, password)
        eraseOnFailure(key) {
            passwordEntered(db)
            db.putMeta(BIOMETRIC_RESET, null)
            begin(ticket, load(db, vaultId, key))
        }
    }

    private inline fun eraseOnFailure(key: ByteArray, block: () -> Unit) = try {
        block()
    } catch (e: Throwable) {
        key.fill(0)
        throw e
    }

    /** Counts the attempt before trying it, so that closing the app doesn't make it free. */
    private fun tryPassword(db: VaultDb, password: ByteArray): Pair<ByteArray, ByteArray> {
        val slot = checked(db.meta(PASSWORD_SLOT))
        waitMs(db).let { if (it > 0) throw VaultException(VaultError.WAIT, it) }
        val failures = attempts(db).failures + 1
        val attempt = Attempts(failures, waitAfter(failures), clock.elapsed(), clock.boot())
        db.putMeta(ATTEMPTS, attempt.encode())

        val reader = Reader(slot)
        val header = reader.raw(SLOT_HEADER_BYTES)
        val (vaultId, params, salt) = Reader(header).run {
            Triple(raw(VaultCrypto.ID_BYTES), KdfParams(i32(), i32(), u8()), raw(VaultCrypto.SALT_BYTES))
        }
        if (!params.isAcceptable && params != kdf) fail(VaultError.DAMAGED)
        val wrapped = reader.bytes()
        val outer = try {
            VaultCrypto.deriveKey(password, salt, params)
        } catch (e: VaultException) {
            // Not a wrong password, so it doesn't count as one.
            db.putMeta(ATTEMPTS, attempt.copy(failures = failures - 1, waitMs = 0).encode())
            throw e
        }
        val key = try {
            VaultCrypto.open(outer, wrapped, aad(Kind.PASSWORD_SLOT, vaultId) + header)
        } finally {
            outer.fill(0)
        }
        if (key == null) {
            if (attempt.waitMs > 0) throw VaultException(VaultError.WAIT, attempt.waitMs)
            fail(VaultError.AUTH)
        }
        db.putMeta(ATTEMPTS, null)
        return vaultId to key
    }

    private fun passwordSlot(vaultId: ByteArray, key: ByteArray, password: ByteArray): ByteArray {
        val salt = VaultCrypto.random(VaultCrypto.SALT_BYTES)
        val header = Writer().run {
            raw(vaultId)
            i32(kdf.memoryKiB)
            i32(kdf.iterations)
            u8(kdf.lanes)
            raw(salt)
            finish()
        }
        val outer = VaultCrypto.deriveKey(password, salt, kdf)
        try {
            val wrapped = VaultCrypto.seal(outer, key, aad(Kind.PASSWORD_SLOT, vaultId) + header)
            return withDigest(Writer().run {
                raw(header)
                bytes(wrapped)
                finish()
            })
        } finally {
            outer.fill(0)
        }
    }

    private fun requireStrong(password: ByteArray) {
        if (passwords.check(password).problem != null) fail(VaultError.WEAK_PASSWORD)
    }

    /** Proves the master password again for a sensitive change. Counts towards the attempt limit. */
    fun confirmPassword(ticket: Long, password: ByteArray) = open(ticket) {
        val (_, key) = tryPassword(db, password)
        key.fill(0)
        passwordEntered(db)
        ensure(ticket)
        session.touchNow()
    }

    private fun Session.touchNow() = synchronized(monitor) { extend() }

    private fun load(db: VaultDb, vaultId: ByteArray, key: ByteArray): Session {
        val fresh = Session(vaultId, key)
        val scope = Scope(0, fresh, key, db)
        val rows = db.revisions()
        val index = scope.readIndex()
        fresh.rebuilt = index == null
        val entries = LinkedHashMap<String, IndexEntry>()
        val damaged = HashSet<String>()
        for (entry in index.orEmpty()) {
            if (rows[entry.id] == entry.revision) entries[entry.id] = entry else damaged += entry.id
        }
        // Rows the index doesn't know, or all of them if the index itself is unreadable.
        for (id in rows.keys - entries.keys) {
            val item = scope.read(id)
            if (item == null || id in damaged) {
                damaged += id
            } else {
                entries[id] = IndexEntry.of(item, rows.getValue(id))
            }
            item?.wipe()
        }
        fresh.entries = entries
        fresh.damaged = damaged
        fresh.settings = db.meta(SETTINGS)?.let { scope.unseal(Kind.SETTINGS, it) }
            ?.let { runCatching { VaultSettings.decode(it) }.getOrNull() } ?: VaultSettings()
        return fresh
    }

    // Biometrics. The phone's Keystore does the encryption; see VaultBiometrics.

    private fun passwordDue(db: VaultDb): Boolean {
        val now = clock.wall()
        val last = db.meta(LAST_PASSWORD)?.let { Reader(it).i64() } ?: return true
        val seen = db.meta(LAST_SEEN)?.let { Reader(it).i64() } ?: last
        // A clock set back must not extend the period. Small corrections are normal.
        return now - last !in 0..PASSWORD_PERIOD_MS || now < seen - CLOCK_SLACK_MS
    }

    private fun passwordEntered(db: VaultDb) = db.transaction {
        db.putMeta(LAST_PASSWORD, number(clock.wall()))
        db.putMeta(LAST_SEEN, number(clock.wall()))
    }

    /** Requires [confirmPassword] with the same ticket, once for each use. */
    fun allowBiometrics(ticket: Long, password: ByteArray) {
        confirmPassword(ticket, password)
        synchronized(monitor) { if (ticket == epoch) grant = ticket }
    }

    fun enableBiometrics(ticket: Long, cipher: Cipher) = open(ticket) {
        synchronized(monitor) {
            if (grant != ticket) fail(VaultError.LOCKED)
            grant = -1
        }
        cipher.updateAAD(aad(Kind.BIOMETRIC_SLOT, vaultId))
        val wrapped = cipher.doFinal(key)
        val slot = Writer().run {
            raw(vaultId)
            bytes(cipher.iv)
            bytes(wrapped)
            finish()
        }
        commit {
            db.putMeta(BIOMETRIC_SLOT, withDigest(slot))
            db.putMeta(BIOMETRIC_RESET, null)
        }
    }

    /** The nonce Keystore needs to start decrypting, or a reason biometrics can't be used now. */
    fun biometricNonce(): ByteArray {
        val db = storage.open()
        if (passwordDue(db)) fail(VaultError.BIOMETRICS)
        val slot = db.meta(BIOMETRIC_SLOT) ?: fail(VaultError.BIOMETRICS)
        return Reader(checked(slot), VaultCrypto.ID_BYTES).bytes()
    }

    fun unlockWithBiometrics(ticket: Long, cipher: Cipher) {
        val db = storage.open()
        if (passwordDue(db)) fail(VaultError.BIOMETRICS)
        val reader = Reader(checked(db.meta(BIOMETRIC_SLOT) ?: fail(VaultError.BIOMETRICS)))
        val vaultId = reader.raw(VaultCrypto.ID_BYTES)
        reader.bytes()
        cipher.updateAAD(aad(Kind.BIOMETRIC_SLOT, vaultId))
        val key = cipher.doFinal(reader.bytes())
        eraseOnFailure(key) {
            val seen = db.meta(LAST_SEEN)?.let { Reader(it).i64() } ?: 0
            db.putMeta(LAST_SEEN, number(maxOf(seen, clock.wall())))
            begin(ticket, load(db, vaultId, key))
        }
    }

    /** [byAndroid] is true when the phone cancelled the key, which the locked screen then explains. */
    fun dropBiometrics(byAndroid: Boolean) {
        val db = storage.open()
        db.transaction {
            db.putMeta(BIOMETRIC_SLOT, null)
            if (byAndroid) db.putMeta(BIOMETRIC_RESET, byteArrayOf(1))
        }
    }

    // Items

    fun entries(ticket: Long): List<IndexEntry> = open(ticket) {
        session.entries.values.sortedWith(compareBy(String.CASE_INSENSITIVE_ORDER) { it.title })
    }

    fun damagedCount(ticket: Long): Int = open(ticket) { session.damaged.size }

    /** True until the next change writes a new index. */
    fun wasRebuilt(ticket: Long): Boolean = open(ticket) { session.rebuilt }

    /**
     * Tries every item, because reading is the only way to find damage inside a row. Each call does
     * a small part, so that whatever the person does meanwhile never waits for a large vault.
     * Returns null while there is more to do, then how many are damaged.
     */
    fun check(ticket: Long): Int? = open(ticket) {
        val left = session.unchecked ?: ArrayDeque(session.entries.keys).also { session.unchecked = it }
        val bad = List(minOf(CHECK_STEP, left.size)) { left.removeFirst() }
            // Deleted since the check began.
            .filter { it in session.entries && read(it)?.wipe() == null }
        session.damaged += bad
        if (left.isNotEmpty()) return null
        session.unchecked = null
        session.damaged.size
    }

    /** The caller wipes the result. */
    fun item(ticket: Long, id: String): VaultItem = open(ticket) {
        if (id !in session.entries) fail(VaultError.MISSING)
        read(id) ?: fail(VaultError.DAMAGED)
    }

    /** Adds an item, or replaces the one with [id]. Returns its id once it has been read back. */
    fun save(ticket: Long, id: String?, type: ItemType, fields: Map<Field, ByteArray>): String = open(ticket) {
        val old = id?.let { session.entries[it] ?: fail(VaultError.MISSING) }
        if (old != null && old.type != type) fail(VaultError.INVALID)
        if (old == null && session.entries.size >= MAX_ITEMS) fail(VaultError.TOO_LARGE)
        val now = clock.wall()
        val created = id?.let { read(it) }?.run { wipe(); created } ?: now
        val item = VaultItem.validated(id ?: newId(), type, created, now, fields)
        val typed = synchronized(monitor) { heldDraft }
        // Together with its draft, which would otherwise come back as a second copy.
        store(listOf(item)) { db.putMeta(DRAFT, null) }
        synchronized(monitor) { if (heldDraft === typed) heldDraft = null }
        item.id
    }

    /**
     * For moving a clip in: returns only when the vault holds a readable, identical copy, which
     * may be one from an earlier attempt that was interrupted.
     */
    fun import(ticket: Long, type: ItemType, fields: Map<Field, ByteArray>): String = open(ticket) {
        val now = clock.wall()
        val item = VaultItem.validated(newId(), type, now, now, fields)
        for (id in session.entries.keys) {
            val existing = read(id) ?: continue
            val same = existing.sameContent(item)
            existing.wipe()
            if (same) return id
        }
        if (session.entries.size >= MAX_ITEMS) fail(VaultError.TOO_LARGE)
        store(listOf(item))
        item.id
    }

    fun delete(ticket: Long, id: String) = open(ticket) {
        if (id !in session.entries) fail(VaultError.MISSING)
        remove(setOf(id))
    }

    fun deleteDamaged(ticket: Long) = open(ticket) { remove(session.damaged) }

    private fun Scope.remove(ids: Set<String>) {
        val entries = session.entries - ids
        commit {
            ids.forEach(db::deleteItem)
            writeIndex(entries)
            // Or its unfinished changes would bring it back as a new item.
            if (draftBase()?.first in ids) db.putMeta(DRAFT, null)
        }
        session.entries = entries
        session.rebuilt = false
        session.damaged -= ids
    }

    /** Saves [items] and the index together, then proves that they can be read. */
    private fun Scope.store(items: List<VaultItem>, alongside: () -> Unit = {}) {
        val entries = LinkedHashMap(session.entries)
        var revision = maxOf(db.revisions().values.maxOrNull() ?: 0, entries.values.maxOfOrNull { it.revision } ?: 0)
        commit {
            for (item in items) entries[item.id] = write(item, ++revision)
            // Keeps every vault small enough to back up and restore on a phone with little memory.
            if (db.itemBytes() > MAX_TOTAL_BYTES) fail(VaultError.TOO_LARGE)
            writeIndex(entries)
            alongside()
        }
        session.entries = entries
        session.rebuilt = false
        session.damaged -= items.map { it.id }.toSet()
        for (item in items) {
            val stored = read(item.id) ?: fail(VaultError.STORAGE)
            val same = stored.sameContent(item)
            stored.wipe()
            if (!same) fail(VaultError.STORAGE)
        }
    }

    private fun Scope.write(item: VaultItem, revision: Long): IndexEntry {
        val plain = Writer().run {
            u8(RECORD_VERSION)
            item.encode(this)
            finish()
        }
        db.putItem(StoredItem(item.id, revision, seal(Kind.ITEM, plain, item.id, revision)))
        plain.fill(0)
        return IndexEntry.of(item, revision)
    }

    /** Null if the row is missing, altered, or not the revision the index expects. */
    private fun Scope.read(id: String): VaultItem? {
        val row = db.item(id) ?: return null
        val expected = session.entries[id]?.revision
        if (expected != null && expected != row.revision) return null
        val plain = unseal(Kind.ITEM, row.sealed, id, row.revision) ?: return null
        try {
            val reader = Reader(plain)
            if (reader.u8() != RECORD_VERSION) return null
            return VaultItem.decode(id, reader)
        } catch (_: VaultException) {
            return null
        } finally {
            plain.fill(0)
        }
    }

    private fun Scope.writeIndex(entries: Map<String, IndexEntry>) {
        val plain = Writer().run {
            u8(RECORD_VERSION)
            i32(entries.size)
            entries.values.forEach { it.encode(this) }
            finish()
        }
        db.putIndex(seal(Kind.INDEX, plain))
        plain.fill(0)
    }

    private fun Scope.readIndex(): List<IndexEntry>? {
        val plain = db.index()?.let { unseal(Kind.INDEX, it) } ?: return null
        try {
            val reader = Reader(plain)
            if (reader.u8() != RECORD_VERSION) return null
            val count = reader.i32()
            if (count !in 0..MAX_ITEMS) return null
            return List(count) { IndexEntry.decode(reader) }
        } catch (_: VaultException) {
            return null
        } finally {
            plain.fill(0)
        }
    }

    // Unsaved edits, kept encrypted so that locking doesn't lose them

    /**
     * Accepts [draft] while the vault is open. It is encrypted at once, so the vault can lock a
     * moment later without losing it: only ciphertext waits for [writeDraft]. Safe from any thread
     * and never waits for a running operation.
     */
    fun holdDraft(ticket: Long, draft: Draft) {
        val (session, key) = current(ticket)
        try {
            val now = synchronized(monitor) { era }
            val plain = encode(draft, session)
            val sealed = try {
                VaultCrypto.seal(key, plain, aad(Kind.DRAFT, session.vaultId))
            } finally {
                plain.fill(0)
            }
            synchronized(monitor) {
                if (ticket != epoch) fail(VaultError.LOCKED)
                heldDraft = HeldDraft(sealed, now)
            }
        } finally {
            key.fill(0)
        }
    }

    /**
     * Accepts the removal of the draft. Also from a vault that locked a moment ago: a discard the
     * person has confirmed must count, and removing needs no key.
     */
    fun holdRemoval() = synchronized(monitor) { heldDraft = HeldDraft(null, era) }

    /**
     * Stores what was accepted last, also after locking. Runs in turn with everything else, so a
     * draft can't return after the save or removal that followed it. During quick typing, only the
     * newest of the waiting drafts is written. One that fails stays, so that a later call for the
     * same draft tries again instead of reporting success.
     */
    fun writeDraft() {
        val held = synchronized(monitor) { heldDraft } ?: return
        val wanted = held.sealed == null || held.era == synchronized(monitor) { era }
        if (wanted && storage.exists()) storage.open().putMeta(DRAFT, held.sealed)
        synchronized(monitor) { if (heldDraft === held) heldDraft = null }
    }

    /** The vault key changed or is gone, so no draft encrypted before may be written any more. */
    private fun newEra() = synchronized(monitor) {
        era++
        if (heldDraft?.sealed != null) heldDraft = null
    }

    private fun encode(draft: Draft, session: Session): ByteArray =
        Writer().run {
            u8(DRAFT_VERSION)
            u8(if (draft.id == null) 0 else 1)
            draft.id?.let {
                raw(VaultCrypto.fromHex(it))
                i64((session.entries[it] ?: fail(VaultError.MISSING)).revision)
            }
            u8(draft.type.id)
            u8(draft.fields.size)
            for ((field, value) in draft.fields) {
                if (field !in draft.type.fields) fail(VaultError.INVALID)
                if (value.size > field.maxChars * 4) fail(VaultError.TOO_LARGE)
                u8(field.id)
                bytes(value)
            }
            finish()
        }

    fun draft(ticket: Long): Draft? = open(ticket) {
        val plain = db.meta(DRAFT)?.let { unseal(Kind.DRAFT, it) } ?: return null
        try {
            Reader(plain).run {
                val base = draftBase()
                val type = ItemType.of(u8())
                // If the item was deleted or saved again since, the draft becomes a new item. It
                // must never replace something newer.
                val id = base?.first?.takeIf { session.entries[it]?.revision == base.second }
                Draft(id, type, List(u8()) { Field.of(u8()) to bytes() }.toMap())
            }
        } catch (_: VaultException) {
            null
        } finally {
            plain.fill(0)
        }
    }

    /** The item and revision that a draft started from, or null for a new item. */
    private fun Reader.draftBase(): Pair<String, Long>? {
        if (u8() != DRAFT_VERSION) fail(VaultError.DAMAGED)
        return if (u8() == 1) VaultCrypto.toHex(raw(VaultCrypto.ID_BYTES)) to i64() else null
    }

    private fun Scope.draftBase(): Pair<String, Long>? {
        val plain = db.meta(DRAFT)?.let { unseal(Kind.DRAFT, it) } ?: return null
        return try {
            Reader(plain).draftBase()
        } catch (_: VaultException) {
            null
        } finally {
            plain.fill(0)
        }
    }

    // Settings and password

    fun settings(ticket: Long): VaultSettings = open(ticket) { session.settings }

    /** Needs the master password when the change keeps secrets exposed for longer. */
    fun changeSettings(ticket: Long, settings: VaultSettings, password: ByteArray?) {
        settings.validate()
        val weaker = settings.isWeakerThan(settings(ticket))
        if (weaker) confirmPassword(ticket, password ?: fail(VaultError.AUTH))
        open(ticket) {
            commit { writeSettings(settings) }
            session.settings = settings
            session.touchNow()
        }
    }

    private fun Scope.writeSettings(settings: VaultSettings) =
        db.putMeta(SETTINGS, seal(Kind.SETTINGS, settings.encode()))

    /**
     * Makes a new vault key and encrypts everything again, so that an old copy of the file and the
     * old password show nothing saved later. Turns biometric unlock off.
     */
    fun changePassword(ticket: Long, current: ByteArray, new: ByteArray) {
        requireStrong(new)
        confirmPassword(ticket, current)
        val fresh = VaultCrypto.random(VaultCrypto.KEY_BYTES)
        try {
            open(ticket) {
                if (session.damaged.isNotEmpty()) fail(VaultError.DAMAGED)
                val slot = passwordSlot(vaultId, fresh, new)
                val target = Scope(ticket, session, fresh, db)
                commit {
                    for (entry in session.entries.values) {
                        val item = read(entry.id) ?: fail(VaultError.DAMAGED)
                        target.write(item, entry.revision)
                        item.wipe()
                    }
                    target.writeIndex(session.entries)
                    target.writeSettings(session.settings)
                    val draft = db.meta(DRAFT)?.let { unseal(Kind.DRAFT, it) }
                    db.putMeta(DRAFT, draft?.let { target.seal(Kind.DRAFT, it) })
                    draft?.fill(0)
                    db.putMeta(PASSWORD_SLOT, slot)
                    db.putMeta(BIOMETRIC_SLOT, null)
                }
                newEra()
                synchronized(monitor) {
                    // If it locked just now, the change still stands and the vault stays locked.
                    if (ticket == epoch) fresh.copyInto(session.key)
                }
            }
        } finally {
            fresh.fill(0)
        }
    }

    // Backup and restore

    /** The finished, encrypted file. Nothing readable is ever written to storage. */
    fun createBackup(ticket: Long, password: ByteArray, backupPassword: ByteArray): ByteArray {
        requireStrong(backupPassword)
        confirmPassword(ticket, password)
        return open(ticket) {
            if (session.damaged.isNotEmpty()) fail(VaultError.DAMAGED)
            val items = session.entries.keys.asSequence().map {
                ensure(ticket)
                read(it) ?: fail(VaultError.DAMAGED)
            }
            VaultBackup.create(items, backupPassword, clock.wall(), backupKdf).also { ensure(ticket) }
        }
    }

    fun backupSaved() {
        if (storage.exists()) storage.open().putMeta(LAST_BACKUP, number(clock.wall()))
    }

    fun lastBackup(ticket: Long): Long? = open(ticket) { db.meta(LAST_BACKUP)?.let { Reader(it).i64() } }

    /** Keeps the still encrypted file until it is opened or dropped. */
    fun offerBackup(file: ByteArray) {
        VaultBackup.inspect(file)
        synchronized(monitor) {
            pending?.content?.wipe()
            pending = Pending(file)
        }
    }

    val hasPendingBackup get() = synchronized(monitor) { pending != null }

    fun dropBackup() = synchronized(monitor) {
        pending?.content?.wipe()
        pending = null
    }

    /** Checks the whole file. Changes nothing in the vault. */
    fun openBackup(ticket: Long, password: ByteArray): RestorePlan {
        val held = synchronized(monitor) { pending } ?: fail(VaultError.MISSING)
        val content = VaultBackup.read(held.file, password)
        synchronized(monitor) {
            if (ticket != epoch || pending !== held) {
                content.wipe()
                fail(VaultError.LOCKED)
            }
            held.content?.wipe()
            held.content = content
            held.extend()
            session?.extend()
        }
        if (!isUnlocked) return RestorePlan(content.created, content.items.size, content.items.size, 0, 0)
        val merge = open(ticket) { merge(content) }
        return RestorePlan(content.created, content.items.size, merge.added.size, merge.identical, merge.conflicts)
            .also { merge.added.forEach(VaultItem::wipe) }
    }

    private class Merge(val added: List<VaultItem>, val identical: Int, val conflicts: Int)

    /**
     * Items already here are skipped, whatever their id. One that differs from the item with the
     * same id is added beside it, so neither version is lost.
     */
    private fun Scope.merge(content: VaultBackup.Content): Merge {
        val salt = VaultCrypto.random(VaultCrypto.KEY_BYTES)
        fun fingerprint(item: VaultItem): String {
            val plain = Writer().run {
                VaultItem(item.id, item.type, 0, 0, item.fields).encode(this)
                finish()
            }
            return VaultCrypto.toHex(VaultCrypto.sha256(salt, plain)).also { plain.fill(0) }
        }
        val known = HashSet<String>()
        for (id in session.entries.keys) read(id)?.let { known += fingerprint(it); it.wipe() }
        val taken = HashSet(session.entries.keys + session.damaged)
        val added = mutableListOf<VaultItem>()
        var conflicts = 0
        for (item in content.items) {
            if (!known.add(fingerprint(item))) continue
            if (item.id in session.entries) conflicts++
            added += if (taken.add(item.id)) item.copy() else item.copy(id = newId().also(taken::add))
        }
        return Merge(added, content.items.size - added.size, conflicts)
    }

    private fun opened(ticket: Long) = synchronized(monitor) {
        if (ticket != epoch) fail(VaultError.LOCKED)
        pending?.content ?: fail(VaultError.MISSING)
    }

    /** Adds the checked backup to the open vault in one step. Returns how many items were added. */
    fun mergeBackup(ticket: Long): Int = open(ticket) {
        val merge = merge(opened(ticket))
        try {
            if (session.entries.size + merge.added.size > MAX_ITEMS) fail(VaultError.TOO_LARGE)
            if (merge.added.isNotEmpty()) store(merge.added)
        } finally {
            merge.added.forEach(VaultItem::wipe)
        }
        dropBackup()
        merge.added.size
    }

    /**
     * Makes a new vault from the checked backup and puts it in place of the current one, if any.
     * The current vault is untouched until the new one is complete and has been read back.
     */
    fun replaceWithBackup(ticket: Long, password: ByteArray, replaceExisting: Boolean): Int {
        if (storage.exists() && !replaceExisting) fail(VaultError.INVALID)
        val content = opened(ticket)
        build(ticket, password, content.items)
        val count = content.items.size
        dropBackup()
        return count
    }

    fun destroy() {
        lock()
        newEra()
        storage.destroy()
    }

    // Attempt limit

    private data class Attempts(val failures: Int, val waitMs: Long, val at: Long, val boot: Long) {
        fun encode() = Writer().run {
            i32(failures)
            i64(waitMs)
            i64(at)
            i64(boot)
            finish()
        }
    }

    private fun attempts(db: VaultDb): Attempts {
        val bytes = db.meta(ATTEMPTS) ?: return Attempts(0, 0, 0, 0)
        return runCatching { Reader(bytes).run { Attempts(i32(), i64(), i64(), i64()) } }
            .getOrElse { Attempts(FREE_ATTEMPTS, waitAfter(FREE_ATTEMPTS), 0, -1) }
    }

    /**
     * Uses time since start-up, so changing the clock doesn't help. How long the phone was off can't
     * be known, so an unfinished wait begins again after a restart.
     */
    private fun waitMs(db: VaultDb): Long {
        val last = attempts(db)
        if (last.waitMs <= 0) return 0
        val now = clock.elapsed()
        if (last.boot != clock.boot() || now < last.at) {
            db.putMeta(ATTEMPTS, last.copy(at = now, boot = clock.boot()).encode())
            return last.waitMs
        }
        val left = last.waitMs - (now - last.at)
        if (left > 0) return left
        db.putMeta(ATTEMPTS, last.copy(waitMs = 0).encode()) // Served. The count stays.
        return 0
    }

    companion object {
        const val MAX_ITEMS = 5_000

        /** Items one [check] reads: a few hundredths of a second. */
        const val CHECK_STEP = 100
        const val MAX_TOTAL_BYTES = 16L * 1024 * 1024
        const val FREE_ATTEMPTS = 5
        const val PASSWORD_PERIOD_MS = 14L * 24 * 60 * 60 * 1000
        const val CLOCK_SLACK_MS = 60L * 60 * 1000
        private const val RECORD_VERSION = 1
        private const val DRAFT_VERSION = 2
        private const val SLOT_HEADER_BYTES = VaultCrypto.ID_BYTES + 9 + VaultCrypto.SALT_BYTES
        private const val DIGEST_BYTES = 32

        private const val PASSWORD_SLOT = "password_slot"
        private const val BIOMETRIC_SLOT = "biometric_slot"
        private const val BIOMETRIC_RESET = "biometric_reset"
        private const val LAST_PASSWORD = "last_password"
        private const val LAST_SEEN = "last_seen"
        private const val LAST_BACKUP = "last_backup"
        private const val ATTEMPTS = "attempts"
        private const val SETTINGS = "settings"
        private const val DRAFT = "draft"

        fun waitAfter(failures: Int): Long = when {
            failures < FREE_ATTEMPTS -> 0
            failures == FREE_ATTEMPTS -> 30_000
            failures == FREE_ATTEMPTS + 1 -> 60_000
            failures == FREE_ATTEMPTS + 2 -> 300_000
            else -> 900_000
        }

        private fun newId() = VaultCrypto.toHex(VaultCrypto.random(VaultCrypto.ID_BYTES))

        private fun number(value: Long) = Writer().run {
            i64(value)
            finish()
        }

        /** Ties each record to its vault, purpose, item and revision, so records can't be swapped. */
        private fun aad(kind: Kind, vaultId: ByteArray, id: String? = null, revision: Long = 0) = Writer().run {
            raw("cliply.vault.1".toByteArray(Charsets.US_ASCII))
            u8(kind.id)
            raw(vaultId)
            raw(id?.let(VaultCrypto::fromHex) ?: ByteArray(VaultCrypto.ID_BYTES))
            i64(revision)
            finish()
        }

        private fun withDigest(bytes: ByteArray) = bytes + VaultCrypto.sha256(bytes)

        /** Tells a damaged key record from a wrong password. The digest covers only ciphertext. */
        private fun checked(bytes: ByteArray?): ByteArray {
            if (bytes == null || bytes.size <= DIGEST_BYTES) fail(VaultError.DAMAGED)
            val content = bytes.copyOf(bytes.size - DIGEST_BYTES)
            if (!VaultCrypto.sha256(content).contentEquals(bytes.copyOfRange(content.size, bytes.size))) {
                fail(VaultError.DAMAGED)
            }
            return content
        }
    }
}
