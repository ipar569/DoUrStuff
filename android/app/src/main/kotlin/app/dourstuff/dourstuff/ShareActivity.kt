package app.dourstuff.dourstuff

import android.app.Activity
import android.content.Intent
import android.os.Bundle

/**
 * Receives text shared from another app and passes it to the app's one task.
 * A shared intent sent straight to MainActivity would open a second copy of
 * the app, with its own database connections, inside the sharing app's task.
 */
class ShareActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val text = intent?.takeIf { it.action == Intent.ACTION_SEND }
            ?.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
        if (savedInstanceState == null && !text.isNullOrBlank()) {
            startActivity(
                Intent(this, MainActivity::class.java)
                    .setAction(MainActivity.ACTION_ADD)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                    .putExtra(MainActivity.EXTRA_TEXT, cut(text, MAX_TEXT))
                    .putExtra(
                        MainActivity.EXTRA_SUBJECT,
                        intent.getStringExtra(Intent.EXTRA_SUBJECT)?.let { cut(it, MAX_SUBJECT) },
                    ),
            )
        }
        finish()
    }

    /** Never leaves half of a surrogate pair at the end. */
    private fun cut(value: String, max: Int): String =
        if (value.length <= max) value
        else value.substring(0, if (value[max - 1].isHighSurrogate()) max - 1 else max)

    private companion object {
        const val MAX_TEXT = 100_000
        const val MAX_SUBJECT = 1_000
    }
}
