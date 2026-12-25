package com.askodox.askodox

import android.app.Activity
import android.content.Context
import android.os.Bundle
import android.os.CancellationSignal
import android.os.ParcelFileDescriptor
import android.print.PageRange
import android.print.PrintAttributes
import android.print.PrintDocumentAdapter
import android.print.PrintDocumentInfo
import android.print.PrintManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.FileOutputStream

/**
 * The phone's own print window (owner 2026-12-25: "whichever printer they connect, the print fits that printer").
 * Android tells the paper the chosen printer has; Dart lays the same content out again for exactly that paper
 * ("layout" -> PDF bytes), each time the printer or the paper changes. Nothing is printed before the person taps Print.
 */
object AskodoxSystemPrint {
    private const val CHANNEL = "com.askodox.app/print"

    fun register(activity: Activity, messenger: BinaryMessenger) {
        val channel = MethodChannel(messenger, CHANNEL)
        channel.setMethodCallHandler { call, result ->
            if (call.method != "print") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            try {
                val name = call.argument<String>("name") ?: "ASKODOX"
                val manager = activity.getSystemService(Context.PRINT_SERVICE) as? PrintManager
                if (manager == null) {
                    result.success(false)
                } else {
                    manager.print(name, Papers(channel, name), PrintAttributes.Builder().build())
                    result.success(true)
                }
            } catch (e: Exception) {
                result.error("print_failed", e.message, null)
            }
        }
    }

    private class Papers(private val channel: MethodChannel, private val name: String) : PrintDocumentAdapter() {
        private var pdf: ByteArray? = null

        // Called on the main thread, where the Flutter channel must be used too.
        override fun onLayout(
            oldAttributes: PrintAttributes?,
            newAttributes: PrintAttributes,
            cancellationSignal: CancellationSignal?,
            callback: LayoutResultCallback,
            extras: Bundle?,
        ) {
            val paper = newAttributes.mediaSize ?: PrintAttributes.MediaSize.ISO_A4
            channel.invokeMethod(
                "layout",
                mapOf("width" to paper.widthMils, "height" to paper.heightMils),
                object : MethodChannel.Result {
                    override fun success(result: Any?) {
                        if (cancellationSignal?.isCanceled == true) {
                            callback.onLayoutCancelled()
                            return
                        }
                        val bytes = result as? ByteArray
                        if (bytes == null) {
                            callback.onLayoutFailed(null)
                            return
                        }
                        pdf = bytes
                        val info = PrintDocumentInfo.Builder("$name.pdf")
                            .setContentType(PrintDocumentInfo.CONTENT_TYPE_DOCUMENT)
                            .setPageCount(PrintDocumentInfo.PAGE_COUNT_UNKNOWN)
                            .build()
                        callback.onLayoutFinished(info, oldAttributes != newAttributes)
                    }

                    override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) =
                        callback.onLayoutFailed(errorMessage)

                    override fun notImplemented() = callback.onLayoutFailed(null)
                },
            )
        }

        override fun onWrite(
            pages: Array<out PageRange>?,
            destination: ParcelFileDescriptor,
            cancellationSignal: CancellationSignal?,
            callback: WriteResultCallback,
        ) {
            try {
                FileOutputStream(destination.fileDescriptor).use { it.write(pdf ?: ByteArray(0)) }
                callback.onWriteFinished(arrayOf(PageRange.ALL_PAGES))
            } catch (e: Exception) {
                callback.onWriteFailed(e.message)
            }
        }
    }
}
