group = "com.ttechapp.whereabouts"
version = "0.0.1"

buildscript {
    repositories {
        google()
        mavenCentral()
    }

    dependencies {
        classpath("com.android.tools.build:gradle:9.3.1")
    }
}

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

plugins {
    id("com.android.library")
}

// Google Play services location is optional: an app sets
// `whereabouts.useGms=false` in its gradle.properties (or passes
// -Pwhereabouts.useGms=false) to build without it.
val useGms: Boolean =
    providers.gradleProperty("whereabouts.useGms").orNull?.toBooleanStrict() ?: true

android {
    namespace = "com.ttechapp.whereabouts"

    compileSdk = 36

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        minSdk = 24
        consumerProguardFiles("consumer-rules.pro")
    }

    sourceSets {
        getByName("main") {
            // src/gms: Play services location. src/platform: the platform
            // LocationManager only.
            java.srcDir(if (useGms) "src/gms/java" else "src/platform/java")
        }
    }

    lint {
        // CI runs lintDebug for this check only: every API above minSdk must
        // sit behind a Build.VERSION.SDK_INT check.
        checkOnly += "NewApi"
        abortOnError = true
    }
}

dependencies {
    if (useGms) {
        implementation("com.google.android.gms:play-services-location:21.4.0")
    }
}
