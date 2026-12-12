package com.example.systembox

import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors
import com.qubevm.main.QubeEmuActivity

class MainActivity : FlutterActivity() {
    private val methodsName = "systembox/qemu"
    private val qubeMethodsName = "systembox/qube"
    private val eventsName = "systembox/qemu/events"
    private val worker = Executors.newSingleThreadExecutor()
    @Volatile private var qemu: Process? = null
    @Volatile private var eventSink: EventChannel.EventSink? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, eventsName)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) { eventSink = events }
                override fun onCancel(arguments: Any?) { eventSink = null }
            })
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, methodsName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        val imagePath = call.argument<String>("imagePath")
                        val memoryMb = call.argument<Int>("memoryMb") ?: 1024
                        val cpuCount = call.argument<Int>("cpuCount") ?: 2
                        if (imagePath.isNullOrBlank() || !File(imagePath).isFile) {
                            result.error("IMAGE_NOT_FOUND", "Файл образа не найден.", null)
                        } else if (qemu?.isAlive == true) {
                            result.error("ALREADY_RUNNING", "QEMU уже запущен.", null)
                        } else {
                            try {
                                startQemu(File(imagePath), memoryMb, cpuCount)
                                result.success(true)
                            } catch (e: Exception) {
                                result.error("QEMU_START_FAILED", e.message ?: "Не удалось запустить QEMU.", null)
                            }
                        }
                    }
                    "write" -> {
                        try {
                            qemu?.outputStream?.write(((call.argument<String>("text") ?: "") + "\n").toByteArray())
                            qemu?.outputStream?.flush()
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("QEMU_INPUT_FAILED", e.message, null)
                        }
                    }
                    "stop" -> {
                        qemu?.destroy()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }

        // Flutter's QemuVmScreen uses this channel to open the bundled QubeVM runtime.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, qubeMethodsName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "open" -> {
                        val imagePath = call.argument<String>("imagePath")
                        if (imagePath.isNullOrBlank() || !File(imagePath).isFile) {
                            result.error("IMAGE_NOT_FOUND", "Файл образа не найден.", null)
                        } else {
                            try {
                                val intent = Intent(this, QubeEmuActivity::class.java).apply {
                                    putExtra("imagePath", imagePath)
                                    putExtra("name", call.argument<String>("name") ?: "Guest")
                                    putExtra("memoryMb", call.argument<Int>("memoryMb") ?: 1024)
                                    putExtra("cpuCount", call.argument<Int>("cpuCount") ?: 2)
                                    putExtra("architecture", call.argument<String>("architecture") ?: "aarch64")
                                }
                                startActivity(intent)
                                result.success(true)
                            } catch (e: Exception) {
                                result.error("QUBEVМ_START_FAILED", e.message ?: "Не удалось открыть QubeVM.", null)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun emit(text: String) {
        mainHandler.post { eventSink?.success(text) }
    }

    private fun startQemu(image: File, memoryMb: Int, cpuCount: Int) {
        val nativeDir = applicationInfo.nativeLibraryDir
        val executable = File(nativeDir, "libqemu-system-aarch64.so")
        if (!executable.exists()) throw IllegalStateException("Встроенный ARM64 QEMU отсутствует в APK.")
        executable.setExecutable(true, true)
        val firmwareCode = File(filesDir, "AAVMF_CODE.fd")
        val firmwareVars = File(filesDir, "AAVMF_VARS.fd")
        if (!firmwareCode.exists()) assets.open("qemu/AAVMF_CODE.fd").use { input ->
            firmwareCode.outputStream().use { output -> input.copyTo(output) }
        }
        if (!firmwareVars.exists()) assets.open("qemu/AAVMF_VARS.fd").use { input ->
            firmwareVars.outputStream().use { output -> input.copyTo(output) }
        }
        val ext = image.extension.lowercase()
        val launcher = File(nativeDir, "libpodroid-launcher.so")
        val args = mutableListOf<String>()
        if (launcher.exists()) {
            launcher.setExecutable(true, true)
            args.add(launcher.absolutePath)
            args.add(executable.absolutePath)
        } else {
            args.add(executable.absolutePath)
        }
        args.addAll(listOf(
            "-machine", "virt,gic-version=3",
            "-cpu", "max",
            "-accel", "tcg,thread=multi",
            "-m", memoryMb.coerceIn(256, 4096).toString(),
            "-smp", cpuCount.coerceIn(1, 4).toString(),
            "-drive", "if=pflash,format=raw,unit=0,readonly=on,file=${firmwareCode.absolutePath}",
            "-drive", "if=pflash,format=raw,unit=1,file=${firmwareVars.absolutePath}",
            "-display", "none",
            "-monitor", "none",
            "-serial", "stdio",
            "-no-reboot"
        ))
        if (ext == "iso") {
            args.addAll(listOf("-cdrom", image.absolutePath, "-boot", "order=d"))
        } else {
            val format = when (ext) {
                "img", "raw", "bin" -> "raw"
                "qcow2" -> "qcow2"
                else -> throw IllegalArgumentException("Формат .$ext пока не поддержан ARM64 QEMU.")
            }
            args.addAll(listOf("-drive", "file=${image.absolutePath},format=$format,if=virtio"))
        }
        args.addAll(listOf("-netdev", "user,id=net0", "-device", "virtio-net-pci,netdev=net0"))
        val process = ProcessBuilder(args)
            .directory(filesDir)
            .redirectErrorStream(true)
            .apply { environment()["LD_LIBRARY_PATH"] = "$nativeDir:${filesDir.absolutePath}" }
            .start()
        qemu = process
        worker.execute {
            try {
                process.inputStream.bufferedReader().useLines { lines ->
                    lines.forEach { emit(it + "\n") }
                }
            } catch (e: Exception) {
                emit("\n[QEMU output ended: ${e.message}]\n")
            } finally {
                val code = try { process.waitFor() } catch (_: Exception) { -1 }
                qemu = null
                emit("__SYSTEMBOX_EXIT__:$code")
            }
        }
    }

    override fun onDestroy() {
        qemu?.destroy()
        worker.shutdownNow()
        super.onDestroy()
    }
}
