/*
 * The Kotlin half of the iOS app: everything Compose draws, packaged as the
 * static BitChordKit framework that iosApp/ (the Xcode project) links and
 * hosts. Linking needs macOS; on Linux these targets are configured and skipped.
 */
plugins {
    id("org.jetbrains.kotlin.multiplatform")
    id("org.jetbrains.compose")
    id("org.jetbrains.kotlin.plugin.compose")
}

kotlin {
    listOf(iosArm64(), iosSimulatorArm64()).forEach { target ->
        target.binaries.framework {
            baseName = "BitChordKit"
            isStatic = true
        }
    }

    applyDefaultHierarchyTemplate()

    sourceSets {
        iosMain.dependencies {
            implementation(project(":sharedUi"))
        }
    }
}
