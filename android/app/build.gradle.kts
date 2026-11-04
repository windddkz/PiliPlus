import com.android.build.gradle.internal.api.ApkVariantOutputImpl
import org.jetbrains.kotlin.konan.properties.Properties
import com.android.build.api.instrumentation.*
import org.objectweb.asm.*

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
    compileSdkMinor = 0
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
