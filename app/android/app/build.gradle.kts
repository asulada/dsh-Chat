import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// 正式签名（2026-11-04 起）：key.properties（app/android/）指向的 keystore
// 与 storeFile 指向的 .jks 均被 .gitignore 拉黑（宪法 §10 绝不提交凭证）。
// 缺证书时**不再静默回落 debug 签名**（2026-11-30 改）：debug 钥匙是每台机器随机的，
// 用它签出来的包跟已装的包签名不一致、装不上，而且能骗过「装了就能升级」的直觉。
// 现在缺证书 → release 相关任务执行期直接失败；本地只是想试 release 构建时显式放开：
//   DSHCHAT_ALLOW_DEBUG_SIGNING=true flutter build apk --release
val keystoreProperties = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}
val hasReleaseKeystore = keystoreProperties.getProperty("storeFile") != null

/// 显式 opt-in：允许用 debug 钥匙出 release 包（本地自测 / 他人克隆跑 release 构建）。
/// 环境变量优先，其次 gradle 属性（`-PdshchatAllowDebugSigning=true`）。
val allowDebugSigning =
    (System.getenv("DSHCHAT_ALLOW_DEBUG_SIGNING") ?: "").equals("true", ignoreCase = true) ||
        (project.findProperty("dshchatAllowDebugSigning")?.toString() ?: "")
            .equals("true", ignoreCase = true)

android {
    namespace = "com.dsh.dshchat"
    compileSdk = flutter.compileSdkVersion
    // NDK 仅在本工程出现 native 源码时才需要；纯 Dart/Java 插件不依赖，CI 因此不装 NDK。

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.dsh.dshchat"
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
        // 只保留手机端/平板端（ARM64）：砍掉 armeabi-v7a（32 位）与 x86_64
        // （模拟器），universal APK 从 ~75MB 降到 ~25MB。2026 年 Android
        // 手机与平板已全面 arm64，老 32 位设备不再投入兼容成本。
        ndk {
            abiFilters += listOf("arm64-v8a")
        }
        // 冒烟测试钩子：`ORG_GRADLE_PROJECT_dshTestIdSuffix=.irohtest` 可让 debug 包
        // 以独立 applicationId 装机（与正式包并存，测试不碰用户的配对数据）。
        // 不设该变量时即空串，产物与正式包完全一致。
        val testIdSuffix = providers.gradleProperty("dshTestIdSuffix").orNull.orEmpty()
        if (testIdSuffix.isNotEmpty()) applicationIdSuffix = testIdSuffix

        // iroh sidecar 以 native 库形式随包（jniLibs/arm64-v8a/libiroh_bridge.so）。
        // targetSdk≥29 的 SELinux 只允许从 nativeLibraryDir 执行 —— 默认的
        // 「不解压、直接从 APK 里 mmap」会让 Dart 侧的 Process.start 找不到文件，
        // 所以必须解压出来（等价于 android:extractNativeLibs="true"）。
        packaging {
            jniLibs {
                useLegacyPackaging = true
            }
        }
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                storeFile = rootProject.file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            // 有 key.properties 用正式签名；没有就先挂 debug（配置期不能抛，否则 debug 构建也被拖累），
            // 真正拦的是下面 tasks.configureEach 那道执行期守卫。
            signingConfig = if (hasReleaseKeystore) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

// 缺证书守卫：只有 release 相关任务的**执行期**才失败，`flutter run` / `--debug` 不受影响。
if (!hasReleaseKeystore && !allowDebugSigning) {
    tasks.configureEach {
        if (name.startsWith("assembleRelease") ||
            name.startsWith("bundleRelease") ||
            name.startsWith("packageRelease") ||
            name.startsWith("signRelease")
        ) {
            doFirst {
                throw GradleException(
                    "缺少发布签名：app/android/key.properties 不存在（CI 里则是 KEYSTORE_BASE64 / " +
                        "KEYSTORE_PASSWORD / KEY_ALIAS / KEY_PASSWORD 四个 Secrets 没配）。" +
                        "debug 钥匙签出来的包与已装包签名不一致、装不上，所以这里直接失败。\n" +
                        "  · 正式发版：按下 docs/project/RELEASE.md §4 备好 keystore 与 key.properties；\n" +
                        "  · 只想本地试 release 构建：设 DSHCHAT_ALLOW_DEBUG_SIGNING=true 再跑。",
                )
            }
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

// FileProvider（文件卡「系统打开」，第四轮反馈 6 改进）来自 androidx.core。
// Flutter 传递依赖里已有 androidx.core（embedding 引入），显式声明保证版本。
dependencies {
    implementation("androidx.core:core-ktx:1.13.1")
}
