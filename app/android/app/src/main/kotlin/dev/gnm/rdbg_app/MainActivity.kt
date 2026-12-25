package dev.gnm.rdbg_app

import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.view.View
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun provideFlutterEngine(context: Context): FlutterEngine = Host.engine(context)

    override fun onCreate(savedInstanceState: Bundle?) {
        Host.activity = this
        super.onCreate(savedInstanceState)
        findViewById<View>(FLUTTER_VIEW_ID)?.defaultFocusHighlightEnabled = false
        Host.opened(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        Host.opened(intent)
    }

    override fun onStart() {
        super.onStart()
        ConnectionService.update(this)
    }

    override fun onDestroy() {
        super.onDestroy()
        if (Host.activity === this) Host.activity = null
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        Host.answered(requestCode, null)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        Host.answered(requestCode, data?.takeIf { resultCode == RESULT_OK })
    }
}
