import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:network_info_plus/network_info_plus.dart';
import 'package:path_provider/path_provider.dart';

class TransferProgress {
  final String fileName;
  final double progress; // 0.0 to 1.0
  final double speedMBps;
  final int transferredBytes;
  final int totalBytes;
  final bool isCompleted;

  TransferProgress({
    required this.fileName,
    required this.progress,
    required this.speedMBps,
    required this.transferredBytes,
    required this.totalBytes,
    this.isCompleted = false,
  });
}

class YellowFlashEngine {
  static const MethodChannel _channel =
      MethodChannel('com.alkawlani.yellow_flash/network');
  static const int defaultPort = 45454;
  static const int chunkSize = 65536; // 64KB للسرعة القصوى

  ServerSocket? _serverSocket;
  Socket? _clientSocket;

  final StreamController<TransferProgress> _progressController =
      StreamController<TransferProgress>.broadcast();
  Stream<TransferProgress> get progressStream => _progressController.stream;

  final StreamController<String> _statusController =
      StreamController<String>.broadcast();
  Stream<String> get statusStream => _statusController.stream;

  /// الحصول على عنوان IP المحلي إذا كان الجهازان على نفس الشبكة
  Future<String?> getLocalIpAddress() async {
    try {
      final info = NetworkInfo();
      return await info.getWifiIP();
    } catch (_) {
      return null;
    }
  }

  /// بدء وضع الاستقبال: يفتح سيرفر TCP ويجهز بيانات الباركود
  Future startReceiverServer() async {
    await stopAll();
    _serverSocket = await ServerSocket.bind(InternetAddress.anyIPv4, defaultPort);
    _listenForIncomingFiles();

    // محاولة الحصول على IP الشبكة الحالية أولاً (إذا كان متصلاً براوتر أو نقطة اتصال)
    String? currentIp = await getLocalIpAddress();
    if (currentIp != null && currentIp.isNotEmpty && currentIp != '0.0.0.0') {
      return {
        'mode': 'same_wifi',
        'ip': currentIp,
        'port': defaultPort,
      };
    }

    // إذا لم يكن متصلاً بواي فاي، ينشئ نقطة اتصال محلية تلقائية
    final Map<dynamic, dynamic> hotspotData =
        await _channel.invokeMethod('startLocalHotspot');
    return {
      'mode': 'hotspot',
      'ssid': hotspotData['ssid'],
      'password': hotspotData['password'],
      'ip': hotspotData['ip'] ?? '192.168.43.1',
      'port': defaultPort,
    };
  }

  void _listenForIncomingFiles() {
    _serverSocket?.listen((Socket client) {
      _statusController.add('تم ربط الختم! جاري استقبال البيانات...');
      _handleIncomingClient(client);
    });
  }

  void _handleIncomingClient(Socket client) {
    // تفعيل TCP_NODELAY لإلغاء أي تأخير في الحزم
    client.setOption(SocketOption.tcpNoDelay, true);

    List<int> headerBuffer = [];
    bool headerParsed = false;
    String fileName = 'received_file';
    int fileSize = 0;
    int receivedBytes = 0;
    IOSink? fileSink;
    Stopwatch stopwatch = Stopwatch();

    client.listen(
      (Uint8List data) async {
        int offset = 0;

        if (!headerParsed) {
          int newlineIndex = data.indexOf(10); // '\n'
          if (newlineIndex != -1) {
            headerBuffer.addAll(data.sublist(0, newlineIndex));
            String headerJson = utf8.decode(headerBuffer);
            Map<String, dynamic> meta = jsonDecode(headerJson);
            fileName = meta['name'];
            fileSize = meta['size'];

            Directory saveDir = await _getDownloadDirectory();
            String savePath = '${saveDir.path}/$fileName';
            // تجنب استبدال الملفات المتشابهة
            if (File(savePath).existsSync()) {
              savePath =
                  '${saveDir.path}/${DateTime.now().millisecondsSinceEpoch}_$fileName';
            }

            fileSink = File(savePath).openWrite();
            headerParsed = true;
            offset = newlineIndex + 1;
            stopwatch.start();
          } else {
            headerBuffer.addAll(data);
            return;
          }
        }

        if (headerParsed && offset < data.length) {
          Uint8List fileChunk = data.sublist(offset);
          fileSink?.add(fileChunk);
          receivedBytes += fileChunk.length;

          double elapsedSec = stopwatch.elapsedMilliseconds / 1000.0;
          double speedMBps =
              elapsedSec > 0 ? (receivedBytes / (1024 * 1024)) / elapsedSec : 0;
          double progress =
              fileSize > 0 ? (receivedBytes / fileSize).clamp(0.0, 1.0) : 0.0;

          _progressController.add(TransferProgress(
            fileName: fileName,
            progress: progress,
            speedMBps: speedMBps,
            transferredBytes: receivedBytes,
            totalBytes: fileSize,
            isCompleted: receivedBytes >= fileSize,
          ));

          if (receivedBytes >= fileSize) {
            await fileSink?.flush();
            await fileSink?.close();
            fileSink = null;
            stopwatch.stop();
            _statusController.add('اكتمل الانتقال الآني! تم حفظ: $fileName');
          }
        }
      },
      onError: (e) {
        fileSink?.close();
        _statusController.add('حدث انقطاع أثناء الاستقبال: $e');
      },
      onDone: () async {
        await fileSink?.close();
      },
    );
  }

