#!/usr/bin/env python3
"""Wire the upstream QubeVM Android engine into the generated Flutter Android host."""
from pathlib import Path
import re
import shutil
import sys
import zipfile
import xml.etree.ElementTree as ET

# Flutter reads manifest attributes using the canonical android: prefix.
ET.register_namespace("android", "http://schemas.android.com/apk/res/android")
ET.register_namespace("tools", "http://schemas.android.com/tools")

root = Path("android")
qube = Path(sys.argv[1])
apk = Path(sys.argv[2])
if not root.exists() or not qube.exists() or not apk.exists():
    raise SystemExit("Android project, QubeVM source, or QubeVM APK is missing")

# Bring in the complete Android library module, including its resources,
# manifests, Java sources and version data files.
shutil.copytree(qube / "qube-android-lib", root / "qube-android-lib", dirs_exist_ok=True)

# The QubeVM library ships prebuilt JNI binaries in the release APK, so this
# source module does not need to invoke the NDK during Gradle compilation.
lib_gradle = root / "qube-android-lib" / "build.gradle"
lib_text = lib_gradle.read_text(encoding="utf-8")
lib_text = re.sub(r"^\s*ndkVersion\s*=\s*rootProject\.ext\.ndkVersion\s*$", "", lib_text, flags=re.M)
lib_gradle.write_text(lib_text, encoding="utf-8")

# Use SystemBox's installed package id when QubeVM reads package metadata.
application_java = root / "qube-android-lib" / "src" / "main" / "java" / "com" / "max2idea" / "android" / "qube" / "main" / "QubeApplication.java"
if application_java.exists():
    source = application_java.read_text(encoding="utf-8")
    source = re.sub(
        r"Package packageObject = context.getClass\(\).getPackage\(\);\s*String packageName = packageObject != null && packageObject.getName\(\) != null\s*\? packageObject.getName\(\) : context.getPackageName\(\);",
        "String packageName = context.getPackageName();",
        source,
    )
    application_java.write_text(source, encoding="utf-8")


# The QubeVM launcher Activity is the Android-side entry point to its native QEMU.
app_main = root / "app" / "src" / "main"
java_src = qube / "qube-android-app" / "src" / "main" / "java"
if java_src.exists():
    shutil.copytree(java_src, app_main / "java", dirs_exist_ok=True)
license_dir = app_main / "assets" / "third_party" / "qubevm"
license_dir.mkdir(parents=True, exist_ok=True)
shutil.copy2(qube / "COPYING", license_dir / "COPYING")

assets_src = qube / "qube-android-app" / "src" / "main" / "assets"
if assets_src.exists():
    shutil.copytree(assets_src, app_main / "assets", dirs_exist_ok=True)

