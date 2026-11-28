package io.github.burugou05.folio

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.windowsizeclass.ExperimentalMaterial3WindowSizeClassApi
import androidx.compose.material3.windowsizeclass.WindowWidthSizeClass
import androidx.compose.material3.windowsizeclass.calculateWindowSizeClass
import androidx.compose.ui.Modifier
import io.github.burugou05.folio.ui.FolioViewModel
import io.github.burugou05.folio.ui.screens.ArtworkViewerScreen
import io.github.burugou05.folio.ui.screens.GoogleSyncSheet
import io.github.burugou05.folio.ui.screens.ImportArtworkSheet
import io.github.burugou05.folio.ui.screens.LibraryScreen
import io.github.burugou05.folio.ui.screens.XLinkImportSheet
import io.github.burugou05.folio.ui.theme.FolioTheme

class MainActivity : ComponentActivity() {

    private val viewModel: FolioViewModel by viewModels()

    @OptIn(ExperimentalMaterial3WindowSizeClassApi::class)
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        viewModel.handleIncomingIntent(intent)

        setContent {
            val windowSizeClass = calculateWindowSizeClass(this)
            val isExpandedWidth = windowSizeClass.widthSizeClass == WindowWidthSizeClass.Expanded

            FolioTheme {
                Surface(
                    modifier = Modifier.fillMaxSize(),
                    color = MaterialTheme.colorScheme.background
                ) {
                    BackHandler(enabled = viewModel.selectedArtworkId != null || viewModel.canGoBack) {
                        viewModel.goBack()
                    }

                    val selected = viewModel.selectedArtwork
                    if (selected != null) {
                        ArtworkViewerScreen(
                            viewModel = viewModel,
                            artwork = selected,
                            isExpandedWidth = isExpandedWidth,
                            onBack = { viewModel.closeArtwork() }
                        )
                    } else {
                        LibraryScreen(
                            viewModel = viewModel,
                            isExpandedWidth = isExpandedWidth
                        )
                    }

                    viewModel.pendingImport?.let { payload ->
                        ImportArtworkSheet(
                            viewModel = viewModel,
                            payload = payload,
                            onDismiss = { viewModel.clearPendingImport() }
                        )
                    }

                    if (viewModel.isXLinkSheetVisible) {
                        XLinkImportSheet(
                            viewModel = viewModel,
                            onDismiss = {
                                viewModel.isXLinkSheetVisible = false
                                viewModel.prefilledXInput = ""
                            }
                        )
                    }

                    if (viewModel.isSyncSheetVisible) {
                        GoogleSyncSheet(
                            viewModel = viewModel,
                            onDismiss = { viewModel.isSyncSheetVisible = false }
                        )
                    }

                    viewModel.errorMessage?.let { msg ->
                        AlertDialog(
                            onDismissRequest = { viewModel.errorMessage = null },
                            title = { Text("エラー") },
                            text = { Text(msg) },
                            confirmButton = {
                                TextButton(onClick = { viewModel.errorMessage = null }) {
                                    Text("OK")
                                }
                            }
                        )
                    }
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        viewModel.handleIncomingIntent(intent)
    }
}
