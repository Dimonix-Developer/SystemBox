import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_all/webview_all.dart';

class V86VmScreen extends StatefulWidget {
  const V86VmScreen({
    super.key,
    required this.title,
    required this.imagePath,
    required this.isIso,
    required this.memoryMb,
  });

  final String title;
  final String imagePath;
  final bool isIso;
  final int memoryMb;

  @override
  State<V86VmScreen> createState() => _V86VmScreenState();
}

class _V86VmScreenState extends State<V86VmScreen> {
  HttpServer? _server;
  WebViewController? _controller;
  String _status = 'Подготовка встроенного движка…';
  bool _ready = false;
  bool _stopping = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _server = server;
      server.listen(_serveRequest);
      final controller = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setBackgroundColor(const Color(0xFF080B12))
        ..setNavigationDelegate(NavigationDelegate(
          onPageFinished: (_) async {
            if (!mounted) return;
            setState(() {
              _ready = true;
              _status = 'Загрузка эмулятора…';
            });
          },
          onWebResourceError: (error) {
            if (mounted && error.isForMainFrame == true) {
              setState(() => _status = 'Ошибка загрузки движка: ${error.description}');
            }
          },
        ));
      await controller.loadRequest(Uri.parse(
        'http://127.0.0.1:${server.port}/?disk=/disk&kind=${widget.isIso ? 'iso' : 'raw'}&memory=${widget.memoryMb}',
      ));
      if (!mounted) {
        await server.close(force: true);
        return;
      }
      setState(() => _controller = controller);
    } catch (error) {
      if (mounted) setState(() => _status = 'Не удалось запустить v86: $error');
    }
  }

  Future<void> _serveRequest(HttpRequest request) async {
    final response = request.response;
    response.headers
      ..set(HttpHeaders.accessControlAllowOriginHeader, '*')
      ..set(HttpHeaders.cacheControlHeader, 'no-store');
    try {
      if (request.uri.path == '/disk') {
        final file = File(widget.imagePath);
        if (!await file.exists()) {
          response.statusCode = HttpStatus.notFound;
        } else {
          response.headers.contentType = ContentType.binary;
          response.contentLength = await file.length();
          await response.addStream(file.openRead());
        }
        await response.close();
        return;
      }

      final path = request.uri.path == '/' ? 'index.html' : request.uri.path.substring(1);
      const allowed = {
        'index.html': 'assets/v86/index.html',
        'build/libv86.js': 'assets/v86/build/libv86.js',
        'build/v86.wasm': 'assets/v86/build/v86.wasm',
        'bios/seabios.bin': 'assets/v86/bios/seabios.bin',
        'bios/vgabios.bin': 'assets/v86/bios/vgabios.bin',
      };
      final assetPath = allowed[path];
      if (assetPath == null) {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }
      final data = await rootBundle.load(assetPath);
      final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      response.headers.contentType = switch (path) {
        'index.html' => ContentType.html,
        'build/libv86.js' => ContentType('application', 'javascript', charset: 'utf-8'),
        'build/v86.wasm' => ContentType('application', 'wasm'),
        _ => ContentType.binary,
      };
      response.contentLength = bytes.length;
      response.add(bytes);
      await response.close();
    } catch (_) {
      try {
        response.statusCode = HttpStatus.internalServerError;
        await response.close();
      } catch (_) {
        // The response may already have been closed.
      }
    }
  }

  Future<void> _stop() async {
    if (_stopping) return;
    _stopping = true;
    try {
      await _controller?.runJavaScript('window.stopVM && window.stopVM()');
    } catch (_) {}
    await _server?.close(force: true);
    if (mounted) Navigator.of(context).maybePop();
  }

  @override
  void dispose() {
    _server?.close(force: true);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF080B12),
      appBar: AppBar(
        title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Остановить систему',
            onPressed: _stop,
            icon: const Icon(Icons.power_settings_new_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            color: const Color(0xFF151C2B),
            child: Text(_status, style: const TextStyle(color: Colors.white70, fontSize: 12)),
          ),
          Expanded(
            child: _controller == null
                ? const Center(child: CircularProgressIndicator())
                : WebViewWidget(controller: _controller!),
          ),
          if (!_ready)
            const Padding(
              padding: EdgeInsets.all(8),
              child: Text('v86 запускается внутри SystemBox', style: TextStyle(color: Colors.white38, fontSize: 11)),
            ),
        ],
      ),
    );
  }
}