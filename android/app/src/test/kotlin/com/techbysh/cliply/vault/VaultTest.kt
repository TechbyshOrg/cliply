package com.techbysh.cliply.vault

import java.io.File
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.spec.GCMParameterSpec
import org.bouncycastle.crypto.generators.Argon2BytesGenerator
import org.bouncycastle.crypto.params.Argon2Parameters
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Cheap settings, so that hundreds of unlocks stay fast. Real ones are covered by the vectors. */
private val FAST = KdfParams(64, 1, 1)
private const val PASSWORD = "copper lantern tidal fox"
private const val OTHER = "marble canyon violin oak"

private class MemoryDb : VaultDb {
    var metas = mutableMapOf<String, ByteArray>()
    var items = mutableMapOf<String, StoredItem>()
    var index: ByteArray? = null

    /** Fails the nth write from now, like a full disk or a killed app. */
    var failAfter = -1
    var onWrite: () -> Unit = {}

    private fun write() {
        onWrite()
        if (failAfter == 0) fail(VaultError.STORAGE)
        if (failAfter > 0) failAfter--
    }

    override fun meta(key: String) = metas[key]?.copyOf()
    override fun putMeta(key: String, value: ByteArray?) {
        write()
        if (value == null) metas.remove(key) else metas[key] = value
    }

    override fun index() = index?.copyOf()
    override fun putIndex(sealed: ByteArray) { write(); index = sealed }
    override fun revisions() = items.mapValues { it.value.revision }
    override fun itemBytes() = items.values.sumOf { it.sealed.size.toLong() }
    override fun item(id: String) = items[id]
    override fun putItem(item: StoredItem) { write(); items[item.id] = item }
    override fun deleteItem(id: String) { write(); items.remove(id) }

    override fun <T> transaction(block: () -> T): T {
        val before = Triple(metas.toMutableMap(), items.toMutableMap(), index)
        try {
            return block()
        } catch (e: Throwable) {
            metas = before.first
            items = before.second
            index = before.third
            throw e
        }
    }

    fun everything(): ByteArray =
        (metas.values + items.values.map { it.sealed } + listOfNotNull(index)).fold(ByteArray(0)) { a, b -> a + b } +
            (metas.keys + items.keys).joinToString().toByteArray()
}

private class MemoryStorage : VaultStorage {
    var db: MemoryDb? = null
    var nextFailsAfter = -1
    override fun exists() = db != null
    override fun open() = db ?: fail(VaultError.MISSING)
    override fun replace(write: (VaultDb) -> Unit) {
        val next = MemoryDb().apply { failAfter = nextFailsAfter }
        write(next)
        next.failAfter = -1
        db = next
    }

    override fun destroy() { db = null }
}

private class FakeClock : VaultClock {
    var now = 1_000_000L
    var boots = 1L
    var time = 1_798_000_000_000L
    override fun elapsed() = now
    override fun boot() = boots
    override fun wall() = time
}

class VaultTest {
    private val storage = MemoryStorage()
    private val clock = FakeClock()
    private val passwords = VaultPassword(File("src/main/res/raw/common_passwords.bin").readBytes())
    private var engine = newEngine()

    private fun newEngine(storage: VaultStorage = this.storage) = VaultEngine(storage, clock, passwords, FAST, FAST_BACKUP)

    private val db get() = storage.db!!

    private fun expect(error: VaultError, block: () -> Unit) {
        try {
            block()
        } catch (e: VaultException) {
            assertEquals(error, e.error)
            return
        }
        throw AssertionError("expected $error")
    }

    private fun String.b() = toByteArray()

    private fun checkAll(): Int {
        while (true) engine.check(engine.ticket())?.let { return it }
    }

    private fun login(title: String, password: String = "Teal-Kite-Orbit-52", user: String = "sam.rivera@example.com") =
        mapOf(Field.TITLE to title.b(), Field.USERNAME to user.b(), Field.PASSWORD to password.b(), Field.NOTE to "Recovery word: heron".b())

    private fun VaultEngine.add(title: String, password: String = "Teal-Kite-Orbit-52") =
        save(ticket(), null, ItemType.LOGIN, login(title, password))

    private fun VaultEngine.saveDraft(ticket: Long, draft: VaultEngine.Draft?) {
        if (draft == null) holdRemoval() else holdDraft(ticket, draft)
        writeDraft()
    }

    private fun VaultEngine.titles() = entries(ticket()).map { it.title }
    private fun VaultEngine.value(id: String, field: Field = Field.PASSWORD) = item(ticket(), id)[field]?.toString(Charsets.UTF_8)

    private fun created(vararg titles: String): VaultEngine {
        engine.create(engine.ticket(), PASSWORD.b())
        titles.forEach { engine.add(it) }
        return engine
    }

    private fun relock(password: String = PASSWORD) {
        engine.lock()
        engine.unlock(engine.ticket(), password.b())
    }

    // Cryptography

    @Test fun argon2idMatchesRfc9106() {
        val generator = Argon2BytesGenerator()
        generator.init(
            Argon2Parameters.Builder(Argon2Parameters.ARGON2_id).withVersion(Argon2Parameters.ARGON2_VERSION_13)
                .withMemoryAsKB(32).withIterations(3).withParallelism(4)
                .withSalt(ByteArray(16) { 2 }).withSecret(ByteArray(8) { 3 }).withAdditional(ByteArray(12) { 4 }).build()
        )
        val tag = ByteArray(32).also { generator.generateBytes(ByteArray(32) { 1 }, it) }
        assertEquals("0d640df58d78766c08c037a34a8b53c9d01ef0452d75b65eb52520e96b01e659", VaultCrypto.toHex(tag))
    }

    @Test fun deriveKeyMatchesReferenceImplementation() = assertEquals(
        "09316115d5cf24ed5a15a31a3ba326e5cf32edc24702987c02b6566f61913cf7",
        VaultCrypto.toHex(VaultCrypto.deriveKey("password".b(), "somesalt".b(), KdfParams(65_536, 2, 1))),
    )

    @Test fun composedAndDecomposedAccentsGiveTheSameKey() {
        val salt = ByteArray(16)
        val composed = VaultCrypto.deriveKey("caf\u00e9 au lait".b(), salt, FAST)
        assertArrayEquals(composed, VaultCrypto.deriveKey("cafe\u0301 au lait".b(), salt, FAST))
        assertFalse(composed.contentEquals(VaultCrypto.deriveKey("cafe au lait".b(), salt, FAST)))
        assertFalse(composed.contentEquals(VaultCrypto.deriveKey("caf\u00e9 au lait ".b(), salt, FAST)))
    }

