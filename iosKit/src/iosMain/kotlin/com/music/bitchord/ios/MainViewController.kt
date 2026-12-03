package com.music.bitchord.ios

import androidx.compose.ui.window.ComposeUIViewController
import platform.UIKit.UIViewController

/** The app's root view controller, called from iosApp/iosApp/ContentView.swift. */
@Suppress("FunctionName", "unused")
fun MainViewController(): UIViewController = ComposeUIViewController { BitChordIosApp() }
