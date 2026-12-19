import java.util.Base64

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val dartDefines = providers.gradleProperty("dart-defines").orNull
    ?.split(",")?.map { String(Base64.getDecoder().decode(it)) }.orEmpty()

// Release identity is provided by the publishing environment, never committed.
val signingPath = providers.environmentVariable("PILLXAI_SIGNING_STORE").orNull
val releaseRequested = gradle.startParameter.taskNames.any { it.contains("Release", ignoreCase = true) }
if (releaseRequested && "PILLXAI_DEMO=true" in dartDefines) {
    throw GradleException("The production package cannot use demo mode.")
}
if (releaseRequested && signingPath == null) {
    throw GradleException("Release signing is required. Set PILLXAI_SIGNING_STORE, PILLXAI_SIGNING_STORE_PASSWORD, PILLXAI_SIGNING_KEY_ALIAS and PILLXAI_SIGNING_KEY_PASSWORD.")
}

abstract class StageClientLicenses : DefaultTask() {
    @get:InputFile @get:PathSensitive(PathSensitivity.NONE)
    abstract val projectLicense: RegularFileProperty
    @get:InputFile @get:PathSensitive(PathSensitivity.NONE)
    abstract val fontLicense: RegularFileProperty
    @get:OutputDirectory abstract val assets: DirectoryProperty

    @TaskAction fun stage() {
        val folder = assets.dir("licenses").get().asFile
        folder.mkdirs()
        projectLicense.get().asFile.copyTo(folder.resolve("LICENSE"), overwrite = true)
        fontLicense.get().asFile.copyTo(folder.resolve("NotoSansCJKsc-LICENSE.txt"), overwrite = true)
    }
}

androidComponents.onVariants { variant ->
    val task = tasks.register<StageClientLicenses>("stage${variant.name.replaceFirstChar { it.uppercaseChar() }}ClientLicenses") {
        projectLicense.set(rootProject.layout.projectDirectory.file("../../../LICENSE"))
        fontLicense.set(rootProject.layout.projectDirectory.file("../assets/fonts/LICENSE.txt"))
    }
    variant.sources.assets?.addGeneratedSourceDirectory(task, StageClientLicenses::assets)
}

android {
    namespace = "com.pillxai.pillxai_client"
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.pillxai.pillxai_client"
        manifestPlaceholders["pillxaiLabel"] = "Pillxa"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (signingPath != null) {
            create("production") {
                storeFile = file(signingPath)
                storePassword = providers.environmentVariable("PILLXAI_SIGNING_STORE_PASSWORD").get()
                keyAlias = providers.environmentVariable("PILLXAI_SIGNING_KEY_ALIAS").get()
                keyPassword = providers.environmentVariable("PILLXAI_SIGNING_KEY_PASSWORD").get()
            }
        }
    }
    buildTypes {
        configureEach {
            if (name == "debug" || name == "profile") {
                applicationIdSuffix = ".development"
                manifestPlaceholders["pillxaiLabel"] = "Pillxa 开发"
            }
        }
        release {
            signingConfig = signingConfigs.findByName("production")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