    @Test fun sealRejectsEveryAlteredByteAndOtherContext() {
        val key = VaultCrypto.random(32)
        val sealed = VaultCrypto.seal(key, "hello".b(), "a".b())
        assertArrayEquals("hello".b(), VaultCrypto.open(key, sealed, "a".b()))
        for (i in sealed.indices) {
            val altered = sealed.copyOf().also { it[i] = (it[i].toInt() xor 1).toByte() }
            assertNull(VaultCrypto.open(key, altered, "a".b()))
        }
        assertNull(VaultCrypto.open(key, sealed, "b".b()))
        assertNull(VaultCrypto.open(VaultCrypto.random(32), sealed, "a".b()))
        for (size in sealed.indices) assertNull(VaultCrypto.open(key, sealed.copyOf(size), "a".b()))
    }

    @Test fun sealHidesLengthAndNeverRepeatsANonce() {
        val key = VaultCrypto.random(32)
        assertEquals(1, (0..252).map { VaultCrypto.seal(key, ByteArray(it), ByteArray(0)).size }.toSet().size)
        val nonces = HashSet<String>()
        repeat(100_000) {
            assertTrue(nonces.add(VaultCrypto.toHex(VaultCrypto.seal(key, ByteArray(1), ByteArray(0)).copyOfRange(1, 13))))
        }
    }

    // Unlocking

    @Test fun onlyTheRightPasswordOpensTheVault() {
        created("Harbor Mail").lock()
        assertFalse(engine.isUnlocked)
        expect(VaultError.AUTH) { engine.unlock(engine.ticket(), OTHER.b()) }
        expect(VaultError.LOCKED) { engine.entries(engine.ticket()) }
        engine = newEngine() // Restarted.
        assertFalse(engine.status().unlocked)
        engine.unlock(engine.ticket(), PASSWORD.b())
        assertEquals(listOf("Harbor Mail"), engine.titles())
    }

    @Test fun weakPasswordsAreRefusedByTheVaultItself() {
        expect(VaultError.WEAK_PASSWORD) { engine.create(engine.ticket(), "short one".b()) }
        assertFalse(storage.exists())
        created()
        expect(VaultError.WEAK_PASSWORD) { engine.changePassword(engine.ticket(), PASSWORD.b(), "password1234567".b()) }
        expect(VaultError.WEAK_PASSWORD) { engine.createBackup(engine.ticket(), PASSWORD.b(), "aaaaaaaaaaaaaaaaaaaa".b()) }
    }

    @Test fun creatingNeverReplacesAnExistingVault() {
        created("Keep").lock()
        expect(VaultError.INVALID) { engine.create(engine.ticket(), OTHER.b()) }
        engine.unlock(engine.ticket(), PASSWORD.b())
        assertEquals(listOf("Keep"), engine.titles())
    }

    @Test fun waitsGrowAndSurviveRestartsAndClockChanges() {
        created().lock()
        repeat(4) { expect(VaultError.AUTH) { engine.unlock(engine.ticket(), OTHER.b()) } }
        expect(VaultError.WAIT) { engine.unlock(engine.ticket(), OTHER.b()) }
        assertEquals(30_000, engine.status().waitMs)
        expect(VaultError.WAIT) { engine.unlock(engine.ticket(), PASSWORD.b()) } // Even the right one.
        clock.time += 86_400_000
        assertEquals(30_000, engine.status().waitMs)
        engine = newEngine()
        clock.boots++
        clock.now = 5_000
        assertEquals(30_000, engine.status().waitMs) // Begins again: the time off isn't known.
        clock.now = 25_000
        assertEquals(10_000, engine.status().waitMs)
        clock.boots = 40 // Changing the count of restarts alone doesn't end it either.
        assertEquals(30_000, engine.status().waitMs)
        clock.now = 55_001
        assertEquals(0, engine.status().waitMs)
        clock.boots++
        clock.now = 100
        assertEquals(0, engine.status().waitMs) // A wait that was served stays served.
        expect(VaultError.WAIT) { engine.unlock(engine.ticket(), OTHER.b()) }
        assertEquals(60_000, engine.status().waitMs)
        clock.now += 60_001
        engine.unlock(engine.ticket(), PASSWORD.b())
        engine.lock()
        expect(VaultError.AUTH) { engine.unlock(engine.ticket(), OTHER.b()) } // Counter starts again.
        assertEquals(listOf<Long>(0, 30_000, 60_000, 300_000, 900_000, 900_000), listOf(4, 5, 6, 7, 8, 50).map(VaultEngine::waitAfter))
    }

    @Test fun anAttemptIsCountedBeforeItsResultIsKnown() {
        created().lock()
        var seen = false
        db.onWrite = { seen = true }
        expect(VaultError.AUTH) { engine.unlock(engine.ticket(), OTHER.b()) }
        assertTrue(seen)
        assertNotEquals(null, db.metas["attempts"])
    }

    // Sessions

    @Test fun lockingWinsOverAnUnlockThatIsStillRunning() {
        created("A").lock()
        val ticket = engine.ticket()
        db.onWrite = { engine.lock() } // Locked while the password is being checked.
        expect(VaultError.LOCKED) { engine.unlock(ticket, PASSWORD.b()) }
        db.onWrite = {}
        assertFalse(engine.isUnlocked)
        expect(VaultError.LOCKED) { engine.unlock(ticket, PASSWORD.b()) } // A late retry with the old ticket.
        assertFalse(engine.isUnlocked)
    }

    @Test fun ticketsFromAnEarlierSessionAreWorthless() {
        val old = created("A").ticket()
        relock()
        expect(VaultError.LOCKED) { engine.entries(old) }
        expect(VaultError.LOCKED) { engine.save(old, null, ItemType.LOGIN, login("B")) }
        expect(VaultError.LOCKED) { engine.changePassword(old, PASSWORD.b(), OTHER.b()) }
        assertEquals(listOf("A"), engine.titles())
    }

    @Test fun aSaveInterruptedByLockingWritesNothing() {
        created("A")
        val before = db.everything()
        db.onWrite = { engine.lock() }
        expect(VaultError.LOCKED) { engine.add("B") }
        db.onWrite = {}
        assertArrayEquals(before, db.everything())
        engine.unlock(engine.ticket(), PASSWORD.b())
        assertEquals(listOf("A"), engine.titles())
    }

    @Test fun locksAfterInactivityWithoutBeingAsked() {
        created("A")
        clock.now += 59_000
        engine.touch()
        clock.now += 59_000
        assertEquals(1_000L, engine.remaining())
        clock.now += 1_000
        engine.touch() // Too late to save it.
        expect(VaultError.LOCKED) { engine.entries(engine.ticket()) }
        assertFalse(engine.isUnlocked)
    }

    // Items

