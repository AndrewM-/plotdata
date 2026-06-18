allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

// ---------------------------------------------------------------------------
// Build output on NTFS (see docs/prompts notes / project memory).
//
// The project source tree lives on an exFAT volume (E:). exFAT has no
// journaling, and Gradle's parallel JNI-merge writes (mergeDebugJniLibFolders)
// intermittently corrupt directory entries there, producing undeletable
// "Access is denied" folders that break every subsequent build.
//
// Fix: build ALL Gradle intermediates on an NTFS drive (C:), then copy only the
// final APK back to the exFAT path the Flutter tool hard-codes as the APK
// location: <flutterProjectDir>/build/app/outputs/flutter-apk/. The copy-back
// is a single sequential file write, which exFAT handles reliably — only the
// heavy parallel intermediate writes were the problem.
//
// To relocate the build elsewhere, change ntfsBuildRoot. It must be on a
// journaled filesystem (NTFS).
// ---------------------------------------------------------------------------
val ntfsBuildRoot: java.io.File = java.io.File("C:/FlutterBuild/plotdata")
rootProject.layout.buildDirectory.set(ntfsBuildRoot)

subprojects {
    layout.buildDirectory.set(java.io.File(ntfsBuildRoot, name))
}
subprojects {
    project.evaluationDependsOn(":app")
}

// Flutter searches for the APK under <flutterProjectDir>/build/app/outputs/
// flutter-apk. rootProject.projectDir is <flutterProjectDir>/android, so the
// expected dir is one level up.
val flutterExpectedApkDir: java.io.File =
    java.io.File(rootProject.projectDir.parentFile, "build/app/outputs/flutter-apk")
val builtApkDir: java.io.File = java.io.File(ntfsBuildRoot, "app/outputs/flutter-apk")

gradle.projectsEvaluated {
    val appProject = rootProject.project(":app")
    val copyApkToExfat = appProject.tasks.register<Copy>("copyApkToExfat") {
        from(builtApkDir)
        into(flutterExpectedApkDir)
    }
    // Run the copy after any assemble<Variant> so the Flutter-produced
    // flutter-apk already exists on the NTFS side.
    appProject.tasks.matching { it.name.startsWith("assemble") }.configureEach {
        finalizedBy(copyApkToExfat)
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
