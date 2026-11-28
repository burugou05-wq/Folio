import java.util.Properties

plugins {
  alias(libs.plugins.android.application)
  alias(libs.plugins.compose.compiler)
  alias(libs.plugins.kotlin.serialization)
}

val localProps = Properties().apply {
  val f = rootProject.file("local.properties")
  if (f.exists()) f.inputStream().use { load(it) }
}
val folioGoogleClientId = (localProps.getProperty("folio.google.clientId")
  ?: System.getenv("FOLIO_GOOGLE_CLIENT_ID")
  ?: "").trim()
val folioGoogleClientSecret = (localProps.getProperty("folio.google.clientSecret")
  ?: System.getenv("FOLIO_GOOGLE_CLIENT_SECRET")
  ?: "").trim()

android {
  namespace = "io.github.burugou05.folio"
  compileSdk = 36
  defaultConfig {
    applicationId = "io.github.burugou05.folio"
    minSdk = 29
    targetSdk = 36
    versionCode = 9
    versionName = "1.1.1"
    buildConfigField("String", "FOLIO_GOOGLE_CLIENT_ID", "\"${folioGoogleClientId.replace("\"", "\\\"")}\"")
    buildConfigField("String", "FOLIO_GOOGLE_CLIENT_SECRET", "\"${folioGoogleClientSecret.replace("\"", "\\\"")}\"")
  }

  buildTypes {
    release {
      isMinifyEnabled = false
      proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
    }
  }
  compileOptions {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
  }
  buildFeatures {
    compose = true
    aidl = false
    buildConfig = true
    shaders = false
  }

  packaging {
    resources {
      excludes += "/META-INF/{AL2.0,LGPL2.1}"
    }
  }
  testOptions {
    unitTests.isReturnDefaultValues = true
  }
}

kotlin {
  jvmToolchain(17)
}

dependencies {
  val composeBom = platform(libs.androidx.compose.bom)
  implementation(composeBom)

  implementation(libs.androidx.core.ktx)
  implementation(libs.androidx.lifecycle.runtime.ktx)
  implementation(libs.androidx.lifecycle.runtime.compose)
  implementation(libs.androidx.lifecycle.viewmodel.compose)
  implementation(libs.androidx.activity.compose)
  implementation(libs.androidx.browser)
  implementation(libs.androidx.work.runtime.ktx)

  implementation(libs.androidx.compose.ui)
  implementation(libs.androidx.compose.ui.tooling.preview)
  implementation(libs.androidx.compose.material3)
  implementation(libs.androidx.compose.material3.window.size)
  implementation(libs.androidx.compose.material.icons.extended)
  debugImplementation(libs.androidx.compose.ui.tooling)

  implementation(libs.coil.compose)
  implementation(libs.kotlinx.serialization.json)
  implementation(libs.okhttp)
  implementation(libs.mlkit.image.labeling)

  testImplementation(libs.junit)
  testImplementation(libs.kotlinx.coroutines.test)
}