    @Test fun savesEditsAndDeletes() {
        created()
        val id = engine.add("Harbor Mail")
        engine.save(engine.ticket(), id, ItemType.LOGIN, login("Harbor Mail 2", "new one") - Field.NOTE)
        relock()
        assertEquals("new one", engine.value(id))
        val entry = engine.entries(engine.ticket()).single()
        assertEquals("sam.rivera@example.com", entry.detail)
        assertEquals(setOf(Field.TITLE, Field.USERNAME, Field.PASSWORD), entry.present)
        engine.delete(engine.ticket(), id)
        relock()
        assertTrue(engine.titles().isEmpty())
        assertTrue(db.items.isEmpty())
    }

    @Test fun refusesUnusableItems() {
        created()
        val ticket = engine.ticket()
        expect(VaultError.INVALID) { engine.save(ticket, null, ItemType.TEXT, mapOf(Field.TEXT to "no title".b())) }
        expect(VaultError.INVALID) { engine.save(ticket, null, ItemType.TEXT, login("wrong fields")) }
        expect(VaultError.TOO_LARGE) { engine.save(ticket, null, ItemType.LOGIN, login("t".repeat(201))) }
        engine.save(ticket, null, ItemType.LOGIN, login("\u00e9".repeat(200)))
        expect(VaultError.MISSING) { engine.save(ticket, "0".repeat(32), ItemType.LOGIN, login("ghost")) }
    }

    @Test fun nothingReadableIsStored() {
        val marker = "MARKER"
        created()
        val fields = Field.entries.associateWith { "$marker-$it".b() }
        for (type in ItemType.entries) engine.save(engine.ticket(), null, type, fields.filterKeys { it in type.fields })
        engine.saveDraft(engine.ticket(), VaultEngine.Draft(null, ItemType.TEXT, mapOf(Field.TEXT to marker.b())))
        val file = engine.createBackup(engine.ticket(), PASSWORD.b(), OTHER.b())
        for (bytes in listOf(db.everything(), file)) {
            val text = String(bytes, Charsets.ISO_8859_1)
            for (secret in listOf(marker, PASSWORD, OTHER)) assertFalse(text.contains(secret))
        }
    }

    @Test fun everyInterruptedWriteLeavesTheOldState() {
        created("A", "B")
        val id = engine.entries(engine.ticket()).first().id
        val operations = listOf<() -> Unit>(
            { engine.add("C") },
            { engine.save(engine.ticket(), id, ItemType.LOGIN, login("A2")) },
            { engine.delete(engine.ticket(), id) },
        )
        for (operation in operations) {
            for (step in 0..1) {
                val before = db.everything()
                db.failAfter = step
                expect(VaultError.STORAGE, operation)
                db.failAfter = -1
                assertArrayEquals(before, db.everything())
                assertEquals(listOf("A", "B"), engine.titles())
            }
        }
    }

    @Test fun importIsReadBackAndNotRepeated() {
        created()
        val fields = mapOf(Field.TITLE to "Locker 214".b(), Field.TEXT to "31-7-22".b())
        val id = engine.import(engine.ticket(), ItemType.TEXT, fields)
        assertEquals("31-7-22", engine.value(id, Field.TEXT))
        assertEquals(id, engine.import(engine.ticket(), ItemType.TEXT, fields))
        assertEquals(1, engine.titles().size)
    }

    // Damage

    @Test fun damagedRowsAreFoundAndTheRestStaysUsable() {
        created("A", "B", "C")
        val ids = engine.entries(engine.ticket()).map { it.id }
        val row = db.items.getValue(ids[0])
        db.items[ids[0]] = StoredItem(row.id, row.revision, row.sealed.copyOf().also { it[40] = (it[40] + 1).toByte() })
        db.items.remove(ids[1])
        relock()
        assertEquals(1, engine.damagedCount(engine.ticket())) // The missing row, seen at once.
        assertEquals(2, checkAll())
        expect(VaultError.DAMAGED) { engine.item(engine.ticket(), ids[0]) }
        assertEquals("Teal-Kite-Orbit-52", engine.value(ids[2]))
        // Nothing that would lose the damaged rows for good happens by itself.
        expect(VaultError.DAMAGED) { engine.changePassword(engine.ticket(), PASSWORD.b(), OTHER.b()) }
        expect(VaultError.DAMAGED) { engine.createBackup(engine.ticket(), PASSWORD.b(), OTHER.b()) }
        assertTrue(ids[0] in db.items)
        engine.deleteDamaged(engine.ticket())
        relock()
        assertEquals(listOf("C"), engine.titles())
        assertEquals(0, checkAll())
    }

    @Test fun aLargeVaultIsCheckedInPartsWhileItIsUsed() {
        created(*Array(VaultEngine.CHECK_STEP + 5) { "Item $it" })
        val ticket = engine.ticket()
        assertNull(engine.check(ticket)) // More to do, so other work gets its turn.
        val last = db.items.keys.last()
        engine.entries(ticket).filter { it.id != last }.forEach { engine.delete(ticket, it.id) }
        db.items[last] = db.items.getValue(last).let { StoredItem(it.id, it.revision, ByteArray(300)) }
        assertEquals(1, engine.check(ticket)) // The damaged one, not those deleted meanwhile.
        engine.lock()
        expect(VaultError.LOCKED) { engine.check(ticket) }
    }

    @Test fun swappedAndRolledBackRowsAreRejected() {
        created("A", "B")
        val (a, b) = engine.entries(engine.ticket()).map { db.items.getValue(it.id) }
        db.items[a.id] = StoredItem(a.id, a.revision, b.sealed)
        expect(VaultError.DAMAGED) { engine.item(engine.ticket(), a.id) }
        db.items[a.id] = a
        engine.save(engine.ticket(), a.id, ItemType.LOGIN, login("A", "changed"))
        db.items[a.id] = a // An older copy of the row.
        relock()
        assertEquals(1, engine.damagedCount(engine.ticket()))
    }

    @Test fun aLostIndexIsRebuiltFromTheItems() {
        created("A", "B")
        for (index in listOf(null, ByteArray(300))) {
            db.index = index
            relock()
            assertEquals(listOf("A", "B"), engine.titles())
            assertEquals(0, engine.damagedCount(engine.ticket()))
            assertTrue(engine.wasRebuilt(engine.ticket())) // The person is told.
        }
        engine.add("C")
        relock()
        assertFalse(engine.wasRebuilt(engine.ticket()))
    }

