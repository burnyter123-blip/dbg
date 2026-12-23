package dev.gnm.rdbg_app

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.util.UUID
import java.util.concurrent.Executors

/**
 * Files of the operator. Android hands out documents and no paths, but the
 * transfer tools need paths, so files pass through the cache.
 */
class Documents(private val context: Context) {
    private val folder = File(context.cacheDir, "transfers")
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    init {
        // Left over when the process was killed during a transfer.
        worker.execute { folder.deleteRecursively() }
    }

    fun handle(call: MethodCall, result: MethodChannel.Result): Boolean {
        when (call.method) {
            "pickFile" -> pickFile(result)
            "pickDestination" -> pickDestination(call.arguments as String, result)
            "copyIn" -> inBackground(result) { copyIn(call.uri(), call.argument<String>("name")!!) }
            "copyOut" -> inBackground(result) { copyOut(File(call.argument<String>("path")!!), call.uri()) }
            "deleteDocument" -> inBackground(result) { delete(call.uri()) }
            "deleteCopy" -> inBackground(result) { deleteCopy(File(call.arguments as String)) }
            else -> return false
        }
        return true
    }

    private fun MethodCall.uri() = Uri.parse(argument<String>("uri")!!)

    private fun inBackground(result: MethodChannel.Result, work: () -> Any?) = worker.execute {
        try {
            // Flutter cannot carry a Unit.
            val value = work().takeIf { it != Unit }
            main.post { result.success(value) }
        } catch (problem: Exception) {
            // Any app can provide documents, and throw what it likes.
            main.post { result.error("file", problem.message, null) }
        }
    }

    private fun pickFile(result: MethodChannel.Result) {
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
        Host.open(intent) { answer ->
            val uri = answer?.data ?: return@open result.success(null)
            inBackground(result) { describe(uri) }
        }
    }

    private fun describe(uri: Uri): Map<String, Any?> {
        var name: String? = null
        var size: Long? = null
        val columns = arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
        context.contentResolver.query(uri, columns, null, null, null)?.use { row ->
            if (row.moveToFirst()) {
                name = row.getString(0)
                if (!row.isNull(1)) size = row.getLong(1)
            }
        }
        return mapOf("uri" to uri.toString(), "name" to safeName(name ?: "file"), "size" to size)
    }

    private fun pickDestination(name: String, result: MethodChannel.Result) {
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            // Another type would make Android add an ending to the name.
            .setType("application/octet-stream")
            .putExtra(Intent.EXTRA_TITLE, name)
        Host.open(intent) { answer ->
            val uri = answer?.data ?: return@open result.success(null)
            inBackground(result) {
                mapOf("uri" to uri.toString(), "path" to newCopy(safeName(name)).path)
            }
        }
    }

    /** The name comes from another app or from the client and must not leave the folder. */
    private fun safeName(name: String): String {
        val safe = name.map { if (it == '/' || it.isISOControl()) '_' else it }.joinToString("")
        return if (safe.isBlank() || safe == "." || safe == "..") "file" else safe
    }

    private fun newCopy(name: String): File {
        val own = File(folder, UUID.randomUUID().toString())
        if (!own.mkdirs()) throw IOException("There is no room for a temporary copy.")
        return File(own, name)
    }

    private fun copyIn(uri: Uri, name: String): String {
        val copy = newCopy(safeName(name))
        try {
            val input = context.contentResolver.openInputStream(uri) ?: throw FileNotFoundException("The file is gone.")
            input.use { from -> copy.outputStream().use { from.copyTo(it) } }
        } catch (problem: Exception) {
            deleteCopy(copy)
            throw problem
        }
        return copy.path
    }

    private fun copyOut(copy: File, uri: Uri) {
        val output = context.contentResolver.openOutputStream(uri, "wt") ?: throw FileNotFoundException("The destination is gone.")
        output.use { to -> copy.inputStream().use { it.copyTo(to) } }
    }

    private fun delete(uri: Uri) {
        try {
            DocumentsContract.deleteDocument(context.contentResolver, uri)
        } catch (_: UnsupportedOperationException) {
            // The empty document stays: this storage cannot delete.
        }
    }

    private fun deleteCopy(copy: File) {
        val own = copy.parentFile
        if (own?.parentFile == folder) own.deleteRecursively()
    }
}
