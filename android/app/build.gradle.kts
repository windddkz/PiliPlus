import com.android.build.gradle.internal.api.ApkVariantOutputImpl
import org.jetbrains.kotlin.konan.properties.Properties
import com.android.build.api.instrumentation.*
import org.objectweb.asm.*
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.security.MessageDigest

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Flutter's hybrid return callback reports the previous surface's first frame.
abstract class RootFrameVisitor : AsmClassVisitorFactory<InstrumentationParameters.None> {
    override fun isInstrumentable(classData: ClassData) =
        classData.className == "io.flutter.embedding.android.FlutterView" ||
        classData.className == "io.flutter.plugin.platform.PlatformViewsController"

    override fun createClassVisitor(classContext: ClassContext, nextClassVisitor: ClassVisitor): ClassVisitor =
        object : ClassVisitor(Opcodes.ASM9, nextClassVisitor) {
            var replaced = 0
            override fun visitMethod(access: Int, name: String, descriptor: String, signature: String?, exceptions: Array<out String>?): MethodVisitor {
                val visitor = super.visitMethod(access, name, descriptor, signature, exceptions)
                if (classContext.currentClassData.className == "io.flutter.plugin.platform.PlatformViewsController") {
                    if (name != "finishFrame" || descriptor != "(Z)V") return visitor
                    replaced++
                    return object : MethodVisitor(Opcodes.ASM9, visitor) {
                        override fun visitCode() {
                            super.visitCode()
                            val proceed = Label()
                            // Later frames must not hide the hybrid page before its root replacement is ready.
                            super.visitVarInsn(Opcodes.ALOAD, 0)
                            super.visitFieldInsn(Opcodes.GETFIELD, "io/flutter/plugin/platform/PlatformViewsController", "flutterViewConvertedToImageView", "Z")
                            super.visitJumpInsn(Opcodes.IFNE, proceed)
                            super.visitVarInsn(Opcodes.ALOAD, 0)
                            super.visitFieldInsn(Opcodes.GETFIELD, "io/flutter/plugin/platform/PlatformViewsController", "flutterView", "Lio/flutter/embedding/android/FlutterView;")
                            super.visitMethodInsn(Opcodes.INVOKESTATIC, "com/example/piliplus/official/FlutterRootFrameHandoff", "isPending", "(Lio/flutter/embedding/android/FlutterView;)Z", false)
                            super.visitJumpInsn(Opcodes.IFEQ, proceed)
                            super.visitInsn(Opcodes.RETURN)
                            super.visitLabel(proceed)
                        }
                    }
                }
                if (name != "revertImageView" || descriptor != "(Ljava/lang/Runnable;)V") return visitor
                return object : MethodVisitor(Opcodes.ASM9, visitor) {
                    override fun visitMethodInsn(opcode: Int, owner: String, name: String, descriptor: String, isInterface: Boolean) {
                        if (opcode == Opcodes.INVOKEVIRTUAL && owner == "io/flutter/embedding/engine/renderer/FlutterRenderer" && name == "addIsDisplayingFlutterUiListener" && descriptor == "(Lio/flutter/embedding/engine/renderer/FlutterUiDisplayListener;)V") {
                            replaced++
                            super.visitVarInsn(Opcodes.ALOAD, 0)
                            super.visitMethodInsn(Opcodes.INVOKESTATIC, "com/example/piliplus/official/FlutterRootFrameHandoff", "awaitFrame", "(Lio/flutter/embedding/engine/renderer/FlutterRenderer;Lio/flutter/embedding/engine/renderer/FlutterUiDisplayListener;Lio/flutter/embedding/android/FlutterView;)V", false)
                        } else super.visitMethodInsn(opcode, owner, name, descriptor, isInterface)
                    }
                }
            }
            override fun visitEnd() {
                check(replaced == 1) { "Flutter root handoff changed; review the SDK before building" }
                super.visitEnd()
            }
        }
}

if (providers.gradleProperty("officialAudio").isPresent) {
    androidComponents.onVariants { variant ->
        variant.instrumentation.transformClassesWith(RootFrameVisitor::class.java, InstrumentationScope.ALL) {}
        variant.instrumentation.setAsmFramesComputationMode(FramesComputationMode.COMPUTE_FRAMES_FOR_INSTRUMENTED_METHODS)
    }
}

