package com.techbysh.cliply.vault

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteDatabaseCorruptException
import android.database.sqlite.SQLiteException
import java.io.File

/**
 * Keeps the vault in its own SQLite file in the no-backup folder, which Android leaves out of
 * cloud backup and device transfer.
 */
class SqliteVaultStorage(context: Context) : VaultStorage {
    private val folder: File = context.noBackupFilesDir
    private val file = File(folder, "vault.db")
    private val next = File(folder, "vault-next.db")
    private var db: Database? = null

    override fun exists() = file.exists()

    override fun open(): VaultDb = db ?: guarded {
        if (!file.exists()) fail(VaultError.MISSING)
        val sqlite = connect(file, create = false)
        try {
            val version = sqlite.version
            if (version > FORMAT) fail(VaultError.NEWER)
            if (version != FORMAT) fail(VaultError.DAMAGED)
            sqlite.rawQuery("PRAGMA quick_check(1)", null).use {
                if (!it.moveToFirst() || it.getString(0) != "ok") fail(VaultError.DAMAGED)
            }
        } catch (e: Throwable) {
            sqlite.close()
            throw e
        }
        Database(sqlite).also { db = it }
    }

    override fun replace(write: (VaultDb) -> Unit) = guarded {
        remove(next) // Left behind if the app was closed while building one.
        try {
            connect(next, create = true).use { sqlite ->
                sqlite.execSQL("CREATE TABLE meta (key TEXT PRIMARY KEY NOT NULL, value BLOB NOT NULL)")
                sqlite.execSQL("CREATE TABLE idx (part INTEGER PRIMARY KEY NOT NULL, data BLOB NOT NULL)")
                sqlite.execSQL("CREATE TABLE items (id TEXT PRIMARY KEY NOT NULL, revision INTEGER NOT NULL, data BLOB NOT NULL)")
                sqlite.version = FORMAT
                write(Database(sqlite))
            }
            close()
            // A journal belonging to the old file must never be applied to the new one.
            File(file.path + "-journal").delete()
            if (!next.renameTo(file)) fail(VaultError.STORAGE)
        } catch (e: Throwable) {
            remove(next)
            throw e
        }
    }

    override fun destroy() {
        close()
        remove(next)
        remove(file)
        if (file.exists()) fail(VaultError.STORAGE)
    }

    fun close() {
        db?.sqlite?.close()
        db = null
    }

    private fun remove(target: File) = SQLiteDatabase.deleteDatabase(target)

    private fun connect(target: File, create: Boolean): SQLiteDatabase {
        val flags = SQLiteDatabase.OPEN_READWRITE or SQLiteDatabase.NO_LOCALIZED_COLLATORS or
            (if (create) SQLiteDatabase.CREATE_IF_NECESSARY else 0)
        // Android's default handler deletes a database it considers corrupt. This one keeps it.
        val sqlite = SQLiteDatabase.openDatabase(target.path, null, flags) { }
        for (pragma in listOf("journal_mode=DELETE", "synchronous=FULL", "secure_delete=ON", "temp_store=MEMORY")) {
            sqlite.rawQuery("PRAGMA $pragma", null).use { it.moveToFirst() }
        }
        return sqlite
    }

    private class Database(val sqlite: SQLiteDatabase) : VaultDb {
        override fun meta(key: String): ByteArray? = guarded {
            sqlite.rawQuery("SELECT value FROM meta WHERE key = ?", arrayOf(key)).use {
                if (it.moveToFirst()) it.getBlob(0) else null
            }
        }

        override fun putMeta(key: String, value: ByteArray?): Unit = guarded {
            if (value == null) {
                sqlite.delete("meta", "key = ?", arrayOf(key))
            } else {
                put("meta", ContentValues().apply { put("key", key); put("value", value) })
            }
        }

        // In parts, because Android can't read a row much larger than 1 MB.
        override fun index(): ByteArray? = guarded {
            val parts = mutableListOf<ByteArray>()
            while (true) {
                val part = sqlite.rawQuery("SELECT data FROM idx WHERE part = ${parts.size}", null)
                    .use { if (it.moveToFirst()) it.getBlob(0) else null } ?: break
                parts += part
            }
            if (parts.isEmpty()) return null
            val whole = ByteArray(parts.sumOf { it.size })
            var at = 0
            for (part in parts) {
                part.copyInto(whole, at)
                at += part.size
            }
            whole
        }

        override fun putIndex(sealed: ByteArray) = guarded {
            sqlite.delete("idx", null, null)
            for (part in 0..(sealed.size - 1) / PART_BYTES) {
                val from = part * PART_BYTES
                val data = sealed.copyOfRange(from, minOf(from + PART_BYTES, sealed.size))
                put("idx", ContentValues().apply { put("part", part); put("data", data) })
            }
        }

        override fun revisions(): Map<String, Long> = guarded {
            sqlite.rawQuery("SELECT id, revision FROM items ORDER BY id", null).use {
                buildMap { while (it.moveToNext()) put(it.getString(0), it.getLong(1)) }
            }
        }

        override fun itemBytes(): Long = guarded {
            sqlite.rawQuery("SELECT TOTAL(LENGTH(data)) FROM items", null).use {
                if (it.moveToFirst()) it.getLong(0) else 0
            }
        }

        override fun item(id: String): StoredItem? = guarded {
            sqlite.rawQuery("SELECT revision, data FROM items WHERE id = ?", arrayOf(id)).use {
                if (it.moveToFirst()) StoredItem(id, it.getLong(0), it.getBlob(1)) else null
            }
        }

        override fun putItem(item: StoredItem) = guarded {
            put("items", ContentValues().apply {
                put("id", item.id)
                put("revision", item.revision)
                put("data", item.sealed)
            })
        }

        override fun deleteItem(id: String) = guarded {
            sqlite.delete("items", "id = ?", arrayOf(id))
            Unit
        }

        override fun <T> transaction(block: () -> T): T = guarded {
            sqlite.beginTransaction()
            try {
                block().also { sqlite.setTransactionSuccessful() }
            } finally {
                sqlite.endTransaction()
            }
        }

        private fun put(table: String, values: ContentValues) {
            sqlite.insertWithOnConflict(table, null, values, SQLiteDatabase.CONFLICT_REPLACE)
                .let { if (it == -1L) fail(VaultError.STORAGE) }
        }
    }

    private companion object {
        const val FORMAT = 1
        const val PART_BYTES = 512 * 1024

        /** Turns Android's exceptions, whose messages can quote data, into plain reasons. */
        inline fun <T> guarded(block: () -> T): T = try {
            block()
        } catch (_: SQLiteDatabaseCorruptException) {
            fail(VaultError.DAMAGED)
        } catch (e: SQLiteException) {
            fail(if (e.message.orEmpty().contains("code 26")) VaultError.DAMAGED else VaultError.STORAGE)
        }
    }
}
