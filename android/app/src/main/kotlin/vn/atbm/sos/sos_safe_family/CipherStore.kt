package vn.atbm.sos.sos_safe_family

import android.content.Context
import android.database.sqlite.SQLiteDatabase as LegacyDb
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.system.Os
import android.util.AtomicFile
import net.zetetic.database.sqlcipher.SQLiteDatabase as CipherDb
import java.io.File
import java.security.KeyStore
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** One independent random database password per installation. Never export the wrapping key. */
internal class CipherStore(private val context: Context, private val createSchema: (CipherDb) -> Unit) {
    companion object {
        private const val ALIAS = "sos_sqlcipher_wrap_v1"
        private val initLock = Any()
        private val header = "SQLite format 3\u0000".toByteArray()
        private val tables = EncryptedLocalDatabaseHelper.ALLOWED_TABLES
        private const val version = EncryptedLocalDatabaseHelper.DB_VERSION
    }

    private val file = context.getDatabasePath(EncryptedLocalDatabaseHelper.DB_NAME)
    private val envelope = AtomicFile(File(context.noBackupFilesDir, "sos_sqlcipher_v1.wrap"))
    private var handle: CipherDb? = null
    private var password: ByteArray? = null
    private var closed = false

    private fun unlock(allowNew: Boolean): ByteArray {
        val keys = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val key = keys.getKey(ALIAS, null) as? SecretKey
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        val aad = (context.packageName + ":" + file.name + ":v1").toByteArray()
        if (envelope.baseFile.exists()) {
            val bytes = envelope.readFully()
            check(bytes.size == 12 + 32 + 16)
            cipher.init(Cipher.DECRYPT_MODE, checkNotNull(key), GCMParameterSpec(128, bytes, 0, 12))
            cipher.updateAAD(aad)
            return cipher.doFinal(bytes, 12, bytes.size - 12)
        }
        check(allowNew) // Missing key for an existing encrypted file is never a fresh install.
        val wrappingKey = key ?: KeyGenerator.getInstance("AES", "AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256).build())
            generateKey()
        }
        cipher.init(Cipher.ENCRYPT_MODE, wrappingKey)
        cipher.updateAAD(aad)
        val fresh = ByteArray(32).also { SecureRandom().nextBytes(it) }
        try {
            check(cipher.iv.size == 12)
            val wrapped = cipher.iv + cipher.doFinal(fresh)
            val out = envelope.startWrite()
            try {
                out.write(wrapped)
                envelope.finishWrite(out)
            } catch (t: Throwable) {
                envelope.failWrite(out)
                throw t
            }
            check(envelope.readFully().contentEquals(wrapped))
        } finally {
            fresh.fill(0)
        }
        return unlock(false)
    }

    fun database(): CipherDb {
        check(!closed)
        handle?.let { return it }
        return synchronized(initLock) {
            System.loadLibrary("sqlcipher")
            val legacy = file.exists() && file.inputStream().use {
                val prefix = ByteArray(header.size)
                it.read(prefix) == prefix.size && prefix.contentEquals(header)
            }
            val initialize = !file.exists() || legacy
            val pass = unlock(initialize)
            try {
                if (initialize) install(pass, legacy)
                val db = open(file, pass, false)
                try {
                    check(db.version == version)
                    handle = db
                    password = pass // SQLCipher keeps this array for any additional connections.
                    db
                } catch (t: Throwable) {
                    db.close()
                    throw t
                }
            } catch (t: Throwable) {
                pass.fill(0)
                throw t
            }
        }
    }

    private fun open(path: File, pass: ByteArray, create: Boolean): CipherDb =
        CipherDb.openDatabase(path.path, pass, null,
            if (create) CipherDb.CREATE_IF_NECESSARY else CipherDb.OPEN_READWRITE,
            { _, error -> throw error }, null) // Never delete a corrupt or inaccessible DB.

    // Build and verify beside the original. A crash leaves either the original or
    // a complete encrypted file. Only the disposable staging file may be discarded.
    private fun install(pass: ByteArray, legacy: Boolean) {
        val tmp = File(file.path + ".cipher-tmp")
        check(file.parentFile!!.isDirectory || file.parentFile!!.mkdirs())
        // A killed migration may leave only the sidecar. Never reuse any of it.
        for (suffix in listOf("", "-wal", "-shm", "-journal")) {
            val disposable = File(tmp.path + suffix)
            if (disposable.exists()) check(disposable.delete())
        }
        val source = if (legacy) LegacyDb.openDatabase(file.path, null, LegacyDb.OPEN_READWRITE,
            { error("Legacy database damaged") }) else null
        source.use { old ->
            if (old != null) {
                check(old.version == version)
                old.rawQuery("PRAGMA journal_mode=DELETE", null).use {
                    check(it.moveToFirst() && it.getString(0).equals("delete", true))
                }
                old.rawQuery("PRAGMA integrity_check", null).use {
                    check(it.moveToFirst() && it.getString(0) == "ok")
                }
                old.rawQuery("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'", null).use {
                    val found = mutableSetOf<String>()
                    while (it.moveToNext()) found += it.getString(0)
                    check(found - "android_metadata" == tables)
                }
                for (table in tables) {
                    old.rawQuery("PRAGMA table_info($table)", null).use {
                        val columns = mutableSetOf<String>()
                        while (it.moveToNext()) columns += it.getString(1)
                        check(columns == setOf("record_id", "owner_uid", "encrypted_blob", "updated_at"))
                    }
                }
            }
            open(tmp, pass, true).use { dest ->
                dest.beginTransaction()
                try {
                    createSchema(dest)
                    dest.version = version
                    if (old != null) for (table in tables) {
                        old.rawQuery("SELECT record_id,owner_uid,encrypted_blob,updated_at FROM $table", null).use {
                            while (it.moveToNext()) {
                                check(!it.isNull(0))
                                dest.execSQL("INSERT INTO $table VALUES(?,?,?,?)",
                                    arrayOf(it.getString(0), it.getString(1), it.getString(2), it.getLong(3)))
                            }
                        }
                    }
                    dest.setTransactionSuccessful()
                } finally {
                    dest.endTransaction()
                }
            }
            open(tmp, pass, false).use { dest ->
                check(dest.version == version)
                dest.rawQuery("PRAGMA cipher_version").use { check(it.moveToFirst() && it.getString(0).isNotBlank()) }
                dest.rawQuery("PRAGMA integrity_check").use { check(it.moveToFirst() && it.getString(0) == "ok") }
                if (old != null) for (table in tables) {
                    val sql = "SELECT record_id,owner_uid,encrypted_blob,updated_at FROM $table ORDER BY record_id"
                    old.rawQuery(sql, null).use { before ->
                        dest.rawQuery(sql).use { after ->
                            while (before.moveToNext()) {
                                check(after.moveToNext())
                                for (i in 0..3) check(before.getString(i) == after.getString(i))
                            }
                            check(!after.moveToNext())
                        }
                    }
                }
            }
        }
        for (path in listOf(file, tmp)) for (suffix in listOf("-wal", "-shm", "-journal")) {
            check(!File(path.path + suffix).exists())
        }
        Os.rename(tmp.path, file.path)
    }

    fun close() {
        closed = true
        handle?.close()
        handle = null
        password?.fill(0)
        password = null
    }
}
