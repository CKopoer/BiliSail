allprojects {
    repositories {
        // Flutter's Gradle plugin adds the engine repository. A 429 from an
        // unrelated repository can stop resolution before Gradle reaches it.
        google { content { excludeGroup("io.flutter") } }
        mavenCentral { content { excludeGroup("io.flutter") } }
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}


subprojects {
    project.evaluationDependsOn(":app")
}

apply(from = "patches/media_kit/first-frame.gradle")
apply(from = "patches/audio_service/apply.gradle")

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
