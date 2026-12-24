package com.promptaway.android

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import androidx.window.layout.FoldingFeature
import androidx.window.layout.WindowInfoTracker
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
    private val model: AppModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        if (savedInstanceState == null) receive(intent)
        // The one connection to the Mac lives exactly as long as the app is visible.
        lifecycleScope.launch { repeatOnLifecycle(Lifecycle.State.STARTED) { model.stayConnected() } }
        setContent {
            val folds = remember {
                WindowInfoTracker.getOrCreate(this).windowLayoutInfo(this).map { it.displayFeatures.filterIsInstance<FoldingFeature>().firstOrNull() }
            }
            val fold by folds.collectAsStateWithLifecycle(null)
            PromptawayTheme { Root(model, fold) }
        }
    }

    override fun onStart() { super.onStart(); Watch.stop(this) }

    // Also runs when the phone is locked. Folding and turning recreate the screen, which isn't leaving.
    override fun onStop() { super.onStop(); if (!isChangingConfigurations) model.leave() }

    override fun onNewIntent(intent: Intent) { super.onNewIntent(intent); receive(intent) }

    private fun receive(intent: Intent) {
        // From a notification: the session to open, or empty for the list.
        intent.getStringExtra(Watch.SESSION)?.let { model.open(it.ifEmpty { null }); return }
        // Only fills in the pairing screen. The person still has to agree there.
        intent.dataString?.let { PairLink.parse(it) }?.let { model.link = it }
    }
}