// shortcut: Validate debug/release engines before extending this ARM64 profile workaround.
tasks.matching { it.name == "mergeProfileNativeLibs" }.configureEach {
    val officialAudio = providers.gradleProperty("officialAudio").isPresent
    inputs.property("officialJavaVsync", officialAudio)
    doLast {
        if (!officialAudio) return@doLast
        val libraries = outputs.files.asFileTree.matching {
            include("**/arm64-v8a/libflutter.so")
        }.files
        if (libraries.isEmpty()) return@doLast
        check(libraries.size == 1) { "Ambiguous Flutter engine merge output" }
        val library = libraries.single()
        val bytes = library.readBytes()
        fun digest() = MessageDigest.getInstance("SHA-256")
            .digest(bytes).joinToString("") { "%02x".format(it) }
        val patched = "610361803d188339e1b84bc83d14550b6ffdad209dbd233303c82bf4b6b0ffcf"
        if (digest() == patched) return@doLast
        check(digest() == "299527f5204587af066cb4678c8db696e033bf96cd396ff622870f4f27fc4ceb") {
            "Flutter profile engine changed; review the Java vsync workaround before building"
        }
        // Use the engine's Java Choreographer path to coordinate hybrid-view layout.
        val offset = 0x522500
        check(bytes.copyOfRange(offset, offset + 4).contentEquals(byteArrayOf(0x95.toByte(), 0x02, 0x00, 0x36)))
        byteArrayOf(0x14, 0x00, 0x00, 0x14).copyInto(bytes, offset)
        check(digest() == patched)
        // Replace the local output inode so a linked dependency cache stays untouched.
        val temporary = File.createTempFile("flutter-vsync-", ".so", library.parentFile)
        try {
            temporary.writeBytes(bytes)
            Files.move(temporary.toPath(), library.toPath(),
                StandardCopyOption.REPLACE_EXISTING,
                StandardCopyOption.ATOMIC_MOVE)
        } finally {
            temporary.delete()
        }
    }
}

val agpMajorVersion = com.android.Version.ANDROID_GRADLE_PLUGIN_VERSION
    .substringBefore('.')
    .toInt()
val builtInKotlinProperty = providers.gradleProperty("android.builtInKotlin").orNull
val isBuiltInKotlinEnabled = agpMajorVersion >= 9 &&
        (builtInKotlinProperty == null || builtInKotlinProperty.toBoolean())
if (!isBuiltInKotlinEnabled) {
    apply(plugin = "org.jetbrains.kotlin.android")
}

android {
    namespace = "com.example.piliplus"
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.example.piliplus"
        minSdk = flutter.minSdkVersion
        targetSdk = 37
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    packagingOptions.jniLibs.useLegacyPackaging = true

    val keyProperties = Properties().also {
        val properties = rootProject.file("key.properties")
        if (properties.exists())
            it.load(properties.inputStream())
    }

    val config = keyProperties.getProperty("storeFile")?.let {
        signingConfigs.create("release") {
            storeFile = file(it)
            storePassword = keyProperties.getProperty("storePassword")
            keyAlias = keyProperties.getProperty("keyAlias")
            keyPassword = keyProperties.getProperty("keyPassword")
            enableV1Signing = true
            enableV2Signing = true
        }
    }

    buildFeatures {
        buildConfig = true
        if (project.hasProperty("dev")) {
            resValues = true
        }
    }

    defaultConfig {
        buildConfigField("boolean", "OFFICIAL_AUDIO", providers.gradleProperty("officialAudio").isPresent.toString())
    }
    if (providers.gradleProperty("officialAudio").isPresent) {
        sourceSets["main"].assets.srcDir("src/officialAudio/assets")
    }

    buildTypes {
        all {
            signingConfig = config ?: signingConfigs["debug"]
        }
        release {
            if (project.hasProperty("dev")) {
                applicationIdSuffix = ".dev"
                resValue(
                    type = "string",
                    name = "app_name",
                    value = "PiliPlus dev",
                )
            }
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
        debug {
            applicationIdSuffix = if (providers.gradleProperty("officialAudio").isPresent) ".audio.dev" else ".debug"
        }
        getByName("profile") {
            if (providers.gradleProperty("officialAudio").isPresent) {
                applicationIdSuffix = ".audio.dev"
                // Android debug mode prevents ART from compiling the dynamically loaded player.
                isDebuggable = false
            }
        }
    }

    applicationVariants.all {
        val variant = this
        variant.outputs.forEach { output ->
            (output as ApkVariantOutputImpl).versionCodeOverride = flutter.versionCode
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
