group = "com.t_tech_app.whereabouts_geofence"
version = "0.1.2"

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
// -Pwhereabouts.useGms=false) to build without it. Geofencing is then
// unavailable: Android has no geofencing API of its own.
val useGms: Boolean =
    providers.gradleProperty("whereabouts.useGms").orNull?.toBooleanStrict() ?: true

android {
    namespace = "com.t_tech_app.whereabouts_geofence"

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
            // src/gms: Play services geofencing. src/platform: unavailable.
            java.srcDir(if (useGms) "src/gms/java" else "src/platform/java")
        }
        getByName("test") {
            if (useGms) java.srcDir("src/testGms/java")
        }
    }

    testOptions {
        unitTests {
            isIncludeAndroidResources = true
            all {
                it.testLogging {
                    events("passed", "skipped", "failed")
                }
            }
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
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.robolectric:robolectric:4.18.1")
}
