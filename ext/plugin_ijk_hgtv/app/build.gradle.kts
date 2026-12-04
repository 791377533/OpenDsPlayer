plugins {
    id("dsplayer.plugin-convention")
}

// HGTV IJK 内核插件：so 取自 HGTV-player-kernels 的 ijk-0.0.17.hgtvk
// （blankyn / Bilibili ijkplayer，JNI 类名 tv.danmaku.ijk.media.player.IjkMediaPlayer
// 与 gsyijkjava 一致，桥代码零改动）。Java 层沿用 gsyijkjava，native 换 HGTV so。
// 包名沿用 com.dsplayer.plugin.ijk（本体 descriptor/bridge/manifest queries 零改动）：
// 安装本包即替换官方 IJK 插件，组件版本在 plugin.json 标注 HGTV 来源以便识别。
android {
    namespace = "com.dsplayer.plugin.ijk"

    defaultConfig {
        applicationId = "com.dsplayer.plugin.ijk"
        versionCode = 4
        // 插件升版本双处同步：必须与 assets/plugin.json 的 pluginVersion 一起改
        //（convention 的 checkPluginVersion task 强制校验）
        versionName = "1.0.3-hgtv"
        // 双 ABI：64 位手机 + 32 位老电视盒子共用一包（so 来自工程 jniLibs）。
        ndk {
            abiFilters.add("armeabi-v7a")
            abiFilters.add("arm64-v8a")
        }
    }
}

dependencies {
    // Java 层：tv.danmaku.ijk.media.player.*（无 so、零外部依赖）
    implementation("io.github.carguo:gsyijkjava:1.0.0")
    // native 三件套（libijkffmpeg/libijkplayer/libijksdl）来自 HGTV .hgtvk，
    // 已解包到 app/src/main/jniLibs/{armeabi-v7a,arm64-v8a}/，不再依赖 ex_so AAR。
}
