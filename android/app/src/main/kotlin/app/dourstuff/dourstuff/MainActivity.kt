package app.dourstuff.dourstuff

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.widget.Toast
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    /** Shared text the app has not read yet. */
    private var shared: Map<String, String?>? = null
    private var shares: MethodChannel? = null

    /** A document being created: where to report and what to write. */
    private var saving: Pair<MethodChannel.Result, String>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        // A recreated or reopened activity still holds the intent it was
        // first started with, which was already served.
        val again = Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY
        if (savedInstanceState == null && (intent?.flags ?: 0) and again == 0) {
            keepShared(intent)
        } else if (intent?.action?.startsWith("SELECT_") == true) {
            // The notification plugin reads its intent again too, and a snooze
            // would run a second time. A new tap comes through onNewIntent.
            intent = Intent(Intent.ACTION_MAIN)
        }
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (keepShared(intent)) shares?.invokeMethod("shared", null)
    }

    private fun keepShared(intent: Intent?): Boolean {
        if (intent?.action != ACTION_ADD) return false
        val text = intent.getStringExtra(EXTRA_TEXT) ?: return false
        shared = mapOf("text" to text, "subject" to intent.getStringExtra(EXTRA_SUBJECT))
        return true
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        val records = CredentialRecords(applicationContext)
        MethodChannel(messenger, "app.dourstuff/credential-record/v1",
            io.flutter.plugin.common.StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()).setMethodCallHandler { call, result ->
            if (call.method != "seal" && call.method != "open") {
                result.notImplemented()
            } else {
                try {
                    val context = requireNotNull(call.argument<ByteArray>("context"))
                    val data = requireNotNull(call.argument<ByteArray>("data"))
                    result.success(records.transform(call.method == "seal", context, data))
                } catch (_: Exception) {
                    result.error("unavailable", null, null)
                }
            }
        }
        shares = MethodChannel(messenger, "app.dourstuff/share/v1").apply {
            setMethodCallHandler { call, result ->
                if (call.method == "take") {
                    result.success(shared)
                    shared = null
                } else {
                    result.notImplemented()
                }
            }
        }
        MethodChannel(messenger, "app.dourstuff/document/v1").setMethodCallHandler { call, result ->
            val name = call.argument<String>("name")
            val text = call.argument<String>("text")
            if (call.method != "create" || name == null || text == null) {
                result.notImplemented()
            } else if (saving != null) {
                result.error("busy", null, null)
            } else {
                saving = result to text
                try {
                    @Suppress("DEPRECATION")
                    startActivityForResult(
                        Intent(Intent.ACTION_CREATE_DOCUMENT)
                            .addCategory(Intent.CATEGORY_OPENABLE)
                            .setType("application/json")
                            .putExtra(Intent.EXTRA_TITLE, name),
                        CREATE_DOCUMENT,
                    )
                } catch (_: ActivityNotFoundException) {
                    saving = null
                    result.error("unavailable", null, null)
                }
            }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != CREATE_DOCUMENT) {
            @Suppress("DEPRECATION")
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val uri = data?.data
        val waiting = saving
        if (waiting == null) {
            // The app was closed while the picker was open, and the text to
            // write went with it.
            if (resultCode == Activity.RESULT_OK && uri != null) {
                thread { deleteIfNew(uri, size(uri)) }
                Toast.makeText(this, R.string.backup_not_saved, Toast.LENGTH_LONG).show()
            }
            return
        }
        val (result, text) = waiting
        saving = null
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        // The chosen place can be a slow or remote provider.
        thread {
            val before = size(uri)
            val name = try {
                write(uri, text)
            } catch (_: Exception) {
                deleteIfNew(uri, before)
                null
            }
            runOnUiThread {
                if (name == null) result.error("unwritten", null, null) else result.success(name)
            }
        }
    }

    /** The size of a document in bytes, or null when it is not known. */
    private fun size(uri: Uri): Long? = try {
        contentResolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)?.use {
            if (it.moveToFirst() && !it.isNull(0)) it.getLong(0) else null
        }
    } catch (_: Exception) {
        null
    }

    /**
     * Removes a document that was empty [before], so it was just created and
     * holds at most part of a backup. The user can also have picked an older
     * backup to overwrite, which must not be deleted; nor when unsure.
     */
    private fun deleteIfNew(uri: Uri, before: Long?) {
        if (before != 0L) return
        try {
            DocumentsContract.deleteDocument(contentResolver, uri)
        } catch (_: Exception) {
        }
    }

    /** Writes the document and returns the name to show for it. */
    private fun write(uri: Uri, text: String): String {
        requireNotNull(contentResolver.openOutputStream(uri, "wt")).use {
            it.write(text.toByteArray(Charsets.UTF_8))
        }
        return try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { if (it.moveToFirst()) it.getString(0) else null }
        } catch (_: Exception) {
            null
        } ?: "The chosen file"
    }

    companion object {
        const val ACTION_ADD = "app.dourstuff.action.ADD"
        const val EXTRA_TEXT = "app.dourstuff.extra.TEXT"
        const val EXTRA_SUBJECT = "app.dourstuff.extra.SUBJECT"
        private const val CREATE_DOCUMENT = 0x5d1
    }
}