# Replace the upstream demo launcher with a profile-aware SystemBox boot adapter.
qube_activity = app_main / "java" / "com" / "qubevm" / "main" / "QubeEmuActivity.java"
if qube_activity.exists():
    qube_activity.write_text("""package com.qubevm.main;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.content.Intent;
import android.widget.Toast;
import com.max2idea.android.qube.log.Logger;
import com.max2idea.android.qube.main.Config;
import com.max2idea.android.qube.main.QubeActivity;
import com.max2idea.android.qube.main.QubeApplication;
import com.max2idea.android.qube.machine.MachineAction;
import com.max2idea.android.qube.machine.MachineProperty;
import com.max2idea.android.qube.main.ViewListener;
import org.json.JSONArray;
import org.json.JSONObject;
import java.io.File;

public class QubeEmuActivity extends QubeActivity {
    private static String guestArch(String value) {
        if (value == null) return "x86_64";
        String v = value.toLowerCase();
        if (v.contains("aarch64") || v.contains("arm64")) return "aarch64";
        if (v.contains("arm32") || v.equals("arm")) return "aarch64";
        if (v.equals("x86") || v.contains("i386") || v.contains("i686")) return "x86_64";
        if (v.contains("ppc64") || v.contains("ppc")) return "ppc64";
        if (v.contains("sparc")) return "sparc";
        if (v.contains("m68k")) return "m68k";
        return "x86_64";
    }

    @Override public void onCreate(Bundle bundle) {
        Intent launch = getIntent();
        String archName = guestArch(launch.getStringExtra("architecture"));
        QubeApplication.arch = Config.Arch.valueOf(archName);
        Config.clientClass = this.getClass();
        QubeApplication.applyArchQuirks();
        super.onCreate(bundle);
        Logger.setupLogFile("/qube/qube-log.txt");
        String path = launch.getStringExtra("imagePath");
        if (path != null && !path.isEmpty()) configureAndBoot(launch, path, archName);
    }

    private void configureAndBoot(Intent launch, String path, String archName) {
        File image = new File(path);
        if (!image.isFile() || !image.canRead()) {
            Toast.makeText(this, "SystemBox: файл образа недоступен", Toast.LENGTH_LONG).show();
            return;
        }
        String profile = launch.getStringExtra("name");
        if (profile == null || profile.trim().isEmpty()) profile = "Guest";
        final String vmName = ("SystemBox " + profile).replaceAll("[^A-Za-z0-9 _.-]", "_");
        final int memory = Math.max(256, launch.getIntExtra("memoryMb", 1024));
        final int cpus = Math.max(1, Math.min(8, launch.getIntExtra("cpuCount", 2)));
        final ViewListener listener = QubeApplication.getViewListener();
        listener.onAction(MachineAction.CREATE_VM, vmName);
        listener.onAction(MachineAction.LOAD_VM, vmName);
        try {
            JSONObject drive = new JSONObject();
            boolean iso = image.getName().toLowerCase().endsWith(".iso");
            drive.put("id", "drive_0");
            drive.put("deviceType", iso ? "cdrom" : "disk");
            drive.put("interfaceType", archName.equals("aarch64") || archName.equals("arm") ? "virtio" : "ide");
            drive.put("path", image.getAbsolutePath());
            drive.put("cache", "default");
            drive.put("readOnly", false);
            drive.put("bootIndex", 1);
            JSONArray drives = new JSONArray();
            drives.put(drive);
            new Handler(Looper.getMainLooper()).postDelayed(() -> {
                listener.onFieldChange(MachineProperty.ARCH, archName);
                listener.onFieldChange(MachineProperty.MEMORY, memory);
                listener.onFieldChange(MachineProperty.CPUNUM, cpus);
                listener.onFieldChange(MachineProperty.STORAGE_DEVICES, drives.toString());
                new Handler(Looper.getMainLooper()).postDelayed(() -> {
                    try {
                        startVM();
                        Toast.makeText(this, "SystemBox: команда запуска QEMU отправлена", Toast.LENGTH_SHORT).show();
                    } catch (Exception e) {
                        Toast.makeText(this, "SystemBox QEMU: " + e.getMessage(), Toast.LENGTH_LONG).show();
                    }
                }, 1600);
            }, 1200);
        } catch (Exception e) {
            Toast.makeText(this, "SystemBox: ошибка настройки образа: " + e.getMessage(), Toast.LENGTH_LONG).show();
        }
    }

    @Override protected void loadQEMULib() {
        switch (QubeApplication.arch) {
            case x86_64: System.loadLibrary("qemu-system-x86_64"); break;
            case aarch64: System.loadLibrary("qemu-system-aarch64"); break;
            case ppc64: System.loadLibrary("qemu-system-ppc64"); break;
            case sparc: System.loadLibrary("qemu-system-sparc"); break;
            case m68k: System.loadLibrary("qemu-system-m68k"); break;
            default: throw new IllegalStateException("Unsupported guest architecture: " + QubeApplication.arch);
        }
    }
}
""", encoding="utf-8")


# Release APKs contain the official, prebuilt ARM64 QEMU/JNI libraries.
jni = app_main / "jniLibs" / "arm64-v8a"
jni.mkdir(parents=True, exist_ok=True)
with zipfile.ZipFile(apk) as archive:
    libs = [n for n in archive.namelist() if n.startswith("lib/arm64-v8a/") and n.endswith(".so")]
    if not libs:
        raise SystemExit("The official QubeVM APK contains no ARM64 native libraries")
    for name in libs:
        (jni / Path(name).name).write_bytes(archive.read(name))

# Include the library module in the Flutter Android Gradle project.
settings = next((p for p in (root / "settings.gradle.kts", root / "settings.gradle") if p.exists()), None)
if settings is None:
    raise SystemExit("Flutter Android settings.gradle file not found")
