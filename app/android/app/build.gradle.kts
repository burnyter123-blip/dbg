import java.util.Properties
import javax.inject.Inject
import org.gradle.process.ExecOperations

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// To sign releases with a key of your own, create android/key.properties with
// storeFile, storePassword, keyAlias and keyPassword. Git ignores that file.
// Without it, releases are signed with the debug key.
val releaseKey = rootProject.file("key.properties").takeIf { it.exists() }?.let { file ->
    Properties().apply { file.inputStream().use { load(it) } }
}

// The simulated device is only in debug builds, or with RDBG_SIMULATOR=1 in the environment.
val simulatorRequested = providers.environmentVariable("RDBG_SIMULATOR").orNull == "1"

android {
    namespace = "dev.gnm.rdbg_app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    buildFeatures {
        buildConfig = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "dev.gnm.rdbg_app"
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        buildConfigField("boolean", "SIMULATOR", "$simulatorRequested")
    }

    signingConfigs {
        if (releaseKey != null) {
            create("release") {
                storeFile = rootProject.file(releaseKey.getProperty("storeFile"))
                storePassword = releaseKey.getProperty("storePassword")
                keyAlias = releaseKey.getProperty("keyAlias")
                keyPassword = releaseKey.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        debug {
            buildConfigField("boolean", "SIMULATOR", "true")
        }
        release {
            signingConfig = signingConfigs.getByName(if (releaseKey != null) "release" else "debug")
        }
    }

    packaging {
        // Flutter adds its own library for 32-bit phones, but there is no core for them.
        jniLibs.excludes += "lib/armeabi-v7a/**"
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

/** Builds the Rust library `rdbg-app-core` with the NDK. */
abstract class BuildCore @Inject constructor(private val processes: ExecOperations) : DefaultTask() {
    @get:Internal
    abstract val workspace: DirectoryProperty

    @get:Internal
    abstract val targetDir: DirectoryProperty

    @get:Internal
    abstract val toolchain: DirectoryProperty

    /** Rust targets by ABI. */
    @get:Input
    abstract val targets: MapProperty<String, String>

    @get:Input
    abstract val features: Property<String>

    @get:Input
    abstract val profile: Property<String>

    @get:Input
    abstract val minSdk: Property<Int>

    @get:OutputDirectory
    abstract val libraries: DirectoryProperty

    @TaskAction
    fun build() {
        libraries.get().asFile.deleteRecursively()
        val installed = File(System.getProperty("user.home"), ".cargo/bin/cargo")
        val bin = toolchain.get().asFile
        for ((abi, target) in targets.get()) {
            val clang = File(bin, "$target${minSdk.get()}-clang").path
            val variable = target.replace('-', '_')
            processes.exec {
                workingDir = workspace.get().asFile
                environment("CC_$variable", clang)
                environment("AR_$variable", File(bin, "llvm-ar").path)
                environment("CARGO_TARGET_${variable.uppercase()}_LINKER", clang)
                commandLine(
                    if (installed.exists()) installed.path else "cargo",
                    "build", "--package", "rdbg-app-core", "--lib", "--locked",
                    "--no-default-features", "--features", features.get(),
                    "--profile", profile.get(),
                    "--target", target,
                    "--target-dir", targetDir.get().asFile.path,
                )
            }
            val built = if (profile.get() == "dev") "debug" else profile.get()
            targetDir.file("$target/$built/librdbg_app_core.so").get().asFile
                .copyTo(libraries.file("$abi/librdbg_app_core.so").get().asFile)
        }
    }
}

// What `flutter run` and `flutter build --target-platform` ask for.
val wantedPlatforms = (findProperty("target-platform") as String?)?.split(',')
val coreTargets = listOf(
    Triple("android-arm64", "arm64-v8a", "aarch64-linux-android"),
    Triple("android-x64", "x86_64", "x86_64-linux-android"),
).filter { (platform) -> wantedPlatforms == null || platform in wantedPlatforms }
    .associate { (_, abi, target) -> abi to target }

androidComponents {
    onVariants { variant ->
        val isDebug = variant.buildType == "debug"
        val task = tasks.register<BuildCore>("buildCore${variant.name.replaceFirstChar { it.uppercase() }}") {
            workspace = rootProject.layout.projectDirectory.dir("../../rdbg")
            targetDir = rootProject.layout.buildDirectory.dir("rdbg_app_core")
            toolchain = sdkComponents.ndkDirectory.map { it.dir("toolchains/llvm/prebuilt/linux-x86_64/bin") }
            targets = coreTargets
            features = if (isDebug || simulatorRequested) "simulator" else ""
            profile = if (isDebug) "dev" else "release"
            minSdk = variant.minSdk.apiLevel
            // Cargo knows best whether something has changed.
            outputs.upToDateWhen { false }
        }
        variant.sources.jniLibs?.addGeneratedSourceDirectory(task, BuildCore::libraries)
    }
}