    @Test fun aDamagedKeyRecordIsNotCalledAWrongPassword() {
        created().lock()
        val slot = db.metas.getValue("password_slot")
        for (i in listOf(0, 20, 60, slot.size - 1)) {
            db.metas["password_slot"] = slot.copyOf().also { it[i] = (it[i] + 1).toByte() }
            expect(VaultError.DAMAGED) { engine.unlock(engine.ticket(), PASSWORD.b()) }
        }
        db.metas.remove("password_slot")
        expect(VaultError.DAMAGED) { engine.unlock(engine.ticket(), PASSWORD.b()) }
        assertNull(db.metas["attempts"])
    }

    // Password change

    @Test fun changingThePasswordReplacesTheKeyToo() {
        created("A", "B")
        val stolen = MemoryDb().also { it.metas = db.metas.toMutableMap(); it.items = db.items.toMutableMap(); it.index = db.index }
        val oldRows = db.items.values.map { VaultCrypto.toHex(it.sealed) }
        engine.saveDraft(engine.ticket(), VaultEngine.Draft(null, ItemType.TEXT, mapOf(Field.TEXT to "half done".b())))
        expect(VaultError.AUTH) { engine.changePassword(engine.ticket(), OTHER.b(), OTHER.b()) }
        engine.changePassword(engine.ticket(), PASSWORD.b(), OTHER.b())
        relock(OTHER)
        assertEquals("half done", engine.draft(engine.ticket())!!.fields[Field.TEXT]!!.toString(Charsets.UTF_8))
        engine.add("Later")
        assertTrue(db.items.values.none { VaultCrypto.toHex(it.sealed) in oldRows })
        engine.lock()
        expect(VaultError.AUTH) { engine.unlock(engine.ticket(), PASSWORD.b()) }
        engine.unlock(engine.ticket(), OTHER.b())
        assertEquals(listOf("A", "B", "Later"), engine.titles())
        // The old key slot, put back over the new data, opens nothing.
        db.metas["password_slot"] = stolen.metas.getValue("password_slot")
        engine.lock()
        engine.unlock(engine.ticket(), PASSWORD.b())
        assertTrue(engine.titles().isEmpty())
        assertEquals(3, engine.damagedCount(engine.ticket()))
    }

    @Test fun anInterruptedPasswordChangeKeepsTheOldPassword() {
        created("A", "B")
        for (step in 3..9) { // After the attempt counter's own writes.
            db.failAfter = step
            expect(VaultError.STORAGE) { engine.changePassword(engine.ticket(), PASSWORD.b(), OTHER.b()) }
            db.failAfter = -1
            relock()
            assertEquals(listOf("A", "B"), engine.titles())
            assertEquals(0, checkAll())
        }
    }

    // Biometrics, with an ordinary key standing in for the phone's

    private val phoneKey = KeyGenerator.getInstance("AES").apply { init(256) }.generateKey()