s = settings.read_text(encoding="utf-8")
if 'include(":qube-android-lib")' not in s and "include ':qube-android-lib'" not in s:
    s += '\ninclude(":qube-android-lib")\nproject(":qube-android-lib").projectDir = file("qube-android-lib")\n'
settings.write_text(s, encoding="utf-8")

gradle = next((p for p in (root / "app" / "build.gradle.kts", root / "app" / "build.gradle") if p.exists()), None)
if gradle is None:
    raise SystemExit("Flutter app Gradle file not found")
g = gradle.read_text(encoding="utf-8")
g = re.sub(r'compileSdk\s*=\s*flutter\.compileSdkVersion', 'compileSdk = 37', g)
g = re.sub(r'compileSdkVersion\s+flutter\.compileSdkVersion', 'compileSdkVersion 37', g)
g = re.sub(r'minSdk\s*=\s*flutter\.minSdkVersion', 'minSdk = 30', g)
g = re.sub(r'minSdkVersion\s+flutter\.minSdkVersion', 'minSdkVersion 30', g)
if 'project(":qube-android-lib")' not in g and "project(':qube-android-lib')" not in g:
    if gradle.suffix == ".kts":
        g += '\n\ndependencies {\n    implementation(project(":qube-android-lib"))\n    implementation("androidx.appcompat:appcompat:1.7.0")\n}\n'
    else:
        g += "\n\ndependencies {\n    implementation project(':qube-android-lib')\n    implementation 'androidx.appcompat:appcompat:1.7.0'\n}\n"
elif "androidx.appcompat:appcompat" not in g:
    # QubeEmuActivity extends QubeActivity, whose superclass is AppCompatActivity.
    # The host app must also have AppCompat on its compile classpath.
    if gradle.suffix == ".kts":
        g += '\n\ndependencies { implementation("androidx.appcompat:appcompat:1.7.0") }\n'
    else:
        g += "\n\ndependencies { implementation 'androidx.appcompat:appcompat:1.7.0' }\n"
gradle.write_text(g, encoding="utf-8")

# Register QubeVM's in-app emulator Activity without adding a second launcher icon.
manifest = app_main / "AndroidManifest.xml"
tree = ET.parse(manifest)
application = tree.getroot().find("application")
if application is None:
    raise SystemExit("AndroidManifest.xml has no application element")
# The QubeVM library manifest declares its own Application class and icon.
# SystemBox must keep its Flutter host Application and launcher icon.
tools_ns = "{http://schemas.android.com/tools}"
ns = "{http://schemas.android.com/apk/res/android}"
# QubeApplication initializes QEMU's database, storage and runtime environment.
application.set(ns + "name", "com.max2idea.android.qube.main.QubeApplication")
application.set(tools_ns + "replace", "android:name,android:icon")
if not any(a.get(ns + "name") == "com.qubevm.main.QubeEmuActivity" for a in application.findall("activity")):
    ET.SubElement(application, "activity", {
        ns + "name": "com.qubevm.main.QubeEmuActivity",
        ns + "exported": "false",
        ns + "configChanges": "mcc|mnc|locale|touchscreen|keyboard|keyboardHidden|navigation|screenLayout|fontScale|uiMode|orientation|screenSize|smallestScreenSize",
        ns + "launchMode": "singleTop",
        ns + "theme": "@style/AppTheme.NoActionBar",
    })
tree.write(manifest, encoding="utf-8", xml_declaration=True)

# Make the host manifest explicitly use Flutter Android embedding v2.
tree = ET.parse(manifest)
application = tree.getroot().find("application")
if application is None:
    raise SystemExit("AndroidManifest.xml has no application element")
if not any(
    item.tag == "meta-data" and item.get(ns + "name") == "flutterEmbedding"
    for item in application.findall("meta-data")
):
    ET.SubElement(application, "meta-data", {
        ns + "name": "flutterEmbedding",
        ns + "value": "2",
    })
tree.write(manifest, encoding="utf-8", xml_declaration=True)

# Flutter's detector requires the v2 marker under the canonical android prefix.
manifest_text = manifest.read_text(encoding="utf-8")
if 'android:name="flutterEmbedding"' not in manifest_text or 'android:value="2"' not in manifest_text:
    raise SystemExit("Android manifest is missing the Flutter embedding v2 marker")