  /// الاتصال بالمستقبل بعد مسح الباركود
  Future<bool> connectToReceiver(Map<String, dynamic> qrData) async {
    try {
      String mode = qrData['mode'] ?? 'same_wifi';
      if (mode == 'hotspot') {
        _statusController.add('جاري تفعيل ختم الاتصال بالشبكة...');
        await _channel.invokeMethod('connectToWifi', {
          'ssid': qrData['ssid'],
          'password': qrData['password'],
        });
        // مهلة قصيرة لاستقرار عنوان الـ IP بعد الاتصال بالواي فاي
        await Future.delayed(const Duration(seconds: 2));
      }
      _statusController.add('تم الاتصال بنجاح! اختر الملفات للإرسال');
      return true;
    } catch (e) {
      _statusController.add('فشل الاتصال: $e');
      return false;
    }
  }

  /// إرسال قائمة ملفات بسرعة البرق عبر TCP Socket
  Future<void> sendFiles(
      String targetIp, int port, List<File> files) async {
    for (File file in files) {
      if (!file.existsSync()) continue;

      String fileName = file.path.split('/').last;
      int fileSize = await file.length();

      Socket socket = await Socket.connect(targetIp, port,
          timeout: const Duration(seconds: 10));
      socket.setOption(SocketOption.tcpNoDelay, true);
      _clientSocket = socket;

      // إرسال الترويسة (Metadata)
      String header = '${jsonEncode({'name': fileName, 'size': fileSize})}\n';
      socket.add(utf8.encode(header));

      int sentBytes = 0;
      Stopwatch stopwatch = Stopwatch()..start();

      Stream<List<int>> fileStream = file.openRead();
      await for (List<int> chunk in fileStream) {
        socket.add(chunk);
        sentBytes += chunk.length;

        double elapsedSec = stopwatch.elapsedMilliseconds / 1000.0;
        double speedMBps =
            elapsedSec > 0 ? (sentBytes / (1024 * 1024)) / elapsedSec : 0;
        double progress =
            fileSize > 0 ? (sentBytes / fileSize).clamp(0.0, 1.0) : 0.0;

        _progressController.add(TransferProgress(
          fileName: fileName,
          progress: progress,
          speedMBps: speedMBps,
          transferredBytes: sentBytes,
          totalBytes: fileSize,
          isCompleted: sentBytes >= fileSize,
        ));
      }

      await socket.flush();
      await socket.close();
      stopwatch.stop();
    }
    _statusController.add('تم إرسال جميع الملفات بسرعة الوميض الأصفر!');
  }

  Future<Directory> _getDownloadDirectory() async {
    Directory dir = Directory('/storage/emulated/0/Download/YellowFlash');
    if (!dir.existsSync()) {
      try {
        dir.createSync(recursive: true);
        return dir;
      } catch (_) {
        final extDir = await getExternalStorageDirectory();
        return extDir ?? await getApplicationDocumentsDirectory();
      }
    }
    return dir;
  }

  Future<void> stopAll() async {
    try {
      await _clientSocket?.close();
      await _serverSocket?.close();
      await _channel.invokeMethod('stopLocalHotspot');
      await _channel.invokeMethod('disconnectWifi');
    } catch (_) {}
  }
}