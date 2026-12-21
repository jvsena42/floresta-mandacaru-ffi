// Packages dist/ (from scripts/build-android.sh) as an Android library:
//   jniLibs/<abi>/libflorestad_ffi.so + the UniFFI Kotlin bindings + R8 rules.
//
//   ./gradlew publishReleasePublicationToDistRepository -PffiVersion=0.1.0
//       Maven layout in build/maven-repo (what the release uploads)
//   ./gradlew publishToMavenLocal -PffiVersion=0.1.0-local
//       for app development against a local build
plugins {
    id("com.android.library") version "9.5.3"
    `maven-publish`
}

group = "io.github.jvsena42"
version = providers.gradleProperty("ffiVersion").getOrElse("0.0.0-SNAPSHOT")

val dist = layout.projectDirectory.dir("../dist")

android {
    namespace = "com.florestad"
    compileSdk = 36

    defaultConfig {
        // The libraries are built against API 29 (scripts/build-android.sh).
        minSdk = 29
        consumerProguardFiles("consumer-rules.pro")
    }

    sourceSets["main"].apply {
        jniLibs.directories.add(dist.dir("jniLibs").asFile.path)
        kotlin.directories.add(dist.dir("kotlin").asFile.path)
    }

    // The .so files are already stripped, and their SHA-256 is published:
    // don't let the build touch them.
    packaging {
        jniLibs.keepDebugSymbols += "**/libflorestad_ffi.so"
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    publishing {
        singleVariant("release") {
            withSourcesJar()
        }
    }
}

dependencies {
    // Apps declare JNA themselves, as the AAR that carries its Android natives:
    //   implementation("net.java.dev.jna:jna:<version>") { artifact { type = "aar" } }
    // so the app controls the JNA version it ships (bdk-android uses it too).
    compileOnly("net.java.dev.jna:jna:5.19.1")
}

tasks.named("preBuild") {
    doFirst {
        check(dist.file("jniLibs/arm64-v8a/libflorestad_ffi.so").asFile.exists()) {
            "dist/ is missing: run scripts/docker-build.sh first"
        }
    }
}

publishing {
    publications {
        register<MavenPublication>("release") {
            artifactId = "floresta-mandacaru-ffi"
            afterEvaluate { from(components["release"]) }
            pom {
                name.set("floresta-mandacaru-ffi")
                description.set("Floresta node (Utreexo) for Android, with UniFFI Kotlin bindings.")
                url.set("https://github.com/jvsena42/floresta-mandacaru-ffi")
                licenses {
                    license {
                        name.set("MIT")
                        url.set("https://github.com/jvsena42/floresta-mandacaru-ffi/blob/master/LICENSE")
                    }
                }
                scm {
                    url.set("https://github.com/jvsena42/floresta-mandacaru-ffi")
                }
            }
        }
    }
    repositories {
        maven {
            name = "dist"
            url = uri(layout.buildDirectory.dir("maven-repo"))
        }
    }
}