# Remove obsolete v1 embedding references from any Android host source that
# Flutter scans, while preserving all unrelated QubeVM Java/Kotlin code.
legacy_markers = (
    "io.flutter.app.FlutterActivity",
    "io.flutter.app.FlutterFragmentActivity",
    "io.flutter.app.FlutterApplication",
)
for source_file in (root / "app" / "src" / "main").rglob("*"):
    if source_file.suffix not in (".java", ".kt", ".xml"):
        continue
    try:
        content = source_file.read_text(encoding="utf-8")
    except (UnicodeDecodeError, OSError):
        continue
    if any(marker in content for marker in legacy_markers):
        content = content.replace("io.flutter.app.FlutterActivity", "io.flutter.embedding.android.FlutterActivity")
        content = content.replace("io.flutter.app.FlutterFragmentActivity", "io.flutter.embedding.android.FlutterFragmentActivity")
        content = content.replace("io.flutter.app.FlutterApplication", "android.app.Application")
        source_file.write_text(content, encoding="utf-8")

# Add a MethodChannel to the generated Flutter host. Keep its generated package name.
kotlin = list((app_main / "kotlin").rglob("MainActivity.kt"))
java = list((app_main / "java").rglob("MainActivity.java"))
if kotlin:
    p = kotlin[0]
    old = p.read_text(encoding="utf-8")
    match = re.search(r'^package\s+([\w.]+)', old, re.M)
    if not match:
        raise SystemExit("Cannot determine MainActivity Kotlin package")
    package = match.group(1)
    p.write_text(f'''package {package}

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {{
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {{
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "systembox/qube")
            .setMethodCallHandler {{ call, result ->
                when (call.method) {{
                    "open" -> {{
                        try {{
                            val intent = Intent(this, com.qubevm.main.QubeEmuActivity::class.java)
                            intent.putExtra("imagePath", call.argument<String>("imagePath"))
                            intent.putExtra("name", call.argument<String>("name"))
                            intent.putExtra("memoryMb", call.argument<Int>("memoryMb") ?: 1024)
                            intent.putExtra("cpuCount", call.argument<Int>("cpuCount") ?: 2)
                            intent.putExtra("architecture", call.argument<String>("architecture"))
                            startActivity(intent)
                            result.success(true)
                        }} catch (error: Exception) {{
                            result.error("QUBE_START_FAILED", error.message, null)
                        }}
                    }}
                    else -> result.notImplemented()
                }}
            }}
    }}
}}
''', encoding="utf-8")
elif java:
    p = java[0]
    old = p.read_text(encoding="utf-8")
    match = re.search(r'^package\s+([\w.]+)', old, re.M)
    if not match:
        raise SystemExit("Cannot determine MainActivity Java package")
    package = match.group(1)
    p.write_text(f'''package {package};

import android.content.Intent;
import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;

public class MainActivity extends FlutterActivity {{
  @Override
  public void configureFlutterEngine(FlutterEngine flutterEngine) {{
    super.configureFlutterEngine(flutterEngine);
    new MethodChannel(flutterEngine.getDartExecutor().getBinaryMessenger(), "systembox/qube")
      .setMethodCallHandler((call, result) -> {{
        if ("open".equals(call.method)) {{
          try {{
            Intent intent = new Intent(this, com.qubevm.main.QubeEmuActivity.class);
            intent.putExtra("imagePath", call.argument("imagePath"));
            intent.putExtra("name", call.argument("name"));
            intent.putExtra("memoryMb", call.argument("memoryMb") instanceof Number ? ((Number) call.argument("memoryMb")).intValue() : 1024);
            intent.putExtra("cpuCount", call.argument("cpuCount") instanceof Number ? ((Number) call.argument("cpuCount")).intValue() : 2);
            intent.putExtra("architecture", call.argument("architecture"));
            startActivity(intent);
            result.success(true);
          }} catch (Exception error) {{
            result.error("QUBE_START_FAILED", error.getMessage(), null);
          }}
        }} else {{
          result.notImplemented();
        }}
      }});
  }}
}}
''', encoding="utf-8")
else:
    raise SystemExit("Generated Flutter MainActivity was not found")

print(f"Integrated QubeVM Android library and {len(libs)} ARM64 native libraries")
