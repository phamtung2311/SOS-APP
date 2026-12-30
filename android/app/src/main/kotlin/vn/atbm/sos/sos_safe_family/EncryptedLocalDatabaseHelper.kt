package vn.atbm.sos.sos_safe_family

import android.content.ContentValues
import android.content.Context
import net.zetetic.database.sqlcipher.SQLiteDatabase

/**
 * Cơ sở dữ liệu SQLite cục bộ được mã hóa (Encrypted Local Database).
 *
 * Nguyên tắc ATBM (MASVS-STORAGE):
 * - Toàn bộ dữ liệu nghiệp vụ nhạy cảm (lịch sử SOS, tọa độ GPS cache, nhật ký bảo mật)
 *   đều được mã hóa AES-256-GCM bằng khóa DEK 256-bit bảo vệ bởi Android Keystore
 *   TRƯỚC KHI ghi vào cột `encrypted_blob`.
 * - Trong tệp SQLite vật lý không bao giờ tồn tại tọa độ, nội dung SOS hay nhật ký plaintext.
 * - Hỗ trợ cô lập và xóa sạch dữ liệu theo từng `owner_uid` khi đăng xuất.
 */
class EncryptedLocalDatabaseHelper(context: Context) : java.io.Closeable {
    private val store = CipherStore(context.applicationContext, ::createSchema)
    private val writableDatabase get() = store.database()
    private val readableDatabase get() = writableDatabase
    @Synchronized override fun close() = store.close()

    companion object {
        const val DB_NAME = "sos_safe_family_encrypted.db"
        const val DB_VERSION = 1

        internal val ALLOWED_TABLES = setOf(
            "encrypted_sos_history",
            "encrypted_location_cache",
            "encrypted_security_logs"
        )
    }

    private fun createSchema(db: SQLiteDatabase) {
        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS encrypted_sos_history (
                record_id TEXT PRIMARY KEY,
                owner_uid TEXT NOT NULL,
                encrypted_blob TEXT NOT NULL,
                updated_at INTEGER NOT NULL
            )
            """.trimIndent()
        )
        db.execSQL(
            "CREATE INDEX IF NOT EXISTS idx_enc_sos_owner ON encrypted_sos_history(owner_uid, updated_at DESC)"
        )

        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS encrypted_location_cache (
                record_id TEXT PRIMARY KEY,
                owner_uid TEXT NOT NULL,
                encrypted_blob TEXT NOT NULL,
                updated_at INTEGER NOT NULL
            )
            """.trimIndent()
        )
        db.execSQL(
            "CREATE INDEX IF NOT EXISTS idx_enc_loc_owner ON encrypted_location_cache(owner_uid, updated_at DESC)"
        )

        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS encrypted_security_logs (
                record_id TEXT PRIMARY KEY,
                owner_uid TEXT NOT NULL,
                encrypted_blob TEXT NOT NULL,
                updated_at INTEGER NOT NULL
            )
            """.trimIndent()
        )
        db.execSQL(
            "CREATE INDEX IF NOT EXISTS idx_enc_log_owner ON encrypted_security_logs(owner_uid, updated_at DESC)"
        )
    }

    private fun validateTable(table: String): String {
        require(ALLOWED_TABLES.contains(table)) {
            "Unsupported encrypted local table: $table"
        }
        return table
    }

    @Synchronized fun upsertRecord(
        table: String,
        recordId: String,
        ownerUid: String,
        encryptedBlob: String,
        updatedAt: Long
    ) {
        val safeTable = validateTable(table)
        val values = ContentValues().apply {
            put("record_id", recordId)
            put("owner_uid", ownerUid)
            put("encrypted_blob", encryptedBlob)
            put("updated_at", updatedAt)
        }
        check(writableDatabase.insertWithOnConflict(
            safeTable,
            null,
            values,
            SQLiteDatabase.CONFLICT_REPLACE
        ) != -1L)
    }

    @Synchronized fun queryRecords(
        table: String,
        ownerUid: String,
        limit: Int = 100
    ): List<Map<String, Any>> {
        val safeTable = validateTable(table)
        val safeLimit = limit.coerceIn(1, 500).toString()
        val result = mutableListOf<Map<String, Any>>()

        readableDatabase.query(
            safeTable,
            arrayOf("record_id", "owner_uid", "encrypted_blob", "updated_at"),
            "owner_uid = ?",
            arrayOf(ownerUid),
            null,
            null,
            "updated_at DESC",
            safeLimit
        ).use { cursor ->
            while (cursor.moveToNext()) {
                result.add(
                    mapOf(
                        "recordId" to cursor.getString(0),
                        "ownerUid" to cursor.getString(1),
                        "encryptedBlob" to cursor.getString(2),
                        "updatedAt" to cursor.getLong(3)
                    )
                )
            }
        }
        return result
    }

    @Synchronized fun getRawBlob(table: String, recordId: String): String? {
        val safeTable = validateTable(table)
        readableDatabase.query(
            safeTable,
            arrayOf("encrypted_blob"),
            "record_id = ?",
            arrayOf(recordId),
            null,
            null,
            null,
            "1"
        ).use { cursor ->
            return if (cursor.moveToFirst()) cursor.getString(0) else null
        }
    }

    @Synchronized fun deleteOwnerData(ownerUid: String): Int {
        var total = 0
        for (table in ALLOWED_TABLES) {
            total += writableDatabase.delete(table, "owner_uid = ?", arrayOf(ownerUid))
        }
        return total
    }

    @Synchronized fun wipeAll() {
        for (table in ALLOWED_TABLES) {
            writableDatabase.delete(table, null, null)
        }
    }

    @Synchronized fun getStats(context: Context): Map<String, Any> {
        val counts = mutableMapOf<String, Int>()
        for (table in ALLOWED_TABLES) {
            readableDatabase.rawQuery("SELECT COUNT(*) FROM $table").use { cursor ->
                counts[table] = if (cursor.moveToFirst()) cursor.getInt(0) else 0
            }
        }
        val dbFile = context.getDatabasePath(DB_NAME)
        return mapOf(
            "databaseName" to DB_NAME,
            "encryption" to "SQLCipher + AES-256-GCM (Android Keystore)",
            "fileExists" to dbFile.exists(),
            "fileSizeBytes" to (if (dbFile.exists()) dbFile.length() else 0L),
            "tableCounts" to counts
        )
    }
}