    private fun encryptor() = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, phoneKey) }
    private fun decryptor() = Cipher.getInstance("AES/GCM/NoPadding").apply {
        init(Cipher.DECRYPT_MODE, phoneKey, GCMParameterSpec(128, engine.biometricNonce()))
    }

    private fun enableBiometrics() {
        engine.allowBiometrics(engine.ticket(), PASSWORD.b())
        engine.enableBiometrics(engine.ticket(), encryptor())
    }

    @Test fun biometricsNeedThePasswordFirstAndThenOpenTheSameVault() {
        created("A")
        expect(VaultError.LOCKED) { engine.enableBiometrics(engine.ticket(), encryptor()) }
        expect(VaultError.AUTH) { engine.allowBiometrics(engine.ticket(), OTHER.b()) }
        expect(VaultError.LOCKED) { engine.enableBiometrics(engine.ticket(), encryptor()) }
        enableBiometrics()
        expect(VaultError.LOCKED) { engine.enableBiometrics(engine.ticket(), encryptor()) } // One use.
        engine.lock()
        engine.unlockWithBiometrics(engine.ticket(), decryptor())
        assertEquals(listOf("A"), engine.titles())
    }

    @Test fun aLateBiometricResultCannotReopenTheVault() {
        created("A")
        enableBiometrics()
        engine.lock()
        val ticket = engine.ticket()
        val cipher = decryptor()
        engine.lock() // The app was left while the prompt was open.
        expect(VaultError.LOCKED) { engine.unlockWithBiometrics(ticket, cipher) }
        assertFalse(engine.isUnlocked)
    }

    @Test fun biometricsStopAfterFourteenDaysOrAClockSetBack() {
        created("A")
        enableBiometrics()
        engine.lock()
        val start = clock.time
        for (time in listOf(start + VaultEngine.PASSWORD_PERIOD_MS + 1, start - 1)) {
            clock.time = time
            assertTrue(engine.status().passwordDue)
            expect(VaultError.BIOMETRICS) { engine.biometricNonce() }
        }
        // Used on day 13, then set back to day 1.
        val day = 24L * 60 * 60 * 1000
        clock.time = start + 13 * day
        engine.unlockWithBiometrics(engine.ticket(), decryptor())
        engine.lock()
        clock.time = start + day
        assertTrue(engine.status().passwordDue)
        clock.time = start + VaultEngine.PASSWORD_PERIOD_MS + 1
        engine.unlock(engine.ticket(), PASSWORD.b())
        engine.lock()
        engine.unlockWithBiometrics(engine.ticket(), decryptor())
        assertTrue(engine.isUnlocked)
    }

    @Test fun aCancelledKeyIsExplainedOnceAndPasswordChangeTurnsBiometricsOff() {
        created("A")
        enableBiometrics()
        engine.lock()
        engine.dropBiometrics(byAndroid = true)
        assertTrue(engine.status().biometricsReset)
        expect(VaultError.BIOMETRICS) { engine.biometricNonce() }
        engine.unlock(engine.ticket(), PASSWORD.b())
        assertFalse(engine.status().biometricsReset)
        enableBiometrics()
        engine.changePassword(engine.ticket(), PASSWORD.b(), OTHER.b())
        assertFalse(engine.status().biometrics)
    }

    // Settings and drafts

    @Test fun savingAnItemRemovesItsDraftInTheSameStep() {
        engine.create(engine.ticket(), PASSWORD.b())
        val fields = mapOf(Field.TITLE to "Locker".b(), Field.TEXT to "half done".b())
        engine.saveDraft(engine.ticket(), VaultEngine.Draft(null, ItemType.TEXT, fields))
        engine.save(engine.ticket(), null, ItemType.TEXT, fields)
        assertNull(engine.draft(engine.ticket()))
    }

    @Test fun aVaultTooLargeToBackUpRefusesMoreItems() {
        engine.create(engine.ticket(), PASSWORD.b())
        val text = "x".repeat(100_000).b()
        fun add(i: Int) = engine.save(engine.ticket(), null, ItemType.TEXT, mapOf(Field.TITLE to "Item $i".b(), Field.TEXT to text))
        val room = (VaultEngine.MAX_TOTAL_BYTES / 100_000).toInt()
        for (i in 0 until room - 1) add(i)
        val before = engine.entries(engine.ticket()).size
        expect(VaultError.TOO_LARGE) { repeat(3) { add(it) } }
        assertTrue(engine.entries(engine.ticket()).size in before..before + 2)
        val file = engine.createBackup(engine.ticket(), PASSWORD.b(), OTHER.b())
        assertTrue(file.size < VaultBackup.MAX_BYTES)
    }

    @Test fun onlyWeakerSettingsNeedThePassword() {
        created()
        val ticket = engine.ticket()
        engine.changeSettings(ticket, VaultSettings(autoLockSeconds = 30, clearSeconds = 15, hideDetails = true), null)
        expect(VaultError.AUTH) { engine.changeSettings(ticket, VaultSettings(autoLockSeconds = 300), null) }
        expect(VaultError.AUTH) { engine.changeSettings(ticket, VaultSettings(autoLockSeconds = 30, clearSeconds = 0), OTHER.b()) }
        expect(VaultError.INVALID) { engine.changeSettings(ticket, VaultSettings(autoLockSeconds = 9_999), PASSWORD.b()) }
        engine.changeSettings(ticket, VaultSettings(autoLockSeconds = 30, clearSeconds = 15, lockAfterCopy = true), null)
        expect(VaultError.AUTH) { engine.changeSettings(ticket, VaultSettings(autoLockSeconds = 30, clearSeconds = 15), null) }
        expect(VaultError.AUTH) {
            engine.changeSettings(ticket, VaultSettings(30, 15, lockAfterCopy = true, tapToReveal = true), null)
        }
        engine.changeSettings(ticket, VaultSettings(autoLockSeconds = 300, clearSeconds = 0), PASSWORD.b())
        relock()
        assertEquals(VaultSettings(300, 0), engine.settings(engine.ticket()))
        assertEquals(300_000L, engine.remaining())
        db.metas["settings"] = ByteArray(290) // Altered outside the app: back to the safe defaults.
        relock()
        assertEquals(VaultSettings(), engine.settings(engine.ticket()))
    }

    @Test fun draftsReturnOnlyAfterUnlocking() {
        created()
        val id = engine.add("A")
        engine.saveDraft(engine.ticket(), VaultEngine.Draft(id, ItemType.LOGIN, mapOf(Field.PASSWORD to "half".b())))
        engine.lock()
        expect(VaultError.LOCKED) { engine.draft(engine.ticket()) }
        engine.unlock(engine.ticket(), PASSWORD.b())
        assertEquals(id, engine.draft(engine.ticket())!!.id)
        engine.saveDraft(engine.ticket(), null)
        assertNull(engine.draft(engine.ticket()))
    }

    private fun note(text: String) = VaultEngine.Draft(null, ItemType.TEXT, mapOf(Field.TEXT to text.b()))
    private fun draftText() = engine.draft(engine.ticket())?.fields?.get(Field.TEXT)?.toString(Charsets.UTF_8)

    @Test fun whatWasTypedJustBeforeLockingIsKept() {
        created()
        engine.saveDraft(engine.ticket(), note("alarm 44"))
        engine.holdDraft(engine.ticket(), note("alarm 4471"))
        engine.lock() // Home, before the worker had its turn.
        engine.writeDraft()
        assertFalse("alarm" in String(db.everything(), Charsets.ISO_8859_1))
        engine.unlock(engine.ticket(), PASSWORD.b())
        assertEquals("alarm 4471", draftText())
    }

    @Test fun draftsFromAnExpiredSessionAreRefused() {
        created()
        val old = engine.ticket()
        engine.lock()
        expect(VaultError.LOCKED) { engine.holdDraft(old, note("late")) }
        engine.unlock(engine.ticket(), PASSWORD.b())
        expect(VaultError.LOCKED) { engine.holdDraft(old, note("late")) }
        engine.writeDraft()
        assertNull(engine.draft(engine.ticket()))
        clock.now += 61_000
        expect(VaultError.LOCKED) { engine.holdDraft(engine.ticket(), note("after the time limit")) }
    }

    @Test fun savedOrDiscardedDraftsNeverComeBack() {
        created()
        // Typed, then saved: the write is still waiting when Save begins.
        engine.holdDraft(engine.ticket(), note("typed"))
        engine.writeDraft()
        engine.save(engine.ticket(), null, ItemType.TEXT, mapOf(Field.TITLE to "T".b(), Field.TEXT to "typed".b()))
        engine.writeDraft()
        assertNull(engine.draft(engine.ticket()))
        // Typed and discarded at once, then locked before either was written.
        engine.saveDraft(engine.ticket(), note("first"))
        engine.holdDraft(engine.ticket(), note("second"))
        engine.holdRemoval()
        engine.lock()
        engine.writeDraft()
        engine.writeDraft()
        engine.unlock(engine.ticket(), PASSWORD.b())
        assertNull(engine.draft(engine.ticket()))
    }

    @Test fun aHeldDraftNeverOutlivesItsVaultKey() {
        created()
        engine.saveDraft(engine.ticket(), note("kept"))
        engine.holdDraft(engine.ticket(), note("old key"))
        engine.changePassword(engine.ticket(), PASSWORD.b(), OTHER.b())
        engine.writeDraft()
        assertEquals("kept", draftText())
        engine.holdDraft(engine.ticket(), note("old vault"))
        engine.destroy()
        engine.writeDraft()
        assertFalse(storage.exists())
        engine.create(engine.ticket(), PASSWORD.b())
        engine.writeDraft()
        assertNull(engine.draft(engine.ticket()))
    }

    @Test fun aDiscardCountsEvenIfTheVaultLockedFirst() {
        created()
        engine.saveDraft(engine.ticket(), note("unwanted"))
        engine.holdDraft(engine.ticket(), note("unwanted, longer"))
        engine.lock()
        engine.holdRemoval() // "Discard" was tapped, but Home came first.
        repeat(3) { engine.writeDraft() }
        engine.unlock(engine.ticket(), PASSWORD.b())
        assertNull(draftText())
        // A removal isn't tied to a vault key either.
        engine.saveDraft(engine.ticket(), note("unwanted"))
        engine.holdRemoval()
        engine.changePassword(engine.ticket(), PASSWORD.b(), OTHER.b())
        engine.writeDraft()
        assertNull(draftText())
        engine.holdRemoval()
        engine.destroy()
        engine.writeDraft()
        assertFalse(storage.exists())
    }

    @Test fun aDraftThatCannotBeStoredIsNeverReportedAsStored() {
        created()
        // Two quick changes, both waiting. The first write fails and must not hide it from the second.
        engine.holdDraft(engine.ticket(), note("one"))
        engine.holdDraft(engine.ticket(), note("two"))
        db.failAfter = 0
        expect(VaultError.STORAGE) { engine.writeDraft() }
        expect(VaultError.STORAGE) { engine.writeDraft() }
        db.failAfter = -1
        engine.writeDraft()
        assertEquals("two", draftText())
        // A removal that failed is still owed, and a save settles it.
        engine.holdRemoval()
        db.failAfter = 0
        expect(VaultError.STORAGE) { engine.writeDraft() }
        db.failAfter = -1
        engine.holdDraft(engine.ticket(), note("three"))
        db.failAfter = 0
        expect(VaultError.STORAGE) { engine.writeDraft() }
        db.failAfter = -1
        engine.save(engine.ticket(), null, ItemType.TEXT, mapOf(Field.TITLE to "T".b(), Field.TEXT to "three".b()))
        engine.writeDraft()
        assertNull(draftText())
    }

    @Test fun quickTypingWritesOnlyTheNewestDraft() {
        created()
        var writes = 0
        for (n in 1..50) engine.holdDraft(engine.ticket(), note("word $n"))
        db.onWrite = { writes++ }
        repeat(50) { engine.writeDraft() }
        db.onWrite = {}
        assertEquals(1, writes)
        assertEquals("word 50", draftText())
    }

    private class FakeBoard(vararg looks: ClipTracker.Holds) : ClipTracker.Board {
        val looks = ArrayDeque(looks.toList())
        var clears = 0
        override fun look(note: ClipNote) = looks.removeFirst()
        override fun clear() { clears++ }
    }

    private fun tracker(board: FakeBoard) = ClipTracker(ClipNote("ab12", 30_000, 100_000, 7, false), board)

    @Test fun clearingIsConfirmedOnlyAfterLookingAgain() {
        val (ours, other, empty, unknown) = ClipTracker.Holds.entries
        fun outcome(vararg looks: ClipTracker.Holds): Pair<ClipTracker.Outcome, Int> {
            val manual = FakeBoard(*looks)
            val automatic = FakeBoard(*looks)
            val result = tracker(manual).clearNow()
            assertEquals(result, tracker(automatic).check(100_000).outcome)
            assertEquals(manual.clears, automatic.clears)
            return result to manual.clears
        }
        assertEquals(ClipTracker.Outcome.CLEARED to 1, outcome(ours, empty))
        assertEquals(ClipTracker.Outcome.REPLACED to 1, outcome(ours, other))
        assertEquals(ClipTracker.Outcome.UNKNOWN to 1, outcome(ours, unknown)) // Was taken for success.
        assertEquals(ClipTracker.Outcome.FAILED to 1, outcome(ours, ours))
        // Nothing that isn't recognised as Cliply's own copy is touched.
        assertEquals(ClipTracker.Outcome.REPLACED to 0, outcome(other))
        assertEquals(ClipTracker.Outcome.UNKNOWN to 0, outcome(unknown))
        assertEquals(ClipTracker.Outcome.CLEARED to 0, outcome(empty))
    }

    @Test fun clearingIsTriedAgainOnlyAFewTimesAndNeverBlindly() {
        val (ours, other, _, unknown) = ClipTracker.Holds.entries
        val board = FakeBoard(*Array(40) { ours })
        val copy = tracker(board)
        assertEquals(10_000L, copy.check(90_000).again) // Not yet.
        assertTrue(copy.note.seen) // So finding nothing later means something.
        repeat(ClipTracker.MAX_TRIES) { assertEquals(ClipTracker.RETRY_MS, copy.check(100_000).again) }
        repeat(5) { assertNull(copy.check(200_000).again) }
        assertEquals(ClipTracker.MAX_TRIES, board.clears)
        copy.returned()
        copy.check(200_000)
        assertEquals(ClipTracker.MAX_TRIES + 1, board.clears)

        // Something else was copied between two tries.
        val replaced = FakeBoard(ours, unknown, other)
        tracker(replaced).run {
            assertEquals(ClipTracker.RETRY_MS, check(100_000).again)
            assertEquals(ClipTracker.Outcome.REPLACED, check(102_000).outcome)
        }
        assertEquals(1, replaced.clears)
        // Hidden before the time is up: looked at again when it is, then only on return.
        tracker(FakeBoard(unknown, unknown)).run {
            assertEquals(5_000L, check(95_000).again)
            assertNull(check(100_000).again)
        }
    }

    @Test fun aCopyIsFollowedAcrossARestartOfCliply() {
        val note = ClipNote("ab12", 60_000, 1_060_000, 7, true)
        fun later(now: Long, boot: Long = 7) = ClipNote.decode(note.encode(), now, boot)!!
        later(1_010_000).run {
            assertEquals("ab12", tag)
            assertEquals(1_060_000L, expires) // 50 seconds are left.
            assertEquals(60_000L, total)
            assertTrue(seen)
        }
        assertEquals(1_060_000L, later(2_000_000).expires) // Long gone by.
        // The phone was restarted, or the note makes no sense: expired, so it isn't kept longer.
        assertEquals(5_000L, later(5_000, boot = 8).expires)
        assertEquals(5_000L, later(5_000).expires)
        assertEquals(9L, ClipNote.decode("ab12", 9, 7)!!.expires) // Written by an earlier preview.
        assertFalse(ClipNote.decode("ab12", 9, 7)!!.seen)
        assertNull(ClipNote.decode("", 9, 7))
    }

    @Test fun anOldDraftBecomesANewItemInsteadOfReplacingANewerOne() {
        created()
        val id = engine.add("A")
        engine.saveDraft(engine.ticket(), VaultEngine.Draft(id, ItemType.LOGIN, login("A", "old draft")))
        val draft = db.metas.getValue("draft")
        engine.save(engine.ticket(), id, ItemType.LOGIN, login("A", "newer"))
        db.metas["draft"] = draft // Put back from an older copy of the file.
        relock()
        val restored = engine.draft(engine.ticket())!!
        assertNull(restored.id)
        engine.save(engine.ticket(), restored.id, restored.type, restored.fields)
        assertEquals("newer", engine.value(id))
        assertEquals(2, engine.entries(engine.ticket()).size)
    }

    @Test fun deletingAnItemOrTheVaultDeletesItsDraft() {
        created()
        val (a, b) = listOf(engine.add("A"), engine.add("B"))
        engine.saveDraft(engine.ticket(), VaultEngine.Draft(a, ItemType.LOGIN, login("A")))
        engine.delete(engine.ticket(), b)
        assertEquals(a, engine.draft(engine.ticket())!!.id) // Another item's draft stays.
        engine.delete(engine.ticket(), a)
        relock()
        assertNull(engine.draft(engine.ticket()))
        engine.saveDraft(engine.ticket(), VaultEngine.Draft(null, ItemType.LOGIN, login("C")))
        engine.destroy()
        engine.create(engine.ticket(), PASSWORD.b())
        assertNull(engine.draft(engine.ticket()))
    }

    @Test fun backupsLeaveDraftsOut() {
        created("A")
        engine.saveDraft(engine.ticket(), VaultEngine.Draft(null, ItemType.LOGIN, login("Unfinished")))
        val other = newEngine(MemoryStorage())
        other.offerBackup(backup())
        other.openBackup(other.ticket(), OTHER.b())
        other.replaceWithBackup(other.ticket(), OTHER.b(), false)
        assertEquals(listOf("A"), other.titles())
        assertNull(other.draft(other.ticket()))
    }

    // Backup

    private fun backup() = engine.createBackup(engine.ticket(), PASSWORD.b(), OTHER.b())

    @Test fun aBackupRestoresOnAnotherPhoneWithItsOwnPassword() {
        created("A", "B")
        val file = backup()
        val other = newEngine(MemoryStorage())
        other.offerBackup(file)
        expect(VaultError.BACKUP_AUTH) { other.openBackup(other.ticket(), PASSWORD.b()) }
        assertEquals(2, other.openBackup(other.ticket(), OTHER.b()).added)
        assertEquals(2, other.replaceWithBackup(other.ticket(), "a third password, just for this".b(), false))
        assertEquals(listOf("A", "B"), other.titles())
        assertEquals("Teal-Kite-Orbit-52", other.value(other.entries(other.ticket())[0].id))
        assertFalse(other.hasPendingBackup)
    }

    /** Written by a separate Python program from docs/vault-backup-format.md. Keeps version 1 readable. */
    @Test fun aBackupWrittenFromTheDocumentedFormatOpens() {
        val file = java.util.Base64.getDecoder().decode(
            "Q0xJUExZVkFVTFQBAABMAAAAAAIBAAECAwQFBgcICQoLDA0ODwEAAQIDBAUGBwgJCgscnDlKjIADdnB8QrYHkH8B7nE3xYNL" +
            "gFcJOHGJ/7PWzuh6KdSzXz5ygcHTuTN8zbH6lbvDweS/c1tN1VBig/4pRHDnFmcxnSXZedYj8cuhortglQrEqtGqVKmg7kbX" +
            "fFtdfRlsY2imlnRLR7mO3124joCeN+HwDZeA5HMEoGLajKMbrWRuvTU+4jhFMUkPx8Ot8aFQg+ZnVEJmCnTKiVx+LKe7wPUp" +
            "L7F9EB0C5Re4fhD7zydp6+L6reIBM4Lys/r/0sHXhRPmzyQ3LdU3u2pbr57WMfBMmJ+z/05YVdAOILoCwCP9ga+cihMvDrdd" +
            "YS8eOXSpsuOCpA0jYqZRwOPoQWKNy2LIUl03SpZlHGqm+oA6yyyat1xznG5kuO2FkRPEuxCSNKRM2AhryRBRCLXmnrPUOZ1b" +
            "CIcCTuVYrpLTglSiokJsdwbrBc/uuVe04sFTdEIWEThdJgvEMwObRr6TNEHQyRSFtjroPTv8uaCNPARjMznUOCECpfKHSCnW" +
            "ZylVZq8c/Z0Qy1wGe8tPQGxdhm2/2qZYql6OErfsKKYoBeSHThD5md9FhNza4rAkIU63nXwL/fHCDvrZ+lZibdXHSHClSTyw" +
            "dAy1gKSJ6Z4upQpXyInR+RdNpcu6FGREIKs6nYSU0r1/HEv665FWmNz+R6aBJJnHPaUaRwT4ST9wISgKSsX8atxdq183BkGb" +
            "4bKzdrT6C8fuYqQO2UmcbGxYuUSewq9vxx3xukxin9XPJw=="
        )
        // The file was made with the accent as a separate character.
        val content = VaultBackup.read(file, "caf\u00e9 lantern tidal fox".b())
        assertEquals(1_798_000_000_000L, content.created)
        assertEquals(listOf(ItemType.LOGIN, ItemType.WIFI, ItemType.TEXT), content.items.map { it.type })
        val (login, wifi, text) = content.items
        assertEquals("00000000000000000000000000000001", login.id)
        assertEquals(1000L to 2000L, login.created to login.updated)
        assertEquals("fictional-p\u00e4ssword-1", login[Field.PASSWORD]!!.toString(Charsets.UTF_8))
        assertEquals("Guest 5G", wifi[Field.NETWORK]!!.toString(Charsets.UTF_8))
        assertEquals("Line one\nLine two", text[Field.TEXT]!!.toString(Charsets.UTF_8))
        expect(VaultError.BACKUP_AUTH) { VaultBackup.read(file, OTHER.b()) }
    }

    @Test fun creatingABackupNeedsTheMasterPassword() {
        created("A")
        expect(VaultError.AUTH) { engine.createBackup(engine.ticket(), OTHER.b(), OTHER.b()) }
    }

    @Test fun mergingSkipsIdenticalKeepsBothVersionsAndIsRepeatable() {
        created("Same", "Changed", "Gone")
        val file = backup()
        val ids = engine.entries(engine.ticket()).associate { it.title to it.id }
        engine.save(engine.ticket(), ids["Changed"], ItemType.LOGIN, login("Changed", "newer"))
        engine.delete(engine.ticket(), ids.getValue("Gone"))
        engine.offerBackup(file)
        val plan = engine.openBackup(engine.ticket(), OTHER.b())
        assertEquals(listOf(3, 2, 1, 1), listOf(plan.total, plan.added, plan.identical, plan.conflicts))
        assertEquals(2, engine.titles().size) // Nothing written yet.
        assertEquals(2, engine.mergeBackup(engine.ticket()))
        relock()
        assertEquals(listOf("Changed", "Changed", "Gone", "Same"), engine.titles())
        assertEquals("newer", engine.value(ids.getValue("Changed")))
        engine.offerBackup(file)
        assertEquals(0, engine.openBackup(engine.ticket(), OTHER.b()).added)
        assertEquals(0, engine.mergeBackup(engine.ticket()))
        assertEquals(4, engine.titles().size)
    }

    @Test fun aFailedMergeOrReplacementLeavesTheVaultAsItWas() {
        created("A", "B")
        val file = backup()
        engine.delete(engine.ticket(), engine.entries(engine.ticket())[0].id)
        val before = db.everything()
        for (step in 0..1) {
            engine.offerBackup(file)
            engine.openBackup(engine.ticket(), OTHER.b())
            db.failAfter = step
            expect(VaultError.STORAGE) { engine.mergeBackup(engine.ticket()) }
            db.failAfter = -1
            assertArrayEquals(before, db.everything())
        }
        for (step in 0..5) {
            storage.nextFailsAfter = step
            expect(VaultError.STORAGE) { engine.replaceWithBackup(engine.ticket(), OTHER.b(), true) }
            assertArrayEquals(before, db.everything())
        }
        storage.nextFailsAfter = -1
        expect(VaultError.INVALID) { engine.replaceWithBackup(engine.ticket(), OTHER.b(), false) }
        assertEquals(listOf("B"), engine.titles())
    }

    @Test fun lockingForgetsAnOpenedBackupButKeepsTheEncryptedFile() {
        created("A")
        engine.offerBackup(backup())
        engine.openBackup(engine.ticket(), OTHER.b())
        relock()
        assertTrue(engine.hasPendingBackup)
        expect(VaultError.MISSING) { engine.mergeBackup(engine.ticket()) }
    }

    @Test fun anOpenedBackupClosesWhenLeftAlone() {
        created("A")
        val file = backup()
        val other = newEngine(MemoryStorage())
        other.offerBackup(file)
        assertNull(other.remaining())
        other.openBackup(other.ticket(), OTHER.b())
        assertTrue(other.holdsSecrets)
        assertFalse(other.status().unlocked)
        clock.now += 59_000
        other.touch()
        clock.now += 59_000
        assertEquals(1_000L, other.remaining())
        expect(VaultError.LOCKED) { other.entries(other.ticket()) } // Not a vault.
        clock.now += 1_000
        val ticket = other.ticket()
        assertNull(other.remaining())
        assertFalse(other.holdsSecrets)
        expect(VaultError.LOCKED) { other.replaceWithBackup(ticket, OTHER.b(), false) }
        expect(VaultError.MISSING) { other.replaceWithBackup(other.ticket(), OTHER.b(), false) }
        assertTrue(other.hasPendingBackup) // Still encrypted, waiting for its password.
    }

    @Test fun aBackupWithAnImpossibleDateIsRefused() {
        val file = VaultBackup.create(emptySequence(), OTHER.b(), Long.MAX_VALUE, FAST_BACKUP)
        expect(VaultError.BACKUP_DAMAGED) { VaultBackup.read(file, OTHER.b()) }
    }

    @Test fun brokenBackupsFailClearlyAndChangeNothing() {
        created("A")
        val file = backup()
        val before = db.everything()
        fun inspect(bytes: ByteArray) = engine.offerBackup(bytes)
        expect(VaultError.NOT_A_BACKUP) { inspect(ByteArray(0)) }
        expect(VaultError.NOT_A_BACKUP) { inspect("""{"app":"cliply"}""".b()) }
        for (size in 12 until file.size step 7) expect(VaultError.BACKUP_DAMAGED) { inspect(file.copyOf(size)) }
        for (i in 12 until file.size) {
            expect(VaultError.BACKUP_DAMAGED) { inspect(file.copyOf().also { it[i] = (it[i] + 1).toByte() }) }
        }
        expect(VaultError.BACKUP_NEWER) { inspect(file.copyOf().also { it[11] = 2 }) }
        // Altered on purpose, with a matching digest: still refused by the encryption.
        fun forge(change: (ByteArray) -> Unit): ByteArray {
            val body = file.copyOf(file.size - 32).also(change)
            return body + VaultCrypto.sha256(body)
        }
        expect(VaultError.BACKUP_DAMAGED) { inspect(forge { it[12] = 0x7f }) } // 2 TB of memory.
        expect(VaultError.BACKUP_DAMAGED) { inspect(forge { it[16] = 0x7f }) } // Years of work.
        engine.offerBackup(forge { it[it.size - 1] = (it[it.size - 1] + 1).toByte() })
        expect(VaultError.BACKUP_AUTH) { engine.openBackup(engine.ticket(), OTHER.b()) }
        assertArrayEquals(before.size, db.everything().size)
        assertEquals(listOf("A"), engine.titles())
    }

    private fun assertArrayEquals(a: Int, b: Int) = assertEquals(a, b)

    // Password rules and generator

    private fun problem(text: String) = passwords.check(text.b()).problem

    @Test fun passwordRules() {
        assertEquals(VaultPassword.Problem.SHORT, problem("fourteen chars"))
        assertNull(problem("fifteen chars ok"))
        assertNull(problem(PASSWORD))
        assertNull(problem("correct horse battery staple"))
        assertNull(problem("mV7-tqRe-94xk-Lup2"))
        assertNull(problem("\u0d15\u0d47\u0d30\u0d33\u0d02 \u0d2e\u0d34 \u0d15\u0d1f\u0d32\u0d4d \u0d24\u0d4b\u0d23\u0d3f"))
        assertEquals(15, passwords.check("\uD83E\uDD8A".repeat(15).b()).length) // Emoji count as one.
        assertEquals(VaultPassword.Problem.LONG, problem("ab c".repeat(65)))
        for (common in listOf("123456789987654321", "1QAZ2wsx3edc4rfv", "qwertyuiopasdfghjkl")) {
            assertEquals(VaultPassword.Problem.COMMON, problem(common))
        }
        for (pattern in listOf(
            "aaaaaaaaaaaaaaaaaaaa", "password12345678", "passwordpassword1", "abcabcabcabcabcabc",
            "abcdefghijklmnopq", "Cliply Vault 2026", "qwertyuiop12345",
        )) assertNotEquals(pattern, null, problem(pattern))
    }

    @Test fun generatorHonoursItsOptions() {
        repeat(200) {
            val all = String(VaultPassword.generate(20, true, true, true, true, true))
            assertEquals(20, all.length)
            assertTrue(all.any(Char::isUpperCase) && all.any(Char::isLowerCase) && all.any(Char::isDigit))
            assertTrue(all.any { !it.isLetterOrDigit() } && all.none { it in "Il1O0o" })
            assertTrue(String(VaultPassword.generate(8, false, false, true, false, false)).all(Char::isDigit))
        }
        expect(VaultError.INVALID) { VaultPassword.generate(20, false, false, false, false, false) }
        expect(VaultError.INVALID) { VaultPassword.generate(4, true, true, true, true, false) }
        // Even spread: 64,000 draws over 10 digits.
        val counts = IntArray(10)
        repeat(1_000) { VaultPassword.generate(64, false, false, true, false, false).forEach { counts[it - 48]++ } }
        assertTrue(counts.all { it in 6_000..6_800 })
    }

    private companion object {
        /** The smallest settings a backup may have. */
        val FAST_BACKUP = KdfParams(19_456, 2, 1)
    }
}
